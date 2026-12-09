import 'dart:async';

import 'package:media_core_audio/src/desktop_lyric/desktop_lyric_state.dart';
import 'package:media_core_audio/src/desktop_lyric/desktop_lyric_transport.dart';
import 'package:media_core_audio/src/lyric/lyric_document.dart';
import 'package:media_core_audio/src/lyric/lyric_line.dart';
import 'package:media_core_audio/src/lyric/lyric_timeline.dart';
import 'package:media_core_audio/src/permission/audio_permission.dart';
import 'package:media_core_audio/src/permission/audio_permission_service.dart';
import 'package:media_core_audio/src/player/audio_playback_controller.dart';
import 'package:media_core_audio/src/player/audio_playback_state.dart';
import 'package:media_core_audio/src/track/music_track.dart';
import 'package:media_core_logging/media_core_logging.dart';

/// Drives a desktop lyric overlay from an [AudioPlaybackController].
///
/// The controller is the whole of the logic: it follows the current track's
/// lyric, computes the active line/translation from the playback position, and
/// pushes a [DesktopLyricState] to its [DesktopLyricTransport] whenever
/// something a viewer could notice changed — a new line, a play/pause flip, a
/// style edit, a lock toggle.
///
/// The window itself is native and ships with this package (Windows layered
/// window, Android overlay window — see [DesktopLyricTransport]); on any other
/// platform [show] returns false and the caller should hide the feature.
///
/// Not pushed per position tick: an overlay is another window (its own
/// process on Android), and repainting it several times a second for identical
/// text is pure waste. Line changes and [minimumUpdateInterval]-spaced word
/// progress are what actually move the picture.
///
/// ```dart
/// final desktopLyric = DesktopLyricController(controller);
/// await desktopLyric.show();          // asks the host to draw the window
/// desktopLyric.setLocked(locked: true); // click-through
/// ```
final class DesktopLyricController {
  /// Creates a controller.
  ///
  /// [transport] defaults to the method-channel transport, which reports
  /// "unsupported" on hosts without an overlay implementation.
  DesktopLyricController(
    this.player, {
    DesktopLyricTransport? transport,
    AudioPermissionService? permissions,
    DesktopLyricStyle style = const DesktopLyricStyle(),
    this.minimumUpdateInterval = const Duration(milliseconds: 200),
    this.showTranslation = true,
    this.showRomanization = true,
    this.showTraditional = false,
    this.swapSecondary = false,
    this.onHostAction,
  }) : _transport = transport ?? MethodChannelDesktopLyricTransport(),
       _permissions = permissions ?? AudioPermissionService(),
       _style = style,
       _display = LyricDisplayOptions(
         showTranslation: showTranslation,
         showRomanization: showRomanization,
         swapTranslationAndRomanization: swapSecondary,
       ),
       _timeline = LyricTimeline(minimumUpdateInterval: minimumUpdateInterval);

  /// The music player this overlay follows.
  final AudioPlaybackController player;

  /// Minimum spacing of word-progress-only updates.
  final Duration minimumUpdateInterval;

  /// Whether translations are displayed when the lyric has them.
  final bool showTranslation;

  /// Whether romanizations are displayed when the lyric has them.
  final bool showRomanization;

  /// Whether the displayed text is traditionalized. The host transforms the
  /// text itself before the document reaches this controller; this flag only
  /// feeds the overlay menu's checkmark — and it is mutable so a runtime
  /// 繁体 toggle flips the mark without rebuilding the controller (follow it
  /// with a forced [setStyle] push so the window sees the change).
  bool showTraditional;

  /// Whether romanization is shown above translation.
  final bool swapSecondary;

  /// Handles overlay menu actions that belong to the host — font size steps,
  /// bubble skins, lyric-timeline offsets, secondary-track toggles, "open
  /// settings". The controller has no opinion on any of those: they change
  /// host-owned settings, the host persists them and calls back with new
  /// [style] / [display]. Null simply makes those menu items inert.
  final FutureOr<void> Function(DesktopLyricAction action)? onHostAction;

  final LogModule _log = MediaCoreLog.of(LogCategory.audio);

  final DesktopLyricTransport _transport;
  final AudioPermissionService _permissions;
  final LyricTimeline _timeline;

  StreamSubscription<AudioPlaybackState>? _stateSub;
  StreamSubscription<LyricPosition>? _lineSub;
  StreamSubscription<DesktopLyricAction>? _actionSub;
  StreamSubscription<AudioLoudness>? _loudnessSub;

  final StreamController<bool> _visibleChanges = StreamController<bool>.broadcast();
  final StreamController<bool> _lockedChanges = StreamController<bool>.broadcast();

  DesktopLyricStyle _style;
  LyricDisplayOptions _display;
  LyricDocument _document = LyricDocument.empty;
  DesktopLyricState? _lastPushed;
  Duration _appliedOffset = Duration.zero;

  // What the last accepted push was built from; the cheap pre-check in
  // [_push] compares these instead of allocating a state per tick.
  LyricLine? _pushedLine;
  LyricLine? _pushedNextLine;
  double _pushedProgress = 0;
  int _pushedWordIndex = -2;
  bool _pushedPlaying = false;

  /// Track whose lyric is currently loaded.
  ///
  /// Tracked here rather than read back from the player: the reload must fire
  /// exactly once per track change, and `state.track` is already the new one
  /// by the time the first position tick for it arrives.
  MusicTrack? _lyricTrack;

  bool _visible = false;
  bool _locked = false;
  bool _playing = false;
  bool _disposed = false;
  int _appliedLyricRevision = 0;

  /// The transport in use.
  DesktopLyricTransport get transport => _transport;

  /// Whether the overlay is currently shown.
  bool get visible => _visible;

  /// Whether the overlay ignores pointer input.
  bool get locked => _locked;

  /// Emits whenever the overlay is shown or hidden.
  ///
  /// Includes changes the overlay made itself — its own close button — so a
  /// host that persists the viewer's choice stays in sync with the window.
  Stream<bool> get visibleChanges => _visibleChanges.stream;

  /// Emits whenever the overlay's lock state changes, including its own
  /// lock/unlock button.
  Stream<bool> get lockedChanges => _lockedChanges.stream;

  /// Current styling.
  DesktopLyricStyle get style => _style;

  /// Which secondary tracks the overlay shows.
  LyricDisplayOptions get display => _display;

  /// The lyric being displayed.
  LyricDocument get document => _document;

  /// The last state pushed to the overlay.
  DesktopLyricState? get lastPushed => _lastPushed;

  /// Whether the host can draw an overlay at all.
  Future<bool> isSupported() => _transport.isSupported();

  /// Whether the overlay permission is granted right now.
  Future<bool> hasPermission() => _permissions.isGranted(AudioPermission.desktopLyricOverlay);

  /// Shows the overlay, obtaining the permission it needs first.
  ///
  /// One call, including the awkward part: where an overlay needs
  /// authorization (Android's "draw over other apps"), this awaits the system
  /// settings round trip — the user is sent there, and the future answers once
  /// they have toggled the switch. Returns false when the platform has no
  /// overlay or the user refused, in which case the caller simply does not
  /// offer the feature.
  Future<bool> show() async {
    if (_disposed) {
      return false;
    }

    if (!await _permissions.request(AudioPermission.desktopLyricOverlay)) {
      return false;
    }

    // Load (or take) the lyric before the window appears: the overlay is a
    // separate window, and one that pops up empty and fills a beat later
    // reads as a glitch. `_reloadLyric`'s internal push no-ops while
    // `_visible` is still false, so the loaded content lands with the single
    // forced push after the window is up.
    await _reloadLyric(force: true);

    final supported = await _transport.show();

    if (!supported) {
      return false;
    }

    _visible = true;

    _visibleChanges.add(true);

    if (_stateSub == null) {
      _bind();
    }

    _push(force: true);

    _log.info('desktop lyric overlay shown');

    return true;
  }

  /// Hides the overlay, keeping the subscriptions (showing it again is cheap).
  Future<void> hide() async {
    if (_disposed || !_visible) {
      return;
    }

    _visible = false;

    _visibleChanges.add(false);

    unawaited(_transport.setLevels(momentary: -70, shortTerm: -70, active: false));
    await _transport.hide();

    _log.info('desktop lyric overlay hidden');
  }

  /// Shows the overlay when hidden and vice versa.
  Future<bool> toggle() async {
    if (_visible) {
      await hide();

      return false;
    }

    return await show();
  }

  /// Locks/unlocks the overlay.
  ///
  /// A locked overlay is click-through: it cannot be grabbed or clicked, which
  /// is what makes it usable over a full-screen video or game.
  Future<void> setLocked({required bool locked}) async {
    if (_disposed || _locked == locked) {
      return;
    }

    _locked = locked;
    _lockedChanges.add(locked);

    _push(force: true);
  }

  /// Replaces the styling.
  Future<void> setStyle(DesktopLyricStyle style) async {
    if (_disposed) {
      return;
    }

    _style = style;
    _push(force: true);
  }

  /// Replaces which secondary lyric tracks are shown.
  Future<void> setDisplayOptions(LyricDisplayOptions options) async {
    if (_disposed) {
      return;
    }

    _display = options;
    _push(force: true);
  }

  /// Moves/resizes the overlay, when the transport supports it.
  Future<void> setBounds({required double x, required double y, required double width, required double height}) {
    final transport = _transport;

    if (transport is MethodChannelDesktopLyricTransport) {
      return transport.setBounds(x: x, y: y, width: width, height: height);
    }

    return Future<void>.value();
  }

  /// Replaces the displayed lyric (a user-chosen sidecar file, for example).
  Future<void> setDocument(LyricDocument document) async {
    if (_disposed) {
      return;
    }

    _document = document;
    _timeline.setDocument(document);
    _push(force: true);
  }

  /// Releases subscriptions and the transport.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }

    _disposed = true;

    await _stateSub?.cancel();
    _stateSub = null;
    await _lineSub?.cancel();
    _lineSub = null;
    await _actionSub?.cancel();
    _actionSub = null;
    await _loudnessSub?.cancel();
    _loudnessSub = null;

    await _timeline.dispose();
    await _transport.dispose();
    await _visibleChanges.close();
    await _lockedChanges.close();
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  void _bind() {
    _stateSub = player.stateStream.listen(_onPlayerState);
    _lineSub = _timeline.changes.listen((_) => _push());
    _actionSub = _transport.actions.listen(_onAction);
    _loudnessSub = player.loudnessStream.listen(_onLoudness);
  }

  /// Forwards one loudness reading to the overlay's level bars. The
  /// adapter already throttles to a meter's pace, so this passes through.
  void _onLoudness(AudioLoudness levels) {
    if (_disposed) {
      return;
    }

    unawaited(
      _transport
          .setLevels(
            momentary: levels.momentary,
            shortTerm: levels.shortTerm,
            active: _visible && _playing,
          )
          .catchError((Object error) {
            MediaCoreLog.log(LogLevel.debug, LogCategory.audio, 'desktop lyric push failed', error: error);
          }),
    );
  }

  void _onPlayerState(AudioPlaybackState state) {
    if (_disposed) {
      return;
    }

    if (state.lyricOffset != _appliedOffset) {
      _appliedOffset = state.lyricOffset;
      _document = _document.withOffset(_appliedOffset);
      _timeline.setDocument(_document);
    }

    _timeline.update(state.position);

    // A play/pause flip changes the meter's active flag; the bars freeze
    // rather than keep dancing over a paused song.
    if (state.playing != _playing) {
      _playing = state.playing;
      if (!_playing) {
        unawaited(
          _transport
              .setLevels(momentary: -70, shortTerm: -70, active: false)
              .catchError((Object error) {
                MediaCoreLog.log(LogLevel.debug, LogCategory.audio, 'desktop lyric push failed', error: error);
              }),
        );
      }
    }

    // A host-supplied lyric (关联歌词) changes the words without changing the
    // track; the revision is what says so.
    final revisionChanged = state.lyricRevision != _appliedLyricRevision;

    if (revisionChanged) {
      _appliedLyricRevision = state.lyricRevision;
    }

    // A track change reloads the lyric; the position tick itself is already
    // handled above.
    if (state.track != _lyricTrack) {
      _lyricTrack = state.track;
      unawaited(_reloadLyric());
    } else if (revisionChanged) {
      unawaited(_reloadLyric(force: true));
    }

    _push();
  }

  Future<void> _reloadLyric({bool force = false}) async {
    // Captured so a slow load for a track the viewer already left cannot
    // overwrite the newer track's lyric with the previous song's words.
    final track = _lyricTrack;

    try {
      final document = await player.loadCurrentLyric(force: force);

      if (_disposed || !identical(track, _lyricTrack)) {
        return;
      }

      _document = document;
      _appliedOffset = player.lyricOffset;
      _timeline.setDocument(document);
      _push(force: true);
    } on Object catch (error) {
      // A lyric that cannot be loaded leaves the overlay showing its
      // placeholder; the music keeps playing.
      _log.warning('desktop lyric load failed', error: error);
    }
  }

  void _onAction(DesktopLyricAction action) {
    switch (action) {
      case DesktopLyricAction.previous:
        unawaited(_runAction(player.previous()));
      case DesktopLyricAction.toggle:
        unawaited(_runAction(player.toggle()));
      case DesktopLyricAction.next:
        unawaited(_runAction(player.next()));
      case DesktopLyricAction.close:
        unawaited(_runAction(hide()));
      case DesktopLyricAction.lock:
        unawaited(_runAction(setLocked(locked: true)));
      case DesktopLyricAction.unlock:
        unawaited(_runAction(setLocked(locked: false)));
      // Everything below comes from the overlay's context menu and concerns
      // host-owned settings; forward verbatim.
      case DesktopLyricAction.fontSmaller:
      case DesktopLyricAction.fontLarger:
      case DesktopLyricAction.bubbleOff:
      case DesktopLyricAction.bubbleSkinSpace:
      case DesktopLyricAction.bubbleSkinOcean:
      case DesktopLyricAction.bubbleSkinSnow:
      case DesktopLyricAction.bubbleSkinRomance:
      case DesktopLyricAction.bubbleSkinForest:
      case DesktopLyricAction.seekLyricBack:
      case DesktopLyricAction.seekLyricForward:
      case DesktopLyricAction.resetLyricOffset:
      case DesktopLyricAction.toggleTranslation:
      case DesktopLyricAction.toggleRomanization:
      case DesktopLyricAction.toggleTraditional:
      case DesktopLyricAction.toggleSingleLine:
      case DesktopLyricAction.openSettings:
        final handler = onHostAction;

        if (handler != null) {
          unawaited(_runAction(Future<void>.sync(() => handler(action))));
        }
    }
  }

  /// Runs an overlay-triggered transport action, logging (but not rethrowing)
  /// failures — the actions were initiated by the overlay window, so there is
  /// no caller to surface them to.
  Future<void> _runAction(Future<void> action) {
    return action.catchError((Object error) {
      _log.warning('desktop lyric action failed', error: error);
    });
  }

  /// Pushes the current reading to the overlay.
  ///
  /// [force] bypasses the "nothing changed" check — used after a style, lock or
  /// visibility change, where the text may be identical but the window still
  /// needs the update.
  void _push({bool force = false}) {
    if (_disposed || !_visible) {
      return;
    }

    final reading = _timeline.current;
    final line = reading.line;
    final next = _document.lineAfter(reading.index);
    final progress = reading.lineProgress;
    final playing = player.state.playing;

    // Cheap pre-check before any allocation: every path that changes chrome
    // (style, lock, display options, document, visibility) pushes with
    // [force], and a document offset copy shares the same [LyricLine]
    // objects, so line identity plus the frame deltas below cover exactly
    // what `_sameFrame` would compare — without building the state first.
    // A 60 Hz position tick then costs four comparisons instead of a
    // [DesktopLyricState] plus display strings.
    if (!force &&
        _lastPushed != null &&
        identical(line, _pushedLine) &&
        identical(next, _pushedNextLine) &&
        playing == _pushedPlaying &&
        reading.wordIndex == _pushedWordIndex &&
        (progress - _pushedProgress).abs() < 0.02) {
      return;
    }

    final text = line == null ? '' : _displayText(line.text);

    // Word sweep inputs: char spans aligned against the exact displayed text,
    // plus how much of the active word was left when this state was built —
    // the window advances the sweep on its own clock between pushes, so the
    // 200 ms cadence never freezes it mid-word.
    var wordSpans = const <DesktopLyricWordSpan>[];
    var wordRemainMs = 0;

    if (line != null && line.hasWordTiming) {
      final spans = DesktopLyricWordSpan.spansFor(line.words, text);

      if (spans != null) {
        wordSpans = spans;

        if (reading.wordIndex >= 0 && reading.wordIndex < line.words.length) {
          final word = line.words[reading.wordIndex];
          final Duration wordSpan;

          if (reading.wordIndex + 1 < line.words.length) {
            wordSpan = line.words[reading.wordIndex + 1].start - word.start;
          } else if (word.duration != null) {
            wordSpan = word.duration!;
          } else {
            // The line's own end is the last resort; without one there is no
            // clock to advance on and the sweep jumps with the pushes.
            wordSpan = line.end == null ? Duration.zero : line.end! - word.start;
          }

          final remaining = 1.0 - reading.wordProgress.clamp(0.0, 1.0);
          wordRemainMs = (wordSpan * remaining).inMilliseconds.clamp(0, 1 << 30);
        }
      }
    }

    final state = DesktopLyricState(
      text: text,
      translation: line?.secondaryText(
        showTranslation: _display.showTranslation,
        showRomanization: _display.showRomanization,
        swap: _display.swapTranslationAndRomanization,
      ),
      // Single-line mode hides the upcoming line entirely; the window also
      // shrinks its bounds when it sees the flag.
      nextLine: _display.singleLine ? null : (next == null ? null : _displayText(next.text)),
      progress: progress,
      words: wordSpans,
      wordIndex: reading.wordIndex,
      wordProgress: reading.wordProgress,
      wordRemainMs: wordRemainMs,
      title: player.state.track?.displayName,
      positionMs: player.state.position.inMilliseconds,
      durationMs: player.state.duration.inMilliseconds,
      playing: playing,
      locked: _locked,
      clickThrough: _locked,
      visible: _visible,
      style: _style,
      hasLyrics: !_document.isEmpty,
      showTranslation: _display.showTranslation,
      showRomanization: _display.showRomanization,
      showTraditional: showTraditional,
      singleLine: _display.singleLine,
    );

    _lastPushed = state;
    _pushedLine = line;
    _pushedNextLine = next;
    _pushedProgress = progress;
    _pushedWordIndex = reading.wordIndex;
    _pushedPlaying = playing;

    unawaited(
      _transport.update(state).catchError((Object error) {
        MediaCoreLog.log(LogLevel.debug, LogCategory.audio, 'desktop lyric push failed', error: error);
      }),
    );
  }

  String _displayText(String text) => text.trim().isEmpty ? '♪' : text;
}
