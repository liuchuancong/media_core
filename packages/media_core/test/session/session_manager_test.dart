import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/session/library.dart';
import 'package:media_core/src/models/source/library.dart';
import 'package:media_core/src/session/control/player_session.dart';
import 'package:media_core/src/session/control/session_manager.dart';
import 'package:media_core/src/session/model/session_snapshot.dart';
import 'package:media_core/src/session/model/session_state.dart';

SessionContext _context({String player = 'p1', String session = 's1'}) {
  return SessionContext.of(
    playerId: PlayerId(player),
    sessionId: SessionId(session),
    generationId: GenerationId('g1'),
    sourceId: SourceId('src1'),
    source: PlayerSource.of(id: SourceId('src1'), uri: Uri.parse('https://example.com/live.m3u8')),
  );
}

void main() {
  group('SessionManager registry', () {
    test('create registers and exposes the session', () {
      final manager = SessionManager();
      addTearDown(manager.dispose);

      final created = manager.create(_context());

      expect(manager.length, 1);
      expect(manager.contains(SessionId('s1')), isTrue);
      expect(manager.get(SessionId('s1')), same(created));
      expect(manager.get(SessionId('ghost')), isNull);
    });

    test('an all snapshot is unmodifiable', () {
      final manager = SessionManager();
      addTearDown(manager.dispose);

      manager.create(_context());

      final all = manager.all;

      expect(all, hasLength(1));
      expect(() => all.add(PlayerSession(context: _context())), throwsUnsupportedError);
    });

    test('remove disposes the session and drops it from the registry', () async {
      final manager = SessionManager();
      addTearDown(manager.dispose);

      final session = manager.create(_context());
      final snapshots = <SessionSnapshot>[];
      final subscription = session.snapshots.listen(snapshots.add);
      addTearDown(subscription.cancel);

      await manager.remove(SessionId('s1'));

      expect(manager.contains(SessionId('s1')), isFalse);
      expect(manager.length, 0);
      expect(session.state, const SessionState.disposed()); // removal is a disposal

      await manager.remove(SessionId('s1')); // removing a ghost is fine
    });

    test('removeByPlayer takes every session of that player and only theirs', () async {
      final manager = SessionManager();
      addTearDown(manager.dispose);

      manager
        ..create(_context())
        ..create(_context(session: 's2'))
        ..create(_context(player: 'p2', session: 's3'));

      await manager.removeByPlayer(PlayerId('p1'));

      expect(manager.length, 1);
      expect(manager.contains(SessionId('s3')), isTrue);
      expect(manager.contains(SessionId('s1')), isFalse);
      expect(manager.contains(SessionId('s2')), isFalse);
    });

    test('dispose releases every session and empties the registry, idempotently', () async {
      final manager = SessionManager();
      final first = manager.create(_context());
      final second = manager.create(_context(player: 'p2', session: 's2'));

      await manager.dispose();
      await manager.dispose(); // a second sweep has nothing to release and must not throw

      expect(manager.length, 0);
      expect(first.state, const SessionState.disposed());
      expect(second.state, const SessionState.disposed());
    });
  });
}
