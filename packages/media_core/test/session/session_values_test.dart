import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/session/control/session_lifecycle.dart';
import 'package:media_core/src/session/model/session_snapshot.dart';
import 'package:media_core/src/session/model/session_state.dart';

void main() {
  group('SessionState', () {
    test('each status carries its own lifecycle truth', () {
      expect(const SessionState.idle().active, isFalse); // nothing attached yet
      expect(const SessionState.opening().active, isTrue);
      expect(const SessionState.playing().active, isTrue);
      expect(const SessionState.disposed().active, isFalse);

      expect(const SessionState.playing().playable, isTrue);
      expect(const SessionState.ready().playable, isTrue);
      expect(const SessionState.opening().playable, isFalse); // no source to command yet
      expect(const SessionState.stopped().playable, isFalse);

      expect(const SessionState.stopped().finished, isTrue);
      expect(const SessionState.completed().finished, isTrue);
      expect(const SessionState.disposed().finished, isTrue);
      expect(const SessionState.playing().finished, isFalse);
      expect(const SessionState.error().finished, isFalse); // a failure is recoverable, not final

      expect(const SessionState.opening().loading, isTrue);
      expect(const SessionState.buffering().loading, isTrue);
      expect(const SessionState.playing().loading, isFalse);

      expect(const SessionState.error().hasError, isTrue);
      expect(const SessionState.playing().hasError, isFalse);
    });

    test('states of the same status compare equal and copy', () {
      expect(const SessionState.playing(), const SessionState.playing());
      expect(const SessionState.playing() == const SessionState.paused(), isFalse);
      expect(const SessionState.playing().copyWith(SessionStatus.paused), const SessionState.paused());
      expect('${const SessionState.playing()}', 'SessionState(SessionStatus.playing)');
    });
  });

  group('SessionLifecycle', () {
    test('created means not released, even before attachment', () {
      expect(const SessionLifecycle.created().created, isTrue);
      expect(const SessionLifecycle.attached().created, isTrue);
      expect(const SessionLifecycle.released().created, isFalse);
      expect(const SessionLifecycle.released().disposed, isTrue);
    });

    test('attached reads true for the attached and running phases', () {
      expect(const SessionLifecycle.attached().attached, isTrue);
      expect(const SessionLifecycle.active().attached, isTrue); // running implies still attached
      expect(const SessionLifecycle.active().active, isTrue);
      expect(const SessionLifecycle.attached().active, isFalse);
      expect(const SessionLifecycle.stopping().attached, isFalse);
    });

    test('transition swaps the phase without inventing facts', () {
      final next = const SessionLifecycle.created().transition(SessionLifecyclePhase.opening);

      expect(next.phase, SessionLifecyclePhase.opening);
      expect(next, const SessionLifecycle.opening());
      expect('${const SessionLifecycle.created()}', 'SessionLifecycle(SessionLifecyclePhase.created)');
    });

    test('each named constructor lands on its own phase', () {
      expect(const SessionLifecycle.opening().phase, SessionLifecyclePhase.opening);
      expect(const SessionLifecycle.active().phase, SessionLifecyclePhase.active);
      expect(const SessionLifecycle.stopping().phase, SessionLifecyclePhase.stopping);
      expect(const SessionLifecycle.released().phase, SessionLifecyclePhase.released);
    });
  });

  group('SessionSnapshot', () {
    final stamp = DateTime.utc(2026, 5);

    SessionSnapshot snapshot({SessionState? state, bool hasError = false, String? errorMessage}) {
      return SessionSnapshot(
        playerId: PlayerId('p1'),
        sessionId: SessionId('s1'),
        generationId: GenerationId('g1'),
        timestamp: stamp,
        state: state ?? const SessionState.idle(),
        hasError: hasError,
        errorMessage: errorMessage,
      );
    }

    test('defaults carry an idle, fresh, unbuffered session', () {
      final snap = snapshot();

      expect(snap.state, const SessionState.idle());
      expect(snap.position, Duration.zero);
      expect(snap.duration, isNull);
      expect(snap.buffering, isFalse);
      expect(snap.hasError, isFalse);
      expect(snap.errorMessage, isNull);
      expect(snap.sourceId, isNull);
    });

    test('snapshots with the same facts compare equal', () {
      expect(snapshot(), snapshot());
      expect(snapshot(state: const SessionState.playing()) == snapshot(), isFalse);
    });

    test('copyWith replaces only what it is given', () {
      final snap = snapshot().copyWith(position: const Duration(seconds: 5), buffering: true);

      expect(snap.position, const Duration(seconds: 5));
      expect(snap.buffering, isTrue);
      expect(snap.state, const SessionState.idle());
      expect(snap.playerId, PlayerId('p1'));
    });

    test('toMap flattens identities, durations and the state', () {
      final snap = snapshot(
        state: const SessionState.playing(),
      ).copyWith(position: const Duration(seconds: 3), duration: const Duration(minutes: 1));

      final map = snap.toMap();

      expect(map['playerId'], 'p1');
      expect(map['sessionId'], 's1');
      expect(map['generationId'], 'g1');
      expect(map['sourceId'], isNull);
      expect(map['positionMs'], 3000);
      expect(map['durationMs'], 60000);
      expect(map['buffering'], isFalse);
      expect(map['hasError'], isFalse);
      expect(map['errorMessage'], isNull);
      expect(map['state'], contains('SessionStatus.playing'));
      expect(map['timestamp'], stamp.toIso8601String());
    });

    test('an errored snapshot says so in its map', () {
      final map = snapshot(state: const SessionState.error(), hasError: true, errorMessage: 'boom').toMap();

      expect(map['hasError'], isTrue);
      expect(map['errorMessage'], 'boom');
    });
  });
}
