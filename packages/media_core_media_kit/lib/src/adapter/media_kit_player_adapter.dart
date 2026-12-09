import 'dart:async';
import 'dart:convert' show jsonDecode;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show TargetPlatform, ValueListenable, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:media_core/media_core.dart';
import 'package:media_core_media_kit/media_core_media_kit.dart';
import 'package:media_core_media_kit/src/adapter/position_throttle.dart';
import 'package:media_core_media_kit/src/video/no_engine_video_controls.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;

/// [PlayerAdapter] implementation backed by the local media_kit
/// snapshot — the MPV engine.
///
/// This adapter also owns its video surface: it implements
/// [PlayerVideo] directly, so there is exactly one place that knows
/// how the texture is produced.
///
/// **Platform-specific settings:**
/// The adapter configures nothing on its own: `playerConfiguration` and
/// `videoControllerConfiguration` are media_kit's own types passed
/// verbatim, and every runtime tuning value arrives as an engine option
/// (an mpv property) from the caller.

// Engine creation (the caller's native configurations, verbatim) and the
// native property writer live in the `part` file next to this one:
// `media_kit_player_adapter_engine.dart`. Overrides, stream wiring, the
// public surface and the capability table stay in the class body — the
// stream handlers call the protected `PlayerAdapterBase` emit API, which
// only the class itself may touch.
part 'media_kit_player_adapter_engine.dart';
part 'media_kit_player_adapter_diagnostics.dart';

/// Builds mpv's runtime command for loading one external audio track.
List<String> externalAudioAddCommand(String url, MediaTrack track, {required bool selected}) => <String>[
  'audio-add',
  url,
  if (selected) 'select' else 'auto',
  track.codec ?? 'external',
  track.language ?? 'auto',
];

/// Whether two composite request-header maps carry the same name/value pairs.
///
/// Order-free — every consumer here matches header names case-insensitively
/// and the sanitizer lower-cases them before any write — so only the pair
/// set matters. Used to decide that a header set already on the player must
/// not be written again: the side-channel write clears and rebuilds the
/// list, and a fetch started in that window catches a half-built set.
bool sameCompositeHeaders(Map<String, String> onPlayer, Map<String, String> wanted) {
  if (onPlayer.length != wanted.length) return false;
  for (final entry in onPlayer.entries) {
    if (wanted[entry.key] != entry.value) return false;
  }
  return true;
}

/// The media_kit (libmpv) engine, driven through the shared `PlayerAdapter` contract.
final class MediaKitPlayerAdapter extends PlayerAdapterBase implements PlayerVideo {
  /// Creates the adapter.
  ///
  /// [playerConfiguration] and [videoControllerConfiguration] are
  /// media_kit's own configuration types, applied verbatim at engine
  /// creation; null uses the engine's defaults.
  ///
  /// [capabilities] is normalised before being handed to the base: see
  /// [_honestCapabilities]. A caller may pass a declaration that claims
  /// video-frame progress on a platform where the observer is never
  /// started, and the base must not report a capability the adapter
  /// cannot honour.
  MediaKitPlayerAdapter({
    super.id = kMediaKitPlayerBackendId,
    PlayerAdapterCapabilities capabilities = defaultCapabilities,
    mk.Player? player,
    this.playerConfiguration,
    this.videoControllerConfiguration,
    this.customInputOpener,
    this.beforeOpen,
  }) : _injectedPlayer = player,
       super(capabilities: _honestCapabilities(capabilities));

  /// Native media_kit player configuration, applied verbatim at engine
  /// creation.
  ///
  /// Null uses media_kit's own defaults. Runtime changes travel as
  /// engine options (mpv properties), not through this field.
  final mk.PlayerConfiguration? playerConfiguration;

  /// Native media_kit_video controller configuration, applied verbatim
  /// at engine creation.
  final mkv.VideoControllerConfiguration? videoControllerConfiguration;

  /// Opener for app-owned inputs, injected by the host.
  ///
  /// A source carrying the [kMediaKitCustomInputKey] recipe in its
  /// metadata is opened through this callback instead of
  /// `player.open(Media)` — the host owns the input (a loopback lease,
  /// a relay socket) and hands it to the engine itself. Contract glue,
  /// not configuration: the adapter stores nothing and decides nothing
  /// about the input's contents.
  final Future<void> Function(mk.Player player, Object recipe)? customInputOpener;

  /// Per-source engine properties, injected by the host.
  ///
  /// Runs from [onBeforeOpen]: after the engine exists and before it is handed
  /// the URL, so a property the host derives from the source itself (a demuxer
  /// it already knows from the platform's manifest, a proxy that must not apply
  /// to a loopback input) lands on the open that needs it. Assembly-time engine
  /// options cannot express this — they are one value for the adapter's whole
  /// lifetime, while the answer here changes with each source.
  ///
  /// Contract glue like [customInputOpener]: the adapter stores nothing and
  /// decides nothing about which properties the host wants applied.
  final Future<void> Function(mk.Player player, PlayerSource source)? beforeOpen;

  /// Narrows [capabilities] to what this platform actually implements.
  ///
  /// The decoded-frame heartbeat is Windows-only (see
  /// [_frameProgressSupported]), so on every other platform
  /// `supportsVideoFrameProgress` must be reported as `false`.
  ///
  /// This matters beyond bookkeeping: the live watchdog bundle arms a
  /// frame-stall timer from this flag alone. Reporting `true` where no
  /// heartbeat can ever arrive makes the watchdog declare a stall on a
  /// perfectly healthy stream, and recovery then tears the stream down
  /// and reopens it on every timeout, forever.
  ///
  /// `supportsScreenshot` is narrowed the same way: mpv's `screenshot`
  /// needs the native backend, so the web build must not claim it. Engine
  /// options are property writes through the same surface and are
  /// narrowed with it.
  static PlayerAdapterCapabilities _honestCapabilities(PlayerAdapterCapabilities capabilities) {
    var result = capabilities;

    if (!_frameProgressSupported && result.supportsVideoFrameProgress) {
      result = result.copyWith(supportsVideoFrameProgress: false);
    }

    if (kIsWeb && result.supportsScreenshot) {
      result = result.copyWith(supportsScreenshot: false);
    }

    // Engine options are mpv property writes through NativePlayer, so the
    // web build has no surface to write to; every option would come back
    // `unsupported` and the caller would rebuild players for nothing.
    if (kIsWeb && result.supportsEngineOptions) {
      result = result.copyWith(supportsEngineOptions: false);
    }

    // The composite side channel is mpv's `audio-files` / `sub-files` list,
    // reached through NativePlayer commands. On web media_kit drives an HTML
    // video element with no such platform surface, so keeping the declared
    // externalAudio support would let the planner route a DASH pair here and
    // then drop the audio at the first null platform — a silent failure with
    // a permission slip. Web takes the honest `none`, so a composite source
    // there is refused with a reason instead of playing video-only.
    if (kIsWeb && result.compositeSupport != CompositeSupport.none) {
      result = result.copyWith(compositeSupport: CompositeSupport.none);
    }

    return result;
  }

  /// Whether this platform starts the decoded-frame observer.
  static bool get _frameProgressSupported => defaultTargetPlatform == TargetPlatform.windows;

  final mk.Player? _injectedPlayer;

  // ---------------------------------------------------------------------------
  // Surface
  // ---------------------------------------------------------------------------

  /// Resizes the native render target without recreating the player.
  ///
  /// Pass null to return to the intrinsic decoded size. Delegates to the
  /// video controller's native resize; the surface picks the change up in
  /// place.
  Future<void> setRenderTargetSize({int? width, int? height}) async {
    final controller = _videoController;
    if (controller == null) return;
    await controller.setSize(width: width, height: height);
  }

  // ---------------------------------------------------------------------------
  // Internal state
  // ---------------------------------------------------------------------------

  mk.Player? _player;
  mkv.VideoController? _videoController;

  final List<StreamSubscription<dynamic>> _subscriptions = [];

  /// What the device is, as far as the platform probe could say.
  ///
  /// Falls back to the process's own CPU count when nothing was probed, which
  /// is the one device fact a Dart process can read by itself.

  /// What the device can decode, and in hardware or not.
  ///
  /// Unknown when the host attached no provider; the adapter then leaves the
  /// engine's own behaviour alone instead of guessing.
  PlatformCodecCapabilities _codecs = PlatformCodecCapabilities.unknown;

  /// Codec of the video track mpv reported for the current source.
  ///
  /// The container says nothing about this: an MP4 carries H.264, HEVC or AV1,
  /// and which decoder to reach for depends on the codec.

  bool _audioOutputSuppressed = false;

  /// Whether the current source is a live (non-seekable) stream.
  ///
  /// Rate changes are ignored for live sources: mpv would happily
  /// pitch-shift a broadcast that has no meaningful playback speed.
  bool _liveSource = false;

  /// The option keys the caller has written by name, so the live-open table
  /// never replaces a tuning the host asked for.
  final Set<String> _hostOptionKeys = <String>{};

  /// Whether [mpvLiveOpenDefaults] has already been written to this player.
  ///
  /// mpv options persist across `loadfile` — they are player state, not
  /// per-load state — and nothing else writes them (media_kit sets its own
  /// table once at player creation, then never again), so the table only
  /// needs to reach the engine once.
  bool _liveOpenDefaultsApplied = false;

  /// Whether the composite side channels hold state this adapter wrote.
  ///
  /// The `audio-files` / `sub-files` lists, `audio-delay` and the external
  /// fetch headers are player-global and survive every load; this flag lets
  /// the next open pay for resetting them only after a composite source
  /// actually wrote some. See [_resetCompositeSideChannels].
  bool _compositeSideChannelsUsed = false;

  /// The composite request headers currently sitting on the player, or null.
  ///
  /// Written before the load starts (see the pre-load write in
  /// [onBeforeOpen]) and by the per-track path only when the set differs.
  /// The value equality lets the attach and its retry skip the
  /// clear-and-rebuild write when the headers are already in place — a
  /// rebuild is itself a window where a fetch could catch a half-written
  /// list, which is the failure the pre-load write exists to prevent.
  Map<String, String>? _compositeHeadersOnPlayer;

  /// Retires the previous attach's track verifier: every attach and every
  /// side-channel reset advances it, and a watcher whose generation no
  /// longer matches stops where it stands. See [_verifyExternalAudioTrack].
  int _compositeAttachGeneration = 0;

  bool _playingNow = false;
  bool _bufferingNow = false;
  bool _hasOpened = false;

  late final _MpvDiagnosticGate _diagnostics = _MpvDiagnosticGate(onError: _reportDiagnostic);

  void _reportDiagnostic(String message, PlayerErrorCode code) {
    reportEngineError(message: message, code: code);
  }

  /// Reduces libmpv's per-frame `time-pos` events to a UI cadence.
  ///
  /// See [PositionThrottle]: forwarding every frame's position would rebuild the
  /// transport state and repaint every listener some 60 times a second per
  /// player, which is the difference between a smooth feed and a stuttering one.
  final PositionThrottle _positionThrottle = PositionThrottle();

  int? _width;
  int? _height;

  double _lastEmittedVolume = -1;

  BoxFit _videoFit = BoxFit.contain;

  /// Fit as a listenable, so a custom [build] implementation can react
  /// to [setVideoFit] without owning the notifier.
  ValueListenable<BoxFit> get fitListenable => _fitNotifier;

  /// mpv events are consumed through subscriptions bound once for the
  /// whole adapter lifetime, so the base's source gate stays open.
  @override
  bool get gatesSourceEvents => false;

  // ---------------------------------------------------------------------------
  // PlayerVideo
  // ---------------------------------------------------------------------------

  final ValueNotifier<BoxFit> _fitNotifier = ValueNotifier<BoxFit>(BoxFit.contain);

  /// The current viewport fit.
  BoxFit get videoFit => _videoFit;

  /// Applies the viewport fit through the surface.
  @override
  void setVideoFit(BoxFit fit) {
    if (_fitNotifier.value == fit) return;

    _videoFit = fit;
    _fitNotifier.value = fit;
  }

  /// Whether this adapter currently owns a video surface.
  @override
  bool get available => !isDisposed && !audioOnly && _videoController != null;

  /// Builds the video output widget.
  ///
  /// Deliberately bare: the surface's looks (fill, alignment, controls,
  /// subtitle view, fullscreen behaviour) belong to the host's widget,
  /// not to the adapter. Hosts that want the full native surface mount
  /// [MediaKitVideoView] with their own parameters, or build their own
  /// `mkv.Video` from [videoController].
  @override
  Widget build() {
    final controller = _videoController;

    if (controller == null) {
      return const SizedBox.shrink();
    }

    return _AdaptiveVideoHost(
      controller: controller,
      fitListenable: _fitNotifier,
      resizeOutput: !kIsWeb && defaultTargetPlatform == TargetPlatform.windows,
    );
  }

  /// No-op: [mkv.Video] owns its own surface lifecycle.
  @override
  Future<void> attach() async {}

  /// Symmetric no-op for [attach].
  @override
  Future<void> detach() async {}

  // ---------------------------------------------------------------------------
  // Accessors
  // ---------------------------------------------------------------------------

  /// The underlying media_kit player.
  ///
  /// Throws [StateError] before [onInitialize].
  mk.Player get player {
    final p = _player;

    if (p == null) {
      throw StateError('MediaKitPlayerAdapter has not been initialized.');
    }

    return p;
  }

  /// The video controller surface widgets bind to.
  mkv.VideoController? get videoController => _videoController;

  /// Whether decoded video frames have been observed for the current
  /// source.
  bool get hasDecodedVideoFrame => _hasDecodedVideoFrame;

  bool _hasDecodedVideoFrame = false;

  /// Minimum spacing between published decoded-frame heartbeats.
  static const int frameHeartbeatIntervalMs = 1000;

  final Stopwatch _frameHeartbeatClock = Stopwatch();

  Timer? _frameHeartbeatTimer;

  bool _frameHeartbeatInFlight = false;

  int _lastFrameHeartbeatMs = -frameHeartbeatIntervalMs;

  /// Minimum spacing between published buffer metrics snapshots.
  static const int bufferIntervalMs = 500;

  final Stopwatch _bufferClock = Stopwatch()..start();

  int _lastBufferMs = -bufferIntervalMs;

  /// Minimum spacing between published loudness readings. The probe's
  /// metadata updates far faster than a meter needs to repaint.
  static const int loudnessIntervalMs = 200;

  final Stopwatch _loudnessClock = Stopwatch();

  int _lastLoudnessMs = -loudnessIntervalMs;

  /// Whether the current platform drives the compat-mode surface.

  /// Whether the current platform supports the video frame progress
  /// heartbeat implementation.
  ///
  /// The native `estimated-vf-fps` observation is intentionally limited
  /// to Windows. Other platforms do not start the observer and do not
  /// emit video frame progress events.
  bool get _supportsVideoFrameProgress => _frameProgressSupported;

  /// Ensures the media_kit native libraries are loaded.
  static void ensureInitialized() {
    mk.MediaKit.ensureInitialized();
  }

  // ---------------------------------------------------------------------------
  // Engine contract
  // ---------------------------------------------------------------------------

  @override
  Future<void> onInitialize(PlayerAdapterContext context) async {
    _player = _injectedPlayer ?? mk.Player(configuration: playerConfiguration ?? const mk.PlayerConfiguration());
    MediaCoreLog.info(LogCategory.lifecycle, 'media_kit player created');

    // The device budget must be known before the video controller and the
    // native property contract are built, because both branch on it. It now
    // arrives with the adapter context: the kernel stamps what the platform
    // probe answered into every session.
    _codecs = context.codecs;

    _videoController = _buildVideoController();

    _subscribeStreams();

    // Video frame progress is intentionally Windows-only, polled at 1 Hz
    // instead of observing `estimated-vf-fps` at 60 Hz (which acquires libmpv's
    // core lock synchronously on the UI isolate every video frame).
    if (_supportsVideoFrameProgress) {
      _observeDecodedFrames();
    }

    // Options the caller pushed before this adapter was initialized ride
    // along to the engine's first moment. The writes are independent, so
    // they are issued together and media_kit's command lock executes them
    // in the order listed, instead of paying one awaited round trip per
    // option before the engine can open anything.
    final stashed = consumeStashedEngineOptions();
    if (stashed.isNotEmpty) {
      // A key the caller named is theirs, not a default's: the live-open
      // table leaves anything written by name alone.
      _hostOptionKeys.addAll(stashed.map((option) => option.key));
      _maybeObserveLoudness(stashed);
      await Future.wait(<Future<bool>>[for (final EngineOption option in stashed) _applyNativeOption(option)]);
    }

    // Keep non-live players (wallpaper, previews, VOD) memory-bounded too:
    // media_kit defaults to 32+32 MiB with `cache-on-disk: yes`.
    final baseline = <Future<bool>>[
      if (!_hostOptionKeys.contains('cache-on-disk')) _setNativeProperty('cache-on-disk', 'no'),
      if (!_hostOptionKeys.contains('demuxer-max-back-bytes')) _setNativeProperty('demuxer-max-back-bytes', '4194304'),
    ];
    if (baseline.isNotEmpty) {
      await Future.wait(baseline);
    }
  }

  @override
  Future<List<EngineOptionOutcome>> onApplyEngineOptions(List<EngineOption> options) async {
    // mpv takes property writes on a running player through
    // `NativePlayer.setProperty`; the request is delivered to the live
    // instance and the engine applies what its runtime allows. An
    // option the engine refuses is reported as unsupported rather than
    // applied, so the caller can rebuild the player with it instead of
    // assuming the tuning landed. A list value is not a property write:
    // see [mpvListOptionCommands].
    //
    // The writes are independent, so they are all issued before the first
    // is awaited — the host applies several options on the open path, and
    // one awaited round trip per option delayed the open for nothing.
    // media_kit's command lock still executes them in the order listed,
    // and each outcome lands back at its option's index.
    _hostOptionKeys.addAll(options.map((option) => option.key));
    _maybeObserveLoudness(options);

    final applied = await Future.wait(<Future<bool>>[
      for (final EngineOption option in options) _applyNativeOption(option),
    ]);

    return <EngineOptionOutcome>[
      for (final bool ok in applied)
        if (ok) EngineOptionOutcome.appliedLive else EngineOptionOutcome.unsupported,
    ];
  }

  /// Normalizes a scalar option value into mpv's string dialect.
  ///
  /// A [List] does not come through here: mpv has no string form for a list
  /// property write, so those travel as commands instead — see
  /// [mpvListOptionCommands].
  String _mpvOptionValue(Object? value) {
    return switch (value) {
      null => '',
      final bool flag => flag ? 'yes' : 'no',
      final String text => text,
      final other => '$other',
    };
  }

  @override
  Future<void> onBeforeOpen(PlayerSource source) async {
    _liveSource = source.isLive;
    _hasDecodedVideoFrame = false;
    _lastFrameHeartbeatMs = -frameHeartbeatIntervalMs;
    _diagnostics.beginOpen();

    // Whatever a previous composite source left in mpv's side channels
    // (external tracks, alignment delay, request headers) is player-global
    // and would otherwise reach this load. See [_resetCompositeSideChannels].
    if (_compositeSideChannelsUsed) {
      _compositeHeadersOnPlayer = null;
      await _resetCompositeSideChannels();
    } else {
      _compositeHeadersOnPlayer = null;
    }

    // A composite's request headers go on the player before the load starts,
    // not with the track work after it: mpv's demuxer threads race the
    // runtime writes, and a fetch that wins the race goes out with half the
    // header set — user-agent without Referer — which Bilibili's CDN edges
    // answer with 403 (both must be present; observed on the wire through a
    // header-logging proxy, and reproduced at a few-percent rate by the
    // harness). Written here the headers are part of the option state the
    // very first fetch sees, for the primary as much as for the external
    // essences. media_kit's own load hook re-writes the same values for the
    // primary mid-load; identical content, so that late write is a no-op.
    final compositeSource = MediaSourceBridge.compositeFromPlayerSource(source);
    final nativeBeforeLoad = _player?.platform;
    if (compositeSource != null && nativeBeforeLoad != null && source.hasHeaders) {
      final applied = await _applyTrackNetworkHeaders(nativeBeforeLoad, source.headers!.values);
      _compositeHeadersOnPlayer = applied ? source.headers!.values : null;
    }

    // The properties a live input needs are set here rather than at creation
    // because they describe the input, not the player, and the player outlives
    // the room whose stream it opens next.
    if (_liveSource) await _applyLiveOpenDefaults();

    // A suppressed room must not blip audio between the load starting and
    // [onAfterOpen] re-applying the mute: mpv reads `aid` at track selection,
    // so writing it before the load covers the whole window.
    if (_audioOutputSuppressed) {
      try {
        await player.setAudioTrack(mk.AudioTrack.no());
      } on Object catch (error) {
        // Best-effort; some builds reject track selection before open.
        MediaCoreLog.warning(LogCategory.audio, 'audio track suppression failed', error: error);
      }
    }

    final hook = beforeOpen;
    if (hook != null) await hook(player, source);
  }

  /// Writes [mpvLiveOpenDefaults] except where the caller has named the key.
  ///
  /// Written once per player: mpv options persist across `loadfile`, and
  /// nothing but this table ever writes them, so re-writing the same five
  /// values on every live open was five serialized native writes on the
  /// open path bought for nothing. The first live open pays for the table;
  /// the writes themselves are independent, so they are issued together and
  /// media_kit's command lock keeps the listed order — the same shape
  /// media_kit's own player-creation path uses.
  ///
  /// A rejected property is logged by [_setNativeProperty] and is not fatal:
  /// an mpv build without the option opens the stream on its own budget, which
  /// is what happened before this table existed.
  Future<void> _applyLiveOpenDefaults() async {
    if (_liveOpenDefaultsApplied) return;
    _liveOpenDefaultsApplied = true;

    await Future.wait(<Future<bool>>[
      for (final entry in mpvLiveOpenDefaults.entries)
        if (!_hostOptionKeys.contains(entry.key)) _setNativeProperty(entry.key, entry.value),
    ]);
  }

  /// Returns mpv's composite side channels to engine defaults.
  ///
  /// The side channel works by writing player-global mpv state: the
  /// `audio-files` / `sub-files` lists, `audio-delay`, and the request
  /// headers (`http-header-fields`, `user-agent`) that every external
  /// fetch uses. mpv carries all of it across `loadfile`, and media_kit's
  /// own load hook only ever *sets* headers for a source that has them —
  /// it never clears — so without this reset the next source inherited the
  /// previous room's external tracks (whose dead URLs were fetched on
  /// every open), its alignment delay, and, when it opened without headers
  /// of its own, its Referer and Cookie.
  ///
  /// Runs before a load, once any of this state was ever written; sources
  /// that never used the side channel pay nothing.
  Future<void> _resetCompositeSideChannels() async {
    _compositeSideChannelsUsed = false;
    _compositeAttachGeneration++;

    await Future.wait(<Future<bool>>[
      _runNativeCommand(<String>['change-list', 'audio-files', 'clr', '']),
      _runNativeCommand(<String>['change-list', 'sub-files', 'clr', '']),
      _runNativeCommand(<String>['change-list', 'http-header-fields', 'clr', '']),
      _setNativeProperty('audio-delay', '0'),
      // mpv's documented default; the composite path overwrote it for its
      // own external fetches and neither value must leak into the next
      // source's requests.
      _setNativeProperty('user-agent', 'libmpv'),
    ]);
  }

  @override
  Future<void> onOpen(PlayerSource source) async {
    final recipe = source.metadata[kMediaKitCustomInputKey];
    final opener = customInputOpener;

    if (recipe != null || source.protocol == SourceProtocol.custom) {
      if (opener == null || recipe == null) {
        throw UnsupportedError(
          'Source carries a $kMediaKitCustomInputKey recipe but no '
          'customInputOpener is registered on the adapter.',
        );
      }

      await opener(player, recipe);
    } else {
      // `play: false` because media_kit's open() plays by default and the
      // kernel owns that decision: it issues the explicit play() when the
      // caller asked for autoPlay, so an open(autoPlay: false) must stay
      // paused instead of audibly starting on its own.
      await player.open(
        mk.Media(source.uri.toString(), httpHeaders: source.hasHeaders ? source.headers!.values : null),
        play: false,
      );
      // A composite (Bilibili DASH: video.m4s + audio.m4s) arrives here with
      // the primary video URI flattened by [MediaSourceBridge] and the full
      // track list parked in metadata. MPV has no native merge, so the extra
      // audio essences are loaded into the current file with `audio-add`.
      await _attachCompositeAudio(source);
    }

    // A new video's position has nothing in common with the last one reported:
    // the first tick must reach the UI at once instead of waiting out a gap.
    _positionThrottle.reset();
    _hasOpened = true;

    MediaCoreLog.info(
      LogCategory.player,
      'opened source',
      fields: <String, Object?>{'uri': source.uri.toString(), 'live': _liveSource},
    );

    if (audioOnly) {
      await _applyAudioOnly(true);
    }

    _diagnostics.finishOpen();
  }

  /// Routes a [CompositeMediaSource]'s extra audio through MPV's `audio-add`
  /// command and its subtitles through the `sub-files` side channel.
  ///
  /// No-op for progressive sources and for composites with at most one audio
  /// track already served by the primary. Attachment is best-effort for extra
  /// language tracks, but failure of the preferred track is reported through
  /// the adapter error stream: "the video plays and nobody noticed the audio
  /// is gone" is the one outcome this composite model exists to prevent.
  Future<void> _attachCompositeAudio(PlayerSource source) async {
    final composite = MediaSourceBridge.compositeFromPlayerSource(source);
    if (composite == null) return;

    // DASH representations need not start at the same instant; MPV has no
    // per-external-file offset option, so the shared-clock alignment the
    // composition layer computed is applied as the one global knob that
    // means the same thing: `audio-delay` (seconds, audio lags when
    // positive). Zero for the ordinary same-period pair, so the property is
    // left alone unless something actually trails.
    final timeline = MediaTimeline.from(composite);
    final videoEntry = timeline.primary;

    final primaryUri = composite.primaryVideo?.uri ?? composite.primaryAudio?.uri;
    final generation = ++_compositeAttachGeneration;
    // Wait for mpv's asynchronous `loadlist` + `on_load` hook to finish opening
    // the primary video before applying side-channel headers and `audio-add`.
    // Without this barrier, media_kit's `on_unload`/`on_load` hook can clear or
    // overwrite `http-header-fields` and drop an early `audio-add` command,
    // causing Bilibili DASH audio fetches to fail with HTTP 403 or disappear.
    final native = _player?.platform;
    if (native == null) {
      _warnNoSideChannel();
      return;
    }
    for (var i = 0; i < 60; i++) {
      if (generation != _compositeAttachGeneration || _player == null) return;
      final count = int.tryParse(await _readNativeProperty('track-list/count') ?? '') ?? 0;
      if (count > 0) break;
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    if (generation != _compositeAttachGeneration || _player == null) return;

    var firstAudio = true;
    var audioIndex = 0;
    for (final track in composite.audioTracks) {
      if (track.uri == primaryUri) continue; // already the open() target
      final url = track.uri.toString();
      if (url.isEmpty) continue;

      if (firstAudio) {
        _compositeSideChannelsUsed = true;
        await _applyAudioAlignment(native, timeline, videoEntry);
        firstAudio = false;
      }

      // mpv fetches an external `audio-files` entry with its GLOBAL network
      // options, not the per-Media httpHeaders the primary open() carried, so
      // mirror the track's request headers onto the player first (Referer /
      // Cookie via http-header-fields; User-Agent via its own option). When
      // the set already sits there from the pre-load write, leave it alone:
      // this path clears and rebuilds the list, and a fetch started by the
      // very `audio-add` below could catch the rebuilt-in-progress state —
      // the exact race the pre-load write exists to close.
      _compositeSideChannelsUsed = true;
      final trackHeaders = track.headers?.values ?? const <String, String>{};
      if (!sameCompositeHeaders(_compositeHeadersOnPlayer ?? const <String, String>{}, trackHeaders)) {
        final applied = await _applyTrackNetworkHeaders(native, trackHeaders);
        _compositeHeadersOnPlayer = applied && trackHeaders.isNotEmpty ? trackHeaders : null;
      }
      final isRequired = audioIndex == 0;
      try {
        await (native as dynamic).command(externalAudioAddCommand(url, track, selected: isRequired));
      } on Object catch (error) {
        MediaCoreLog.warning(
          LogCategory.renderer,
          'composite audio-add failed for $url: $error',
          fields: <String, Object?>{'kind': track.kind.name, if (track.language != null) 'language': track.language},
        );
        if (isRequired) {
          reportEngineError(
            message: 'The external audio track could not be loaded',
            code: PlayerErrorCode.trackAttachFailed,
            cause: error,
          );
          return;
        }
      }
      audioIndex++;
      unawaited(_verifyExternalAudioTrack(native, track, url, generation, isRequired: isRequired));
    }

    // Subtitles ride the same side channel. mpv's `sub-files` takes file
    // URLs; a DASH `text` representation served as WebVTT is exactly such a
    // file, so declaring the essence and never attaching it was just a gap
    // in this loop, not a limit of the engine.
    for (final track in composite.subtitleTracks) {
      final url = track.uri.toString();
      if (url.isEmpty) continue;
      final native = _player?.platform;
      if (native == null) {
        _warnNoSideChannel();
        return;
      }
      _compositeSideChannelsUsed = true;
      await _applyTrackNetworkHeaders(native, track.headers?.values ?? const <String, String>{});
      await _sideChannelAppend(native, 'sub-files', url, track);
    }
  }

  /// The composite side channel needs mpv's native command surface; say so
  /// once instead of dropping the remaining essences in silence.
  void _warnNoSideChannel() {
    MediaCoreLog.warning(
      LogCategory.renderer,
      'composite side channel unavailable: no mpv NativePlayer on this '
      'platform; extra audio and subtitle essences were not attached',
    );
  }

  /// Appends one URL to an mpv list option, logging rather than throwing.
  Future<void> _sideChannelAppend(dynamic native, String list, String url, MediaTrack track) async {
    try {
      await (native as dynamic).command(<Object>['change-list', list, 'append', url]);
    } on Object catch (error) {
      MediaCoreLog.warning(
        LogCategory.renderer,
        'composite $list attach failed for $url: $error',
        fields: <String, Object?>{
          'list': list,
          'kind': track.kind.name,
          if (track.language != null) 'language': track.language,
        },
      );
    }
  }

  /// Applies the composition layer's alignment as mpv's `audio-delay`.
  Future<void> _applyAudioAlignment(dynamic native, MediaTimeline timeline, TimelineTrack? video) async {
    if (video == null) {
      return;
    }
    final audio = timeline.tracks.where((entry) => entry.track.kind == MediaTrackType.audio).firstOrNull;
    if (audio == null || audio.offset == video.offset) {
      return; // aligned; leave the user's own delay untouched
    }
    final seconds = (audio.offset - video.offset).inMicroseconds / 1000000;
    try {
      await (native as dynamic).setProperty('audio-delay', seconds);
    } on Object catch (error) {
      MediaCoreLog.warning(LogCategory.renderer, 'composite audio-delay ${seconds}s rejected by mpv: $error');
    }
  }

  /// Sets the player-global HTTP headers MPV uses for side-channel inputs.
  /// `user-agent` is its own option; every other header goes into the
  /// `http-header-fields` list as a `Name: value` line (replaced wholesale so
  /// a re-attach never stacks duplicates).
  ///
  /// Validation is the framework's single rule — see [HttpHeaderSanitizer].
  /// A header that cannot be sent exactly as given is refused here rather
  /// than dropped: this path feeds the side-channel essences, so a silently
  /// missing Referer shows up as an audio track that 403s while the video
  /// keeps playing.
  /// Puts [headers] on the player's network state for the external fetches.
  ///
  /// Returns whether the whole set actually landed: the caller records the
  /// applied set to skip redundant rewrites, and a set recorded as present
  /// when mpv refused it would suppress the one retry that could fix the
  /// fetch. An empty [headers] is vacuously applied.
  Future<bool> _applyTrackNetworkHeaders(dynamic native, Map<String, String> headers) async {
    if (headers.isEmpty) return true;

    final Map<String, String> sanitized;
    try {
      // HttpHeaderSanitizer refuses a header it cannot send rather than
      // rewriting it — the framework's single rule. This path is best-effort
      // like the rest of the side channel: the refusal must keep these
      // headers off the wire, not abort the whole open the primary video is
      // waiting on, so the error is logged loudly and the essence attaches
      // without them (a CDN that required one will 403 on the stream
      // prefix, which the error path reports).
      sanitized = HttpHeaderSanitizer.sanitize(headers);
    }
    // HttpHeaderError extends ArgumentError, so the lint objects to the
    // catch; refusing this particular Error is the framework's documented
    // contract (see HttpHeaderSanitizer) and the repo-wide pattern.
    // ignore: avoid_catching_errors
    on HttpHeaderError catch (error) {
      MediaCoreLog.warning(
        LogCategory.network,
        'side-channel request headers were refused: ${error.message}; the '
        'essence will be fetched without them',
        error: error,
      );
      return false;
    }
    final userAgent = sanitized.remove('user-agent');

    var applied = true;
    if (userAgent != null) {
      try {
        await (native as dynamic).setProperty('user-agent', userAgent);
      } on Object catch (error) {
        // The side-channel fetch runs without a user agent, which is exactly
        // the request a CDN answers with 403; the audio track then fails for
        // a reason nothing else would report.
        MediaCoreLog.warning(LogCategory.network, 'side-channel user-agent was not applied: $error', error: error);
        applied = false;
      }
    }

    if (sanitized.isEmpty) return applied;
    final fields = HttpHeaderSanitizer.mpvFields(sanitized);
    try {
      // Use per-entry `change-list` append commands so header values containing
      // commas (such as User-Agent or Cookie) are never split by mpv's string
      // list parser, and avoid passing a List to `setProperty(String, String)`.
      for (final command in mpvListOptionCommands('http-header-fields', fields)) {
        await (native as dynamic).command(command);
      }
    } on Object catch (error) {
      // Best-effort fallback if a host build lacks `change-list`.
      try {
        await (native as dynamic).setProperty('http-header-fields', fields.join(','));
      } on Object catch (fallbackError) {
        MediaCoreLog.warning(
          LogCategory.network,
          'side-channel request headers were not applied in either form '
          '($error / $fallbackError); the extra essences will be '
          'fetched without Referer or Cookie',
          error: fallbackError,
        );
        applied = false;
      }
    }
    return applied;
  }

  /// Watches mpv's track list for the external audio the side channel was
  /// just handed, and names it when the engine left it unselected.
  ///
  /// An `audio-files` append mpv cannot fetch — a 403 on a signed URL, a
  /// referer it refused — leaves no trace in the track list and no error on
  /// any Dart path: the video plays and the audio is simply gone, which is
  /// the one outcome this composite model exists to keep loud. So the
  /// watcher polls for the track the append named: it appears and rides the
  /// selection, or the log says so with the URL. Fire-and-forget — the open
  /// path never waits on it — and a newer attach or a side-channel reset
  /// retires it through the generation. Only [isRequired] failures reach the
  /// error stream; optional language tracks keep best-effort behavior.
  ///
  /// The window is generous on purpose — twelve seconds, not the eight a
  /// fast CDN taught. A PCDN edge can spend that long on TLS and probing
  /// before the demuxer opens, and a track that lands at second nine is a
  /// working audio track, not a failure; reporting at second eight made the
  /// host tear down a source mpv was still loading. When nothing appeared,
  /// one `audio-add` retry re-issues the append — a refused handshake or a
  /// dropped connection does recur — and gets six more seconds.
  Future<void> _verifyExternalAudioTrack(
    dynamic native,
    MediaTrack track,
    String url,
    int generation, {
    required bool isRequired,
  }) async {
    const pause = Duration(milliseconds: 250);
    for (var round = 0; round < 2; round++) {
      if (round > 0) {
        MediaCoreLog.warning(
          LogCategory.renderer,
          'the composite audio never appeared; removing the dead entry and '
          're-issuing audio-add once',
          fields: <String, Object?>{'url': url},
        );
        // A failed external track entry stays failed: re-issuing audio-add
        // over it only re-selects the dead probe, which is why the one
        // retry never helped. Remove the entry first so the retry actually
        // re-fetches the URL — with the headers as they stand on the player
        // now, which the pre-load write already put in place.
        await _removeExternalAudioTrack(native, url);
        final retryHeaders = track.headers?.values ?? const <String, String>{};
        if (!sameCompositeHeaders(_compositeHeadersOnPlayer ?? const <String, String>{}, retryHeaders)) {
          final applied = await _applyTrackNetworkHeaders(native, retryHeaders);
          _compositeHeadersOnPlayer = applied && retryHeaders.isNotEmpty ? retryHeaders : null;
        }
        try {
          await (native as dynamic).command(externalAudioAddCommand(url, track, selected: isRequired));
        } on Object catch (error) {
          MediaCoreLog.warning(
            LogCategory.renderer,
            'composite audio-add retry failed for $url: $error',
            fields: <String, Object?>{'kind': track.kind.name, if (track.language != null) 'language': track.language},
          );
          break;
        }
      }
      final attempts = round == 0 ? 48 : 24;
      for (var i = 0; i < attempts; i++) {
        await Future<void>.delayed(pause);
        if (generation != _compositeAttachGeneration || _player == null) return;
        final entry = await _externalAudioEntry(native);
        if (entry == null) continue;
        final (index, id, selected) = entry;
        if (selected == 'true') return;
        await _setNativeProperty('aid', id);
        // Re-read through the JSON list: a flag's sub-property string form is
        // `yes`/`no`, never `true` — the old string compare named aid and then
        // reported the selection it had just made as failed.
        final entriesAfter = await _trackListEntries();
        final now = (entriesAfter != null && index < entriesAfter.length)
            ? '${(entriesAfter[index] as Map?)?['selected'] == true}'
            : 'false';
        if (now == 'true') {
          MediaCoreLog.info(
            LogCategory.renderer,
            'the composite audio was attached but left unselected; aid named',
            fields: <String, Object?>{'url': url, 'aid': id},
          );
        } else {
          MediaCoreLog.error(
            LogCategory.renderer,
            'the composite audio stayed unselected after naming aid $id',
            fields: <String, Object?>{'url': url, 'selected': now},
          );
          if (isRequired) {
            reportEngineError(
              message: 'The external audio track could not be selected',
              code: PlayerErrorCode.trackAttachFailed,
              cause: StateError('MPV rejected audio track $id'),
            );
          }
        }
        return;
      }
    }
    MediaCoreLog.error(
      LogCategory.renderer,
      'the composite audio never became a playable track; the video plays '
      'silent. The side-channel fetch failed below mpv — check the URL and '
      'the headers it was handed',
      fields: <String, Object?>{'url': url},
    );
    if (isRequired) {
      reportEngineError(
        message: 'The external audio track did not become playable',
        code: PlayerErrorCode.trackAttachFailed,
        cause: const FormatException('MPV did not expose the external audio track'),
      );
    }
  }

  /// The first audio track in mpv's list that came from the side channel:
  /// its index in the list, its id and whether it is selected — null while
  /// the demuxer has not opened it yet.
  ///
  /// The whole list is read once as JSON instead of walking
  /// `track-list/$i/...` sub-properties: mpv renders a flag's string form as
  /// `yes`/`no`, and a watcher comparing those to `true` sees nothing — the
  /// track sits in the list, selected and playing, while the watcher keeps
  /// reporting it missing (this exact blindness turned a working attach into
  /// a destructive remove-and-retry cascade).
  Future<(int, String, String)?> _externalAudioEntry(dynamic native) async {
    final entries = await _trackListEntries();
    if (entries == null) return null;
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (entry is! Map) continue;
      if (entry['type'] != 'audio') continue;
      if (entry['external'] != true) continue;
      return (i, '${entry['id'] ?? ''}', entry['selected'] == true ? 'true' : 'false');
    }
    return null;
  }

  /// mpv's `track-list` decoded from its JSON string form, or null when the
  /// engine has no answer — the one read that carries booleans as booleans.
  Future<List<Object?>?> _trackListEntries() async {
    final raw = await _readNativeProperty('track-list');
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  /// Removes the external audio track entry mpv kept for [url], if any.
  ///
  /// A probe that failed — a refused fetch leaves the entry with no playable
  /// stream — stays failed for the life of the file: `audio-add` over it only
  /// re-selects the corpse. Removing the entry is what lets a retry actually
  /// fetch again. Reads the JSON list: the flag sub-properties stringify as
  /// `yes`/`no` and never match `true`.
  Future<void> _removeExternalAudioTrack(dynamic native, String url) async {
    final entries = await _trackListEntries();
    if (entries == null) return;
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (entry is! Map) continue;
      if (entry['type'] != 'audio') continue;
      if (entry['external'] != true) continue;
      final filename = '${entry['external-filename'] ?? ''}';
      if (filename != url) continue;
      final id = '${entry['id'] ?? ''}';
      if (id.isEmpty) return;
      await _runNativeCommand(<String>['audio-remove', id]);
      return;
    }
  }

  @override
  Future<void> onPlay() async {
    await player.play();
    emitPlaying();
  }

  @override
  Future<void> onPause() async {
    await player.pause();
    emitPaused();
  }

  @override
  Future<void> onStop() async {
    await player.stop();

    _playingNow = false;
    _bufferingNow = false;
    _hasOpened = false;
    _diagnostics.discardSource();

    // A owed position from the stopped source must not arrive after the next
    // one starts: drop the pending value along with the gap.
    _positionThrottle.reset();

    _hasDecodedVideoFrame = false;
    _width = null;
    _height = null;

    _lastFrameHeartbeatMs = -frameHeartbeatIntervalMs;
  }

  @override
  Future<void> onSeek(Duration position) => player.seek(position);

  @override
  Future<void> onSetVolume(double volume) => player.setVolume(volume.clamp(0.0, 1.0) * 100.0);

  @override
  Future<void> silenceNow() async {
    await Future.wait<bool>(<Future<bool>>[
      _runNativeCommand(<String>['set-property', 'volume', '0']),
      _runNativeCommand(<String>['set-property', 'pause', 'true']),
    ]);
  }

  @override
  Future<void> onSetRate(double rate) {
    // Live streams have no meaningful playback speed; honouring the
    // command would pitch-shift a broadcast.
    if (_liveSource) {
      return Future<void>.value();
    }

    return player.setRate(rate);
  }

  @override
  Future<void> onClose() async {
    await player.stop();

    _hasOpened = false;
    _playingNow = false;
    _bufferingNow = false;
    _diagnostics.discardSource();

    // Reset all source-scoped presentation state so the next source
    // cannot inherit the previous source's frame / geometry state.
    _hasDecodedVideoFrame = false;
    _width = null;
    _height = null;

    _lastFrameHeartbeatMs = -frameHeartbeatIntervalMs;
    _positionThrottle.reset();
  }

  @override
  Future<void> onDispose() async {
    await Future.wait(_subscriptions.map((subscription) => subscription.cancel()));

    _subscriptions.clear();

    _positionThrottle.dispose();
    _diagnostics.close();

    // Stop the frame heartbeat timer and clock before tearing down the player.
    _frameHeartbeatTimer?.cancel();
    _frameHeartbeatTimer = null;
    if (_frameHeartbeatClock.isRunning) {
      _frameHeartbeatClock.stop();
    }

    _fitNotifier.dispose();

    // A player supplied through the constructor may be owned by the
    // caller. Only dispose players that were created by this adapter.
    if (_injectedPlayer == null) {
      await _player?.dispose();
    }

    MediaCoreLog.info(LogCategory.lifecycle, 'media_kit player disposed');

    _player = null;
    _videoController = null;
  }

  // ---------------------------------------------------------------------------
  // Extensions
  // ---------------------------------------------------------------------------

  /// Suppresses audio output for the next open.
  Future<void> setAudioOutputSuppressed({required bool suppressed}) async {
    _audioOutputSuppressed = suppressed;

    try {
      // Both directions apply at once: suppression selects "no track", and
      // un-suppressing an already-open player restores an audible track -
      // without it the player stays silent until the next open.
      await player.setAudioTrack(suppressed ? mk.AudioTrack.no() : mk.AudioTrack.auto());
    } on Object catch (error) {
      // Best-effort; some builds reject track selection before open.
      MediaCoreLog.warning(LogCategory.audio, 'audio track suppression failed', error: error);
    }
  }

  @override
  Future<void> onAfterOpen(PlayerSource source) async {
    // The suppression flag belongs to the source lifecycle: a fresh open
    // (including a recovery replay of the same source) rebuilds the audio
    // pipeline, so it must be suppressed again or sound comes back.
    if (_audioOutputSuppressed) {
      try {
        await player.setAudioTrack(mk.AudioTrack.no());
      } on Object catch (error) {
        // Best-effort.
        MediaCoreLog.warning(
          LogCategory.audio,
          'audio track suppression failed',
          error: error,
          fields: <String, Object?>{'stage': 'afterOpen'},
        );
      }
    }
  }

  @override
  Future<void> onSetAudioOnly({required bool audioOnly}) => _applyAudioOnly(audioOnly);

  Future<void> _applyAudioOnly(bool audioOnly) async {
    await player.setVideoTrack(audioOnly ? mk.VideoTrack.no() : mk.VideoTrack.auto());
  }

  /// Captures the current frame through mpv.
  ///
  /// mpv encodes the frame itself, so this returns the decoded picture at the
  /// stream's resolution — no widget needs to be on screen and no surface must
  /// be read. `image/jpeg` is what mpv encodes most cheaply, but PNG is
  /// available too, so both requested formats are honoured.
  ///
  /// Subtitles are included only when the adapter runs mpv's own subtitle
  /// renderer and the caller asked for them: burning them in is a deliberate
  /// choice, not a side effect of taking a screenshot.
  @override
  Future<Uint8List?> onCaptureFrame(ScreenshotRequest request) async {
    if (!_hasOpened) {
      return null;
    }

    final p = _player;

    if (p == null) {
      return null;
    }

    try {
      return await p.screenshot(
        format: request.mimeType,
        includeLibassSubtitles: request.includeSubtitles && _libassEnabled,
      );
    } on Object catch (error) {
      // The web backend throws instead of declaring no capability; the caller
      // falls back to the rendered surface, which is the only route there.
      MediaCoreLog.warning(LogCategory.renderer, 'captureFrame failed: $error', error: error);

      return null;
    }
  }

  /// mpv's own `audio-device-list`, already observed and cached by media_kit;
  /// the engine's current `audio-device` marks the selected entry. The web
  /// platform surface carries no list, and the empty default answers there.
  @override
  Future<List<PlayerAudioDevice>> onListAudioDevices() async {
    final p = _player;

    if (p == null) {
      return const <PlayerAudioDevice>[];
    }

    try {
      final current = p.state.audioDevice.name;
      return <PlayerAudioDevice>[
        for (final device in p.state.audioDevices)
          PlayerAudioDevice(name: device.name, description: device.description, selected: device.name == current),
      ];
    } on Object catch (error) {
      MediaCoreLog.warning(LogCategory.audio, 'listAudioDevices failed: $error', error: error);
      return const <PlayerAudioDevice>[];
    }
  }

  /// Whether mpv renders subtitles itself.
  ///
  /// Only then can `screenshot` burn them into the image. Read from the live
  /// player rather than from this package's config, because libass is a
  /// media_kit-level setting an injector can change.
  bool get _libassEnabled {
    final configuration = _player?.platform?.configuration;

    return configuration?.libass ?? false;
  }

  // Stream wiring
  // ---------------------------------------------------------------------------

  void _subscribeStreams() {
    final s = player.stream;

    _subscriptions.add(s.playing.listen(_onPlaying));

    _subscriptions.add(s.completed.listen(_onCompleted));

    _subscriptions.add(s.buffering.listen(_onBuffering));

    _subscriptions.add(s.position.listen(_onPosition));

    _subscriptions.add(s.duration.listen(_onDuration));

    _subscriptions.add(s.volume.listen(_onVolume));

    _subscriptions.add(s.width.listen(_onWidth));

    _subscriptions.add(s.height.listen(_onHeight));

    // mpv's log lines reach the adapter twice: on `error` as bare text and
    // on `log` with the mpv prefix attached. The prefix is what makes honest
    // classification possible — see [_onLog].
    _subscriptions.add(s.log.listen(_onLog));

    _subscriptions.add(s.buffer.listen(_onBuffer));

    // The track list is where the codec becomes known, and the codec is what
    // decides whether hardware decoding was ever possible.
    _subscriptions.add(s.tracks.listen(_onTracks));
  }

  /// Reports a video codec this device has no hardware decoder for.
  ///
  /// media_kit chooses the decoder through `videoControllerConfiguration`
  /// when the player is constructed, so there is no mid-playback
  /// switchover to perform here — claiming one would be a capability the
  /// surface cannot honor. What the track list can do is make the
  /// mismatch visible: without this, a device that cannot decode the
  /// stream in hardware just shows no frames and nothing says why.
  void _onTracks(mk.Tracks tracks) {
    if (tracks.audio.isNotEmpty) {
      _diagnostics.audioOutput();
    }

    for (final track in tracks.video) {
      final codec = VideoCodec.tryParse(track.codec);

      if (codec == null) {
        continue;
      }

      final hardware = _codecs.canDecodeInHardware(codec, width: _width ?? 0, height: _height ?? 0);

      if (hardware != false) {
        return;
      }

      MediaCoreLog.warning(
        LogCategory.renderer,
        'no hardware decoder for ${track.codec} on this device; frames '
        'depend on software decoding',
        fields: <String, Object?>{'codec': track.codec},
      );
      return;
    }
  }

  /// Starts the decoded-video heartbeat observer.
  ///
  /// This functionality is intentionally Windows-only.
  ///
  /// `estimated-vf-fps` is used as a video-output heartbeat. It is not
  /// treated as an exact decoded-frame counter.
  void _observeDecodedFrames() {
    if (!_supportsVideoFrameProgress) {
      return;
    }

    if (_frameHeartbeatTimer != null) {
      return;
    }

    _frameHeartbeatClock.start();
    _frameHeartbeatTimer = Timer.periodic(
      const Duration(milliseconds: frameHeartbeatIntervalMs),
      (_) => unawaited(_pollDecodedFrames()),
    );
  }

  Future<void> _pollDecodedFrames() async {
    if (isDisposed || !_hasOpened || !_playingNow || _frameHeartbeatInFlight) {
      return;
    }
    _frameHeartbeatInFlight = true;
    try {
      final value = await _readNativeProperty('estimated-vf-fps');
      if (value != null && value.isNotEmpty) {
        _onNativeFrameSignal('estimated-vf-fps', value);
      }
    } finally {
      _frameHeartbeatInFlight = false;
    }
  }

  void _maybeObserveLoudness(List<EngineOption> options) {
    if (_loudnessClock.isRunning) return;
    for (final option in options) {
      if (option.key != 'af') continue;
      if (option.value.toString().contains('ebur128')) {
        _observeLoudness();
        return;
      }
    }
  }

  void _onNativeFrameSignal(String property, String value) {
    // Frame progress is Windows-only.
    if (!_supportsVideoFrameProgress) {
      return;
    }

    if (isDisposed) return;
    if (!_hasOpened || !_playingNow) return;
    if (property != 'estimated-vf-fps') return;

    final fps = double.tryParse(value.trim());

    if (fps == null || fps <= 0) return;

    final now = _frameHeartbeatClock.elapsedMilliseconds;

    if (now - _lastFrameHeartbeatMs < frameHeartbeatIntervalMs) {
      return;
    }

    _lastFrameHeartbeatMs = now;

    _hasDecodedVideoFrame = true;

    _diagnostics.videoOutput();

    emitVideoFrameProgress();
  }

  /// Starts the loudness probe observer on mpv's `af-metadata`.
  ///
  /// Values only appear when the audio chain carries an `ebur128`
  /// filter (installed by the caller as part of its `af` graph), so
  /// an empty reading is treated as "no probe", never as silence.
  void _observeLoudness() {
    if (_loudnessClock.isRunning) {
      return;
    }

    _loudnessClock.start();

    try {
      final native = player.platform;

      // `observeProperty` lives on the concrete NativePlayer surface,
      // not on the shared platform type; probing dynamically matches
      // the frame-heartbeat observer above. Its listener is
      // `Future<void> Function(String)`: mpv formats the observed
      // property before handing it over, so af-metadata arrives as a
      // `+key=value` string rather than a map. The future is routed the
      // same way the heartbeat observer routes its own, so an async
      // failure lands in this handler instead of the zone.
      final observation =
          // observeProperty lives on the concrete NativePlayer surface, not
          // on the shared platform type; probing dynamically matches the
          // frame-heartbeat observer above.
          // ignore: avoid_dynamic_calls
          (native as dynamic).observeProperty?.call('af-metadata', (dynamic value) async {
                _onLoudnessMetadata(value?.toString() ?? '');
              })
              as Future<void>?;
      unawaited(
        observation?.catchError((Object error, StackTrace stackTrace) {
          MediaCoreLog.warning(
            LogCategory.audio,
            'observeProperty af-metadata failed: $error',
            error: error,
            stackTrace: stackTrace,
          );
        }),
      );
    } on Object catch (error, stackTrace) {
      MediaCoreLog.warning(
        LogCategory.audio,
        'observeProperty af-metadata failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _onLoudnessMetadata(String value) {
    if (isDisposed) return;
    if (!_hasOpened || !_playingNow) return;
    if (value.isEmpty) return;

    // Gate on the publish cadence before parsing: astats reports at the
    // audio frame rate — tens of callbacks a second — and parsing each one
    // only to discard it against the clock below spent the meter's budget
    // on readings nobody sees.
    final now = _loudnessClock.elapsedMilliseconds;
    if (now - _lastLoudnessMs < loudnessIntervalMs) {
      return;
    }

    final momentary = _r128Value(value, _r128MomentaryPattern);
    final shortTerm = _r128Value(value, _r128ShortTermPattern);
    if (momentary == null || shortTerm == null) return;

    _lastLoudnessMs = now;

    emitLoudnessChanged(momentary: momentary, shortTerm: shortTerm);
  }

  /// The ebur128 keys arrive as `+lavfi.r128.M=-23.1+lavfi.r128.S=-23.4`;
  /// the sign can belong to the value itself, so entries cannot just be
  /// split on `+`. The patterns are compiled once: the callback that runs
  /// them fires at the audio frame rate, and compiling a RegExp per call
  /// was the meter's dominant cost.
  static final RegExp _r128MomentaryPattern = RegExp(r'lavfi\.r128\.M=([-+]?[0-9]*\.?[0-9]+)');
  static final RegExp _r128ShortTermPattern = RegExp(r'lavfi\.r128\.S=([-+]?[0-9]*\.?[0-9]+)');

  /// Reads one ebur128 value out of mpv's map string form with [pattern].
  double? _r128Value(String metadata, RegExp pattern) {
    final match = pattern.firstMatch(metadata);
    if (match == null) return null;
    return double.tryParse(match.group(1)!);
  }

  void _onPlaying(bool playing) {
    if (_playingNow == playing) return;

    _playingNow = playing;

    _diagnostics.playback(playing: playing, buffering: _bufferingNow, audioOnly: audioOnly);

    if (playing) {
      emitPlaying();
    } else if (_hasOpened && !state.stopped && !state.completed) {
      emitPaused();
    }
  }

  void _onCompleted(bool completed) {
    if (!completed) return;

    _playingNow = false;

    // The end-of-file flag belongs to an open generation; media_kit carries
    // the same global stream across reopen, and a late EOF from the source
    // being torn down must not publish "completed" for the next one.
    if (!_hasOpened) return;

    emitCompleted();
  }

  void _onBuffering(bool buffering) {
    if (_bufferingNow == buffering) return;

    _bufferingNow = buffering;

    _diagnostics.playback(playing: _playingNow, buffering: buffering, audioOnly: audioOnly);

    // media_kit replays buffering=false on stop(); during a reopen that
    // replay belongs to the previous generation. The latch is still updated
    // above — otherwise the next real transition would be swallowed as a
    // duplicate — but nothing is published for a source that is not open.
    if (!_hasOpened) return;

    emitBuffering(buffering: buffering, resumePlaying: buffering ? null : _playingNow);
  }

  /// The throttle's emit, held as one object instead of a fresh closure per
  /// frame: this runs at frame rate, and a per-tick allocation is exactly the
  /// cost the throttle exists to remove.
  ///
  /// The `_hasOpened` gate matters because the trailing edge can land after the
  /// source was closed on another generation; a late value from the old one
  /// would leak into the new.
  late final void Function(Duration value) _emitGatedPosition = _emitGatedPositionImpl;

  void _emitGatedPositionImpl(Duration value) {
    if (_hasOpened) emitPositionChanged(value);
  }

  void _onPosition(Duration position) {
    // media_kit replays zeroed position/duration on stop(); without this
    // guard the previous source's teardown leaks into the next generation.
    if (!_hasOpened) return;

    _diagnostics.positionAdvanced(audioOnly: audioOnly);

    _positionThrottle.report(position, _emitGatedPosition);
  }

  void _onDuration(Duration duration) {
    if (!_hasOpened) return;

    emitDurationChanged(duration);
  }

  void _onVolume(double v) {
    final normalised = (v / 100.0).clamp(0.0, 1.0);

    if (normalised == _lastEmittedVolume) {
      return;
    }

    _lastEmittedVolume = normalised;

    emitVolumeChanged(normalised);
  }

  void _onWidth(int? w) {
    if (!_hasOpened) return;

    _width = w;
    _maybeEmitSize();
  }

  void _onHeight(int? h) {
    if (!_hasOpened) return;

    _height = h;
    _maybeEmitSize();
  }

  void _maybeEmitSize() {
    final w = _width;
    final h = _height;

    if (w == null || h == null || w <= 0 || h <= 0) {
      return;
    }

    _diagnostics.videoOutput();

    emitVideoSizeChangedIfChanged(w, h);
  }

  /// Forwards one mpv log line to the diagnostic gate.
  ///
  /// media_kit feeds its `error` stream from these very lines, text-only:
  /// it forwards prefixes `file`, `ffmpeg` (only `tcp:` text), `vd`, `ad`,
  /// `cplayer` and `stream`. Subscribing to `log` instead reproduces that
  /// exact set while keeping the prefix, which is what the classification
  /// needs. The gate (`media_kit_player_adapter_diagnostics.dart`) owns the
  /// classification: immediately terminal failures are reported at once,
  /// recoverable ones are held for a progress window, and a line logged
  /// while a source opens waits for that source to get under way.
  void _onLog(mk.PlayerLog log) {
    _diagnostics.log(log.prefix, log.level, log.text);
  }

  void _onBuffer(Duration buffered) {
    final now = _bufferClock.elapsedMilliseconds;
    if (now - _lastBufferMs < bufferIntervalMs) return;
    _lastBufferMs = now;
    updateMetrics((m) => m.copyWith(buffered: buffered));
  }

  // ---------------------------------------------------------------------------
  // Capabilities
  // ---------------------------------------------------------------------------

  /// The capability table this adapter reports. Each entry is argued in the
  /// comment beside it, because a claimed capability the engine cannot deliver
  /// is worse than an absent one.
  static const PlayerAdapterCapabilities defaultCapabilities = PlayerAdapterCapabilities(
    // Core playback.
    supportsLive: true,
    supportsSeek: true,
    supportsPause: true,
    supportsStop: true,
    supportsRateControl: true,
    supportsVolumeControl: true,
    supportsAudioOnly: true,
    supportsEngineOptions: true,

    // Video and rendering.
    //
    // Frame progress is declared optimistically here and narrowed per
    // platform by the constructor: the heartbeat is Windows-only, so the
    // instance reports `true` on Windows and `false` everywhere else. Do
    // not read this constant as the running adapter's answer — read
    // `adapter.capabilities`.
    supportsVideoFrameProgress: true,
    supportsVideoSizeChanged: true,
    supportsScreenshot: true,

    // Decoders.
    supportsHardwareDecoder: true,
    supportsFullscreen: true,

    // Source matching.
    supportedProtocols: MediaKitFormats.supportedProtocols,
    supportedFormats: MediaKitFormats.supportedFormats,
    // media_kit wraps libmpv on every target, and MPV combines a
    // primary URL with side-channel audio files (`--audio-file`,
    // `secondary-sid`), not a native merging API. Providers should
    // read the composite from MediaSourceBridge metadata and route
    // extra audio through mpv's side channel.
    compositeSupport: CompositeSupport.externalAudio,
  );
}

/// Hosts `mkv.Video` and debounces native output texture resizing on Windows
/// (matching the reference's 180 ms output scaling) so compact windows, PiP,
/// hover previews, and multiview panes do not allocate full 4K render targets.
final class _AdaptiveVideoHost extends StatefulWidget {
  const _AdaptiveVideoHost({
    required this.controller,
    required this.fitListenable,
    required this.resizeOutput,
  });

  final mkv.VideoController controller;
  final ValueListenable<BoxFit> fitListenable;
  final bool resizeOutput;

  @override
  State<_AdaptiveVideoHost> createState() => _AdaptiveVideoHostState();
}

final class _AdaptiveVideoHostState extends State<_AdaptiveVideoHost> {
  static const Duration _debounce = Duration(milliseconds: 180);
  static const int _minPx = 160;
  static const int _maxPx = 3840;
  static const int _minDeltaPx = 32;

  Timer? _timer;
  int? _appliedWidth;
  int? _appliedHeight;

  @override
  void didUpdateWidget(_AdaptiveVideoHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _timer?.cancel();
      _timer = null;
      _appliedWidth = null;
      _appliedHeight = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _scheduleResize(Size logicalSize, double dpr) {
    if (!widget.resizeOutput || !logicalSize.width.isFinite || !logicalSize.height.isFinite) return;
    if (logicalSize.width < 16 || logicalSize.height < 16) return;
    final rawW = (logicalSize.width * dpr).round().clamp(_minPx, _maxPx);
    final rawH = (logicalSize.height * dpr).round().clamp(_minPx, _maxPx);
    final targetW = rawW - (rawW & 1);
    final targetH = rawH - (rawH & 1);
    if (_appliedWidth != null &&
        _appliedHeight != null &&
        (targetW - _appliedWidth!).abs() < _minDeltaPx &&
        (targetH - _appliedHeight!).abs() < _minDeltaPx) {
      return;
    }
    _timer?.cancel();
    _timer = Timer(_debounce, () {
      if (!mounted) return;
      _appliedWidth = targetW;
      _appliedHeight = targetH;
      unawaited(widget.controller.setSize(width: targetW, height: targetH).catchError((Object _) {}));
    });
  }

  @override
  Widget build(BuildContext context) {
    final video = ValueListenableBuilder<BoxFit>(
      valueListenable: widget.fitListenable,
      builder: (context, fit, _) {
        return mkv.Video(
          key: ObjectKey(widget.controller),
          controller: widget.controller,
          fit: fit,
          controls: noEngineVideoControls,
          pauseUponEnteringBackgroundMode: false,
          wakelock: false,
        );
      },
    );
    if (!widget.resizeOutput) return video;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        _scheduleResize(constraints.biggest, dpr);
        return video;
      },
    );
  }
}
