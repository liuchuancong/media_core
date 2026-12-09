import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:media_core/media_core.dart';
import 'package:media_core_better_player/media_core_better_player.dart';

// The package barrel carries the engine too (`better_player` is
// re-exported from it), so this file does not import the engine directly.

final LogModule _log = MediaCoreLog.of(LogCategory.player);

/// Rewrites the data source a [BetterPlayerAdapter] is about to set up.
///
/// Receives the framework [PlayerSource] and the data source the adapter
/// mapped from it, returns the one to actually use.
typedef BetterPlayerDataSourceBuilder =
    PlayerDataSource Function(PlayerSource source, PlayerDataSource dataSource);

/// [PlayerAdapter] implementation backed by better_player —
/// the  BetterPlayer engine.
///
/// This adapter also owns its video surface: it implements
/// [PlayerVideo] directly, so there is exactly one place that knows
/// how the texture is produced.
///
/// Engine semantics:
///
/// - source-scoped event acceptance with deferred errors
///   ( BetterPlayer can emit an exception synchronously while
///   setupDataSource is still pending) — provided by the base
/// - fit applied through `setOverriddenFit`, never a wrapper widget
/// - audio-output suppression starts the source muted, avoiding
///   an audible burst during initialization
/// - live streams flagged through the data source
/// - `play` / `pause` de-duplicated with a buffering guard:  BetterPlayer's
///   `onIsPlayingChanged` folds BUFFERING into `!isPlaying`, so a live
///   stream that briefly stalls flips play/pause at buffer frequency.
///   Those flips are not user-visible state changes, and forwarding
///   them verbatim drove downstream observers (facade → wallpaper
///   layer) into tearing down and rebuilding the background decoder
///   on every tick. Buffering is expressed through
///   [PlayerAdapterEvent.buffering] instead.
/// - an honest capability declaration ([BetterPlayerAdapter.defaultCapabilities])
final class BetterPlayerAdapter extends PlayerAdapterBase implements PlayerVideo {
  /// Creates a better_player adapter.
  ///
  /// A native [controller] may be injected; otherwise one is built from
  /// [configuration], [playlistConfiguration] and [dataSource], with
  /// [configureDataSource] as a last-chance transform per setup.
  BetterPlayerAdapter({
    super.id = kBetterPlayerBackendId,
    super.capabilities = defaultCapabilities,
    BetterPlayerController? controller,
    this.configuration,
    this.playlistConfiguration,
    this.dataSource,
    this.configureDataSource,
  }) : _injectedController = controller;

  final BetterPlayerController? _injectedController;

  BetterPlayerController? _controller;
  PlayerAdapterContext? _context;

  // ---------------------------------------------------------------------------
  // Configuration
  // ---------------------------------------------------------------------------

  /// Native better_player configuration, applied verbatim when the
  /// controller is created; null uses the adapter's integration defaults.
  PlayerConfiguration? configuration;

  /// Native playlist configuration, passed to the controller verbatim.
  PlayerPlaylistConfiguration? playlistConfiguration;

  /// Native data source used ahead of any opened [PlayerSource].
  PlayerDataSource? dataSource;

  /// Last-chance transform applied to every data source before setup.
  BetterPlayerDataSourceBuilder? configureDataSource;

  /// How the video is sized within its box, mirrored by [setVideoFit].
  BoxFit get videoFit => _videoFit;

  /// Applies the viewport fit through `setOverriddenFit`.
  ///
  /// Safe to call before [onInitialize]: the value is remembered and
  /// applied when the controller is created.
  @override
  void setVideoFit(BoxFit fit) {
    if (_videoFit == fit) return;

    _videoFit = fit;
    _controller?.setOverriddenFit(fit);
  }

  /// Replaces the engine configuration for later (re)creations.
  ///
  /// better_player locks its configuration at controller construction, so
  /// this only feeds the *next* controller. To make a new configuration
  /// effective on a running player, follow it with
  /// `handle.rebuildEngine()` — the fresh adapter created by the rebuild
  /// reads this config.
  void updateConfiguration({
    PlayerConfiguration? configuration,
    PlayerPlaylistConfiguration? playlistConfiguration,
    PlayerDataSource? dataSource,
    BetterPlayerDataSourceBuilder? configureDataSource,
  }) {
    this.configuration = configuration ?? this.configuration;
    this.playlistConfiguration = playlistConfiguration ?? this.playlistConfiguration;
    this.dataSource = dataSource ?? this.dataSource;
    this.configureDataSource = configureDataSource ?? this.configureDataSource;
  }

  @override
  Future<List<EngineOptionOutcome>> onApplyEngineOptions(List<EngineOption> options) async {
    final controller = _controller;
    final outcomes = <EngineOptionOutcome>[];

    for (final option in options) {
      if (controller == null) {
        // The controller is born from the native configuration; raw options have
        // no creation-time surface here, so they cannot ride along.
        outcomes.add(EngineOptionOutcome.unsupported);

        continue;
      }

      // better_player has no key/value surface: a small set of options maps
      // onto live controller commands, everything else needs a rebuild.
      // The controller commands throw StateError while no source was ever
      // set up (the engine behind them does not exist yet), so the live
      // application is guarded and answers needsRebuild instead of letting
      // the throw escape the outcomes contract.
      try {
        switch (option.key) {
          case 'volume':
            await controller.setVolume((option.value as num?)?.toDouble() ?? 1.0);
            outcomes.add(EngineOptionOutcome.appliedLive);

          case 'speed':
            await controller.setSpeed((option.value as num?)?.toDouble() ?? 1.0);
            outcomes.add(EngineOptionOutcome.appliedLive);

          case 'looping':
            await controller.setLooping(option.value == true);
            outcomes.add(EngineOptionOutcome.appliedLive);

          case 'mixWithOthers':
            controller.setMixWithOthers(option.value == true);
            outcomes.add(EngineOptionOutcome.appliedLive);

          default:
            outcomes.add(EngineOptionOutcome.needsRebuild);
        }
      } on Object catch (error) {
        _log.warning(
          'engine option apply failed; the option needs a rebuilt engine',
          error: error,
          fields: <String, Object?>{'key': option.key},
        );
        outcomes.add(EngineOptionOutcome.needsRebuild);
      }
    }

    return outcomes;
  }

  // ---------------------------------------------------------------------------
  // State
  // ---------------------------------------------------------------------------

  /// Suppresses this engine's audio output: the volume is forced to zero when the
  /// source opens and auto-play is held back, which is what a video that plays
  /// behind another surface needs.
  bool audioOutputSuppressed = false;
  BoxFit _videoFit = BoxFit.contain;

  /// Whether the current source is live. Rate changes on a live stream
  /// are ignored — there is no meaningful playback speed for a broadcast.
  bool _liveSource = false;

  // Value-diff state. BetterPlayerEvent only carries *transitions*;
  // position / duration / buffered change silently between events and
  // are diffed off the wrapped controller's value below.
  Duration _lastPosition = Duration.zero;
  Duration? _lastDuration;

  // Prevents the same native exception from being reported through
  // both the BetterPlayer event stream and the open-failure state.
  String? _lastReportedError;

  /// Last "actually playing" state reported by the engine.
  ///
  ///  BetterPlayer's `onIsPlayingChanged` treats BUFFERING as not playing,
  /// so a live stream that briefly stalls emits pause + play at buffer
  /// frequency. Without de-duplication those events would be forwarded
  /// 1:1 as [PlayerAdapterEvent.playing] / [PlayerAdapterEvent.paused]
  /// transitions, which downstream consumers read as a real state
  /// change. Mirrors the guard in `MediaKitPlayerAdapter`.
  bool _playingNow = false;

  /// Buffering latch: an engine that reports bufferingStart and then fails
  /// never sends the matching end, and a latched spinner would survive into
  /// the next source.
  bool _bufferingNow = false;

  /// The underlying [BetterPlayerController].
  ///
  /// Throws [StateError] before [onInitialize].
  BetterPlayerController get controller {
    final c = _controller;

    if (c == null) {
      throw StateError('BetterPlayerAdapter has not been initialized.');
    }

    return c;
  }

  /// The underlying controller, or `null` before [onInitialize].
  BetterPlayerController? get controllerOrNull => _controller;

  // ---------------------------------------------------------------------------
  // PlayerVideo
  // ---------------------------------------------------------------------------

  /// Whether this adapter currently owns a video surface.
  ///
  /// False until [onInitialize] created the controller, and false
  /// after the adapter has been disposed.
  @override
  bool get available => !isDisposed && _controller != null;

  /// Builds the video output widget.
  ///
  /// The returned widget is owned by this adapter and must be inserted
  /// into the application's widget tree by the surface layer.
  @override
  Widget build() {
    final c = _controller;
    if (c == null) {
      return const SizedBox.shrink();
    }
    return BetterPlayer(controller: c);
  }

  /// No-op: BetterPlayer owns its own surface lifecycle.
  @override
  Future<void> attach() async {}

  /// Symmetric no-op for [attach].
  @override
  Future<void> detach() async {}

  // ---------------------------------------------------------------------------
  // Engine contract
  // ---------------------------------------------------------------------------

  @override
  Future<void> onInitialize(PlayerAdapterContext context) async {
    _context = context;
    _lastReportedError = null;

    final injected = _injectedController;

    if (injected != null) {
      _controller = injected;

      // The injected controller is externally created, but the adapter
      // still owns the presentation fit requested through PlayerVideo.
      injected.setOverriddenFit(_videoFit);
    } else {
      final base =
          configuration ??
          const PlayerConfiguration(
            handleLifecycle: false,
            autoDispose: false,
            controlsConfiguration: PlayerControlsConfiguration(showControls: false),
          );

      _controller = BetterPlayerController(
        base.copyWith(autoDispose: false, autoPlay: base.autoPlay && !audioOutputSuppressed, fit: _videoFit),
        betterPlayerPlaylistConfiguration: playlistConfiguration,
        betterPlayerDataSource: dataSource,
      );
    }

    _log.info('better player controller created', fields: <String, Object?>{'injected': injected != null});

    controller.addEventsListener(_onEngineEvent);
  }

  @override
  bool get engineReportsOpenFailure {
    if (_controller?.videoPlayerValue?.hasError == true) {
      return true;
    }

    // Some failures surface as an exception event while hasError is
    // still false (source-type errors, for example).
    return _lastReportedError != null;
  }

  @override
  Future<void> onOpen(PlayerSource source) async {
    // A new source starts a new error reporting scope.
    _lastReportedError = null;
    _liveSource = source.isLive;
    // The engine reuses one controller across sources, and the play event is
    // posted from the single native transition: a latch left true by the
    // previous source swallows the new source's first play event.
    _playingNow = false;
    // Same for the buffering latch - a bufferingEnd that never arrives must
    // not carry a spinner into the next source.
    _bufferingNow = false;

    // A controller can be reused for multiple sources. Make sure the
    // value listener is registered exactly once for the current source.
    controller.removeVideoListener(_onValueChange);

    // Prefer an explicitly configured data source; otherwise map the
    // framework-provided source.
    var resolvedDataSource = dataSource;

    if (resolvedDataSource == null) {
      final resolved = _resolveSource(source);

      if (resolved == null) {
        throw StateError(
          'BetterPlayerAdapter cannot open ${source.uri} '
          '(unsupported source type).',
        );
      }

      resolvedDataSource = PlayerDataSource(
        resolved.$1,
        resolved.$2,
        headers: source.hasHeaders ? Map<String, String>.from(source.headers!.values) : null,
        // `isLive` is a source-level hint; do not hardcode it.
        liveStream: source.isLive,
      );
    }

    // Per-open rewrite on top of whichever source was chosen above.
    final transform = configureDataSource;

    if (transform != null) {
      resolvedDataSource = transform(source, resolvedDataSource);
    }

    await controller.setupDataSource(resolvedDataSource);

    _log.info(
      'opened source',
      fields: <String, Object?>{'uri': resolvedDataSource.url, 'live': _liveSource},
    );

    if (isDisposed) return;

    // Attach the value listener only after setupDataSource so the first
    // snapshot reflects an initialized controller.
    final value = controller.videoPlayerValue;

    if (value != null) {
      controller
        ..removeVideoListener(_onValueChange)
        ..addVideoListener(_onValueChange);

      _lastPosition = value.position;
      _lastDuration = value.duration;

      final size = value.size;

      if (size != null && size.width > 0 && size.height > 0) {
        emitVideoSizeChangedIfChanged(size.width.toInt(), size.height.toInt());
      }

      // A progressive source (mp4 over https) finishes initialization inside
      // setupDataSource, so its duration is already present in the value
      // above. Seeding the diff latch with it means _onValueChange can never
      // observe a duration CHANGE, and emitDurationChanged would never fire
      // for the whole playback. The gate is open inside onOpen, so the
      // known duration is emitted here — mirroring the size handling above.
      final duration = value.duration;

      if (duration != null && duration > Duration.zero) {
        emitDurationChanged(duration);
      }
    }

    if (isDisposed) return;

    // Apply the context config once — nothing in better_player
    // does this automatically.
    final contextConfig = _context?.config ?? PlayerAdapterConfig.of();

    // Volume is owned by onAfterOpen, which applies the final value in every
    // path (suppressed opens get 0.0). Writing the context volume here too
    // duplicated a platform round-trip on every open and, worse, pushed an
    // audible volume into the engine mid-setup on a suppressed open before
    // onAfterOpen silenced it.
    if (!audioOutputSuppressed && contextConfig.volume != 1.0) {
      await controller.setVolume(contextConfig.volume);
    }

    if (isDisposed) return;

    if (contextConfig.playbackRate != 1.0) {
      await controller.setSpeed(contextConfig.playbackRate);
    }
  }

  @override
  Future<void> onAfterOpen(PlayerSource source) async {
    // Audio suppression is intentionally applied after the source has
    // been created, so the native player never emits audible output
    // during source initialization. Otherwise the volume configured on
    // the adapter context is restored — an unconditional 1.0 used to
    // reset any non-default volume on every open.
    final contextConfig = _context?.config ?? PlayerAdapterConfig.of();

    await setVolume(audioOutputSuppressed ? 0.0 : contextConfig.volume);

    if (isDisposed) return;

    // A suppressed open used to force autoplay, ignoring the caller's
    // autoPlay: false. Start playback only when the caller asked for it.
    final autoPlay = _context?.playerConfig?.autoPlay ?? true;

    if (audioOutputSuppressed && autoPlay) {
      await play();
    }
  }

  @override
  Future<void> onPlay() {
    _log.debug('play');
    return controller.play();
  }

  @override
  Future<void> onPause() => controller.pause();

  @override
  Future<void> onStop() async {
    // better_player throws StateError from pause() when no source was ever
    // set up and from seekTo() when the video never initialized, so a stop
    // issued on a failed or still-initializing source must treat the engine
    // calls as best-effort cleanup instead of letting the error escape.
    try {
      await controller.pause();
    } on Object catch (error) {
      _log.warning('pause failed during stop', error: error);
    }

    if (isDisposed) return;

    // The pause event above may have been filtered as buffering noise,
    // so reset the latch explicitly instead of relying on event order.
    _playingNow = false;

    // A live stream has no rewindable timeline: seeking to zero either
    // restarts the DVR window or is rejected outright.
    if (_liveSource) return;

    try {
      await controller.seekTo(Duration.zero);
    } on Object catch (error) {
      // Best-effort cleanup, mirroring onClose.
      _log.warning('seek failed during stop', error: error);
    }
  }

  @override
  Future<void> onSeek(Duration position) {
    _log.debug('seek', fields: <String, Object?>{'positionMs': position.inMilliseconds});
    return controller.seekTo(position);
  }

  @override
  Future<void> onSetVolume(double volume) => controller.setVolume(volume.clamp(0.0, 1.0));

  @override
  Future<void> onSetRate(double rate) {
    // Live broadcasts have no meaningful playback speed; the sibling adapters
    // refuse the change for the same reason.
    if (_liveSource) return Future<void>.value();

    return controller.setSpeed(rate);
  }

  @override
  Future<void> onClose() async {
    // Detach the value listener before winding the controller down so a
    // late tick cannot leak into the next source's diff state.
    controller.removeVideoListener(_onValueChange);

    _lastPosition = Duration.zero;
    _lastDuration = null;
    _lastReportedError = null;
    _playingNow = false;

    // pause() throws StateError when the controller never received a data
    // source (no engine behind it); closing such an adapter is still fine.
    try {
      await controller.pause();
    } on Object catch (error) {
      _log.warning('pause failed during close', error: error);
    }

    if (isDisposed) return;

    // Reset the native position when possible. A source that has already
    // failed may reject seekTo, so closing should not be made fragile by
    // a best-effort cleanup operation.
    try {
      await controller.seekTo(Duration.zero);
    } on Object catch (error) {
      // Best-effort cleanup.
      _log.warning('seek failed', error: error);
    }
  }

  @override
  Future<void> onDispose() async {
    // better_player's dispose() returns early unless autoDispose is true or
    // forceDispose is passed; the adapter cannot rely on either host-supplied
    // or default configuration setting autoDispose, so the teardown always
    // forces it. Without forceDispose the native BetterPlayer survives —
    // decoder, surface and audio included — so the next engine switch fights
    // it for the hardware decoder and a closed room keeps playing behind the UI.
    final controller = _controller;
    _controller = null;

    if (controller != null) {
      controller
        ..removeVideoListener(_onValueChange)
        ..removeEventsListener(_onEngineEvent);

      // An injected controller belongs to the host that injected it; a forced
      // dispose would tear down its native decoder and surface while its
      // owner still intends to reuse them.
      if (_injectedController == null) {
        controller.dispose(forceDispose: true);
      }
    }

    _log.info('better player controller disposed');

    _context = null;
    _lastPosition = Duration.zero;
    _lastDuration = null;
    _lastReportedError = null;
    _playingNow = false;
  }

  // ---------------------------------------------------------------------------
  // Extensions
  // ---------------------------------------------------------------------------

  // Audio-only is not implemented for this engine, and the capability
  // declaration says so: better_player exposes no video-track
  // control at any layer — `setTrack` only picks among adaptive video
  // variants, and the platform channel behind it has no "disable video
  // renderer" method — so the decoder cannot be switched off. The
  // audio-only playback mode is therefore honored by the presentation
  // layer, which stops mounting this engine's surface and shows the
  // audio panel instead; video keeps decoding underneath.

  // ---------------------------------------------------------------------------
  // Source resolution
  // ---------------------------------------------------------------------------

  /// Maps a [PlayerSource] onto a better_player data-source type + URI.
  ///
  /// Returns `null` for unsupported schemes so [onOpen] can fail
  /// loudly instead of handing garbage to BetterPlayer.
  (DataSourceType, String)? _resolveSource(PlayerSource source) {
    if (source.isFile) {
      return (DataSourceType.file, source.uri.toFilePath());
    }

    if (source.isNetworkSource) {
      return (DataSourceType.network, source.uri.toString());
    }

    // The enum also carries an `asset` member, but the engine throws
    // UnimplementedError for it (setupDataSource has no asset branch).
    // If asset playback is required later, the asset bytes must first be
    // loaded and passed through the memory data-source API.
    if (source.isAsset) {
      return null;
    }

    return null;
  }

  // ---------------------------------------------------------------------------
  // Engine events (transitions only)
  // ---------------------------------------------------------------------------

  void _onEngineEvent(BetterPlayerEvent event) {
    if (!acceptsEngineEvents) return;

    switch (event.betterPlayerEventType) {
      case BetterPlayerEventType.initialized:
      case BetterPlayerEventType.changedResolution:
        final size = _controller?.videoPlayerValue?.size;

        if (size != null && size.width > 0 && size.height > 0) {
          emitVideoSizeChangedIfChanged(size.width.toInt(), size.height.toInt());
        }

      case BetterPlayerEventType.play:
        if (_playingNow) return;

        _playingNow = true;
        emitPlaying();

      case BetterPlayerEventType.pause:
        // A "pause" that lands while the player is buffering is not a
        // user-visible pause: BetterPlayer reports !isPlaying during
        // BUFFERING and replays a matching `play` once the buffer
        // recovers. Dropping it here keeps the latch accurate and lets
        // bufferingStart / bufferingEnd express the stall instead.
        final buffering = _controller?.videoPlayerValue?.isBuffering ?? false;

        if (buffering) return;

        if (!_playingNow) return;

        _playingNow = false;
        emitPaused();

      case BetterPlayerEventType.bufferingStart:
        _bufferingNow = true;
        emitBuffering(buffering: true);

      case BetterPlayerEventType.bufferingEnd:
        _bufferingNow = false;
        // Resume from the play latch, not from `state.playing`: the base is
        // in the buffering state here, so `state.playing` is always false and
        // every recovered stall would publish paused while the engine is
        // about to resume. The matching engine `play` event is then swallowed
        // by the _playingNow latch, so the wrong paused state would persist
        // until the next user pause/play. The latch is accurate because the
        // stall's own pause event was dropped above.
        emitBuffering(buffering: false, resumePlaying: _playingNow);

      case BetterPlayerEventType.finished:
        emitCompleted();

      case BetterPlayerEventType.exception:
        final message = event.parameters?['exception']?.toString() ?? 'BetterPlayer Error';

        // BetterPlayer may expose the same native failure both as an
        // exception event and through videoPlayerValue.hasError.
        // Keep one error flowing into media_core for the same message.
        if (_lastReportedError == message) return;

        _lastReportedError = message;

        if (_bufferingNow) {
          // The attempt died mid-buffer; no bufferingEnd will follow it.
          _bufferingNow = false;
          emitBuffering(buffering: false, resumePlaying: false);
        }

        reportEngineError(message: message);

      // BetterPlayerEventType may carry members this adapter intentionally
      // ignores (and can gain more across engine releases); a default drops
      // them rather than breaking here.
      // ignore: no_default_cases
      default:
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // Value listener (position / duration / buffered)
  //
  // The engine events above only tell us *what mode* the player is in.
  // The wrapped controller's value is where the numbers live.
  // ---------------------------------------------------------------------------

  void _onValueChange() {
    if (!acceptsEngineEvents) return;

    final v = _controller?.videoPlayerValue;

    if (v == null) return;

    // Position.
    if (v.position != _lastPosition) {
      _lastPosition = v.position;
      emitPositionChanged(v.position);
    }

    // Duration (live streams report zero or null).
    final duration = v.duration;

    if (duration != _lastDuration) {
      _lastDuration = duration;

      if (duration != null && duration > Duration.zero) {
        emitDurationChanged(duration);
      }
    }

    // Buffered range → metrics. Never emitted as a ratio, so
    // supportsBufferingProgress stays false.
    if (v.buffered.isNotEmpty) {
      final end = v.buffered.last.end;

      if (end != metrics.buffered) {
        updateMetrics((m) => m.copyWith(buffered: end));
      }
    }

    // Size. Also emitted here (not only on the change events) because a
    // mid-stream reconfig can land on a value tick before any
    // changedResolution event arrives.
    final size = v.size;

    if (size != null && size.width > 0 && size.height > 0) {
      emitVideoSizeChangedIfChanged(size.width.toInt(), size.height.toInt());
    }
  }

  // ---------------------------------------------------------------------------
  // Capabilities
  // ---------------------------------------------------------------------------

  /// Capabilities of the  BetterPlayer engine, as exposed by this adapter.
  static const PlayerAdapterCapabilities defaultCapabilities = PlayerAdapterCapabilities(
    // Core playback.
    supportsLive: true,
    supportsSeek: true,
    supportsPause: true,
    supportsStop: true,
    supportsRateControl: true,
    supportsVolumeControl: true,
    supportsMuteControl: true,
    supportsVideoSizeChanged: true,

    // Decoders.
    supportsHardwareDecoder: true,
    supportsSoftwareDecoder: false,
    supportsFullscreen: true,

    // Source matching.
    supportedProtocols: BetterPlayerFormats.supportedProtocols,
    supportedFormats: BetterPlayerFormats.supportedFormats,
  );
}
