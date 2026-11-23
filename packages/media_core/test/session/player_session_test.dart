import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/session/library.dart';
import 'package:media_core/src/models/source/library.dart';
import 'package:media_core/src/session/control/player_session.dart';
import 'package:media_core/src/session/model/session_snapshot.dart';
import 'package:media_core/src/session/model/session_state.dart';

PlayerSession _session({String id = 's1'}) {
  return PlayerSession(
    context: SessionContext.of(
      playerId: PlayerId('p1'),
      sessionId: SessionId(id),
      generationId: GenerationId('g1'),
      sourceId: SourceId('src1'),
      source: PlayerSource.of(id: SourceId('src1'), uri: Uri.parse('https://example.com/live.m3u8')),
    ),
  );
}

void main() {
  group('PlayerSession lifecycle', () {
    test('a fresh session seeds its snapshot at idle generation zero', () async {
      final session = _session();
      addTearDown(session.dispose);

      expect(session.state, const SessionState.idle());
      expect(session.snapshot.playerId, PlayerId('p1'));
      expect(session.snapshot.sessionId, SessionId('s1'));
      expect(session.snapshot.generationId, session.generation.id);
      expect(session.snapshot.state, const SessionState.idle());
      expect(session.snapshot.position, Duration.zero); // no timeline facts invented

      final snapshots = <SessionSnapshot>[];
      final subscription = session.snapshots.listen(snapshots.add);
      addTearDown(subscription.cancel);
      await Future<void>.delayed(Duration.zero);

      expect(snapshots, hasLength(1)); // the constructor's seed
    });

    test('updateState publishes a new snapshot', () async {
      final session = _session();
      addTearDown(session.dispose);

      final snapshots = <SessionSnapshot>[];
      final subscription = session.snapshots.listen(snapshots.add);
      addTearDown(subscription.cancel);

      session.updateState(const SessionState.playing());
      await Future<void>.delayed(Duration.zero);

      expect(session.state, const SessionState.playing());
      expect(snapshots.last.state, const SessionState.playing());
    });

    test('nextGeneration bumps, publishes and answers the new generation', () async {
      final session = _session();
      addTearDown(session.dispose);

      final snapshots = <SessionSnapshot>[];
      final subscription = session.snapshots.listen(snapshots.add);
      addTearDown(subscription.cancel);

      final generation = session.nextGeneration();
      await Future<void>.delayed(Duration.zero);

      expect(generation.id, session.generation.id);
      expect(session.isCurrentGeneration(generation.id), isTrue);
      expect(snapshots.last.generationId, generation.id);
    });

    test('updateContext swaps the context and republishes', () async {
      final session = _session();
      addTearDown(session.dispose);

      final replacement = SessionContext.of(
        playerId: PlayerId('p2'),
        sessionId: SessionId('s2'),
        generationId: GenerationId('g9'),
        sourceId: SourceId('src9'),
        source: PlayerSource.of(id: SourceId('src9'), uri: Uri.parse('https://example.com/other.m3u8')),
      );

      session.updateContext(replacement);
      await Future<void>.delayed(Duration.zero);

      expect(session.context.playerId, PlayerId('p2'));
      expect(session.snapshot.playerId, PlayerId('p2'));
    });

    test('isCurrentGeneration answers only for the live generation', () {
      final session = _session();
      addTearDown(session.dispose);

      final first = session.generation;
      final second = session.nextGeneration();

      expect(session.isCurrentGeneration(second.id), isTrue);
      expect(session.isCurrentGeneration(first.id), isFalse); // the old tag went stale
    });
  });

  group('PlayerSession timeline facts', () {
    test('updateTimeline accumulates without publishing a snapshot', () async {
      final session = _session();
      addTearDown(session.dispose);

      final snapshots = <SessionSnapshot>[];
      final subscription = session.snapshots.listen(snapshots.add);
      addTearDown(subscription.cancel);

      session.updateTimeline(position: const Duration(seconds: 12), duration: const Duration(minutes: 2));
      await Future<void>.delayed(Duration.zero);

      expect(snapshots, hasLength(1)); // the seed only: timeline facts ride along, they are not lifecycle events
      expect(session.snapshot.position, const Duration(seconds: 12));
      expect(session.snapshot.duration, const Duration(minutes: 2)); // the fresh snapshot reads the live facts
    });

    test('omitted timeline fields keep their previous values', () {
      final session = _session();
      addTearDown(session.dispose);

      session
        ..updateTimeline(position: const Duration(seconds: 1), buffering: true)
        ..updateTimeline(position: const Duration(seconds: 2));

      expect(session.snapshot.position, const Duration(seconds: 2));
      expect(session.snapshot.buffering, isTrue); // untouched by the second update
    });

    test('an error state is reported by the snapshot without double bookkeeping', () {
      final session = _session();
      addTearDown(session.dispose);

      session.updateState(const SessionState.error());

      expect(session.snapshot.hasError, isTrue);
      expect(session.snapshot.state.hasError, isTrue);
      expect(session.errorMessage, isNull); // the message belongs to the controller's error() call
    });
  });

  group('PlayerSession disposal', () {
    test('dispose publishes the disposed snapshot and closes the stream', () async {
      final session = _session();

      await session.dispose();

      expect(session.state, const SessionState.disposed());

      // A late subscriber still gets the final truth, then the door closes.
      await expectLater(session.snapshots, emitsInOrder([isA<SessionSnapshot>(), emitsDone]));
      await expectLater(session.snapshots, emitsInOrder([isA<SessionSnapshot>(), emitsDone])); // replayable
    });

    test('dispose is idempotent instead of throwing into a closed subject', () async {
      final session = _session();

      await session.dispose();
      await session.dispose(); // a second goodbye must not throw

      expect(session.state, const SessionState.disposed());
    });

    test('a disposed session ignores late updates instead of crashing on them', () async {
      final session = _session();
      final generation = session.generation;

      await session.dispose();

      session
        ..updateState(const SessionState.playing()) // a late callback arrives
        ..nextGeneration()
        ..updateContext(
          SessionContext.of(
            playerId: PlayerId('p9'),
            sessionId: SessionId('s9'),
            generationId: GenerationId('g9'),
            sourceId: SourceId('src9'),
            source: PlayerSource.of(id: SourceId('src9'), uri: Uri.parse('https://example.com/x.m3u8')),
          ),
        );

      expect(session.state, const SessionState.disposed()); // nothing was rewritten
      expect(session.generation, generation);
      expect(session.context.playerId, PlayerId('p1'));
    });
  });
}
