import 'dart:async';

import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/models/session/library.dart';
import 'package:media_core/src/session/control/player_session.dart';
import 'package:media_core/src/session/model/session_state.dart';

/// Controls a player session lifecycle.
///
/// [SessionController] coordinates operations on a
/// [PlayerSession].
///
/// Responsibilities:
///
/// - session state transitions
/// - generation management
/// - lifecycle operations
///
/// It does not:
///
/// - create player instances
/// - access media backend directly
///
/// Those belong to:
///
/// - Factory
/// - Adapter
final class SessionController {
  /// Creates a session controller.
  SessionController(this.session);

  /// Managed session.
  final PlayerSession session;

  /// The status the session had when buffering began.
  ///
  /// Engines keep buffering while paused, so ending a buffering stretch by
  /// restoring `playing` unconditionally would overwrite a viewer's pause -
  /// and recovery, which derives `wasPlaying` from this state, would resume
  /// a stream the viewer deliberately paused.
  SessionStatus? _statusBeforeBuffering;

  /// Current session state.
  SessionState get state {
    return session.state;
  }

  /// Current generation.
  SessionGeneration get generation {
    return session.generation;
  }

  /// Opens session.
  ///
  /// This only updates session lifecycle.
  /// Actual media opening belongs to adapter.
  Future<void> open() async {
    clearError();
    session.updateState(const SessionState.opening());

    await Future<void>.delayed(Duration.zero);

    session.updateState(const SessionState.ready());
  }

  /// Starts playback state.
  ///
  /// A session that is `stopped`, `completed` or `error` can be played again:
  /// those statuses describe what happened to the previous run, and the caller
  /// resuming playback is exactly the event that supersedes them. Refusing here
  /// silently left the session reporting `stopped`/`error` while the adapter
  /// was playing - the handle, the session and the engine disagreeing about one
  /// player.
  Future<void> play() async {
    if (!_canTransitionToPlayback) {
      return;
    }

    session.updateState(const SessionState.playing());
  }

  /// Pauses playback state.
  ///
  /// Only a session that can actually play may pause. The `active` guard this
  /// used before also let `stopped`/`completed`/`error` sessions turn into
  /// `paused` - a terminal status quietly rewritten into an active one, and a
  /// recorded error erased by a stray pause.
  Future<void> pause() async {
    if (!session.state.playable) {
      return;
    }

    session.updateState(const SessionState.paused());
  }

  /// Whether a play command may move the session into `playing`.
  ///
  /// `idle`/`opening` mean "no source yet" (the adapter has nothing to play),
  /// `disposed` means the session is gone; everything else may play.
  bool get _canTransitionToPlayback {
    switch (session.state.status) {
      case SessionStatus.idle:
      case SessionStatus.opening:
      case SessionStatus.disposed:
        return false;

      case SessionStatus.ready:
      case SessionStatus.playing:
      case SessionStatus.paused:
      case SessionStatus.buffering:
      case SessionStatus.stopped:
      case SessionStatus.completed:
      case SessionStatus.error:
        return true;
    }
  }

  /// Stops session.
  ///
  /// A disposed session stays disposed: `stop` answers a viewer's intent, and
  /// a released lifecycle cannot be brought back to answer it.
  Future<void> stop() async {
    if (session.state.status == SessionStatus.disposed) {
      return;
    }

    session.updateState(const SessionState.stopped());
  }

  /// Marks session as buffering.
  ///
  /// Only a playable session enters the condition - a `stopped`/`completed`
  /// session reporting "buffering" is a lie about a stream that is not even
  /// running, and an `opening` session would have its lifecycle stolen.
  ///
  /// [buffering] false ends the condition and restores the status the session
  /// was in before it - it must not *enter* buffering, which is what happened
  /// when the ended event was forwarded blindly: the session then sat in
  /// `buffering` (with `loading == true`) after the stream had recovered.
  void setBuffering({required bool buffering}) {
    if (buffering) {
      if (session.state.playable) {
        if (session.state.status != SessionStatus.buffering) {
          _statusBeforeBuffering = session.state.status;
        }
        session.updateState(const SessionState.buffering());
      }

      return;
    }

    if (session.state.status != SessionStatus.buffering) {
      return;
    }

    final restored = _statusBeforeBuffering;
    _statusBeforeBuffering = null;

    // The saved status is what comes back - collapsing everything to
    // "paused or playing" turned a buffering stretch on a `ready` session
    // into an unprompted start of playback.
    session.updateState(SessionState(restored ?? SessionStatus.playing));
  }

  /// Marks session as completed.
  void complete() {
    session.updateState(const SessionState.completed());
  }

  /// Reports session error.
  void error(String message) {
    session
      ..errorMessage = message
      ..updateState(const SessionState.error());
  }

  /// Clears the recorded error.
  ///
  /// Called when a new source opens: the previous failure belongs to the
  /// previous source, and keeping it would label a healthy session as failed.
  void clearError() {
    session.errorMessage = null;
  }

  /// Records the playback facts the session reports in its snapshots.
  void updateTimeline({Duration? position, Duration? duration, bool? buffering}) {
    session.updateTimeline(position: position, duration: duration, buffering: buffering);
  }

  /// Creates a new playback generation.
  GenerationId recreateGeneration() {
    return session.nextGeneration().id;
  }

  /// Checks generation validity.
  bool isCurrentGeneration(GenerationId id) {
    return session.isCurrentGeneration(id);
  }

  /// Releases session.
  Future<void> dispose() async {
    await session.dispose();
  }
}
