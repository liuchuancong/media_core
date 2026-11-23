import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/coordinator/page_coordinator.dart';
import 'package:media_core/src/coordinator/player_coordinator.dart';
import 'package:media_core/src/core/model/player_identity.dart';
import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/session/library.dart';
import 'package:media_core/src/models/source/library.dart';
import 'package:media_core/src/session/control/player_session.dart';

PlayerIdentity _identity(String id) {
  return PlayerIdentity(id: PlayerId(id), createdAt: DateTime(2026));
}

PlayerSession _session() {
  return PlayerSession(
    context: SessionContext.of(
      playerId: PlayerId('p1'),
      sessionId: SessionId('s1'),
      generationId: GenerationId('g1'),
      sourceId: SourceId('src1'),
      source: PlayerSource.of(id: SourceId('src1'), uri: Uri.parse('https://example.com/live.m3u8')),
    ),
  );
}

void main() {
  group('PlayerCoordinator', () {
    test('register replaces a player with the same id and counts', () {
      final coordinator = PlayerCoordinator();
      addTearDown(coordinator.dispose);

      coordinator
        ..register(_identity('p1'))
        ..register(_identity('p2'))
        ..register(_identity('p1')); // a re-registration is a replacement

      expect(coordinator.count, 2);
      // Replacing a key keeps its original slot in the map's order.
      expect(coordinator.players.map((player) => player.id), [PlayerId('p1'), PlayerId('p2')]);
    });

    test('get answers the registered identity or nothing', () {
      final coordinator = PlayerCoordinator();
      addTearDown(coordinator.dispose);

      final identity = _identity('p1');
      coordinator.register(identity);

      expect(coordinator.get(PlayerId('p1')), same(identity));
      expect(coordinator.get(PlayerId('ghost')), isNull);
    });

    test('unregister removes the player and its session with it', () {
      final coordinator = PlayerCoordinator();
      addTearDown(coordinator.dispose);

      coordinator
        ..register(_identity('p1'))
        ..attachSession(playerId: PlayerId('p1'), session: _session());

      expect(coordinator.unregister(PlayerId('p1')), isTrue);
      expect(coordinator.unregister(PlayerId('p1')), isFalse);
      expect(coordinator.sessionOf(PlayerId('p1')), isNull); // no orphaned session

      coordinator.unregister(PlayerId('ghost')); // a ghost unregister is fine
    });

    test('sessions attach, read and detach independently of players', () {
      final coordinator = PlayerCoordinator();
      addTearDown(coordinator.dispose);

      final session = _session();
      coordinator.attachSession(playerId: PlayerId('p1'), session: session);

      expect(coordinator.sessionOf(PlayerId('p1')), same(session));

      expect(coordinator.detachSession(PlayerId('p1')), same(session));
      expect(coordinator.detachSession(PlayerId('p1')), isNull); // nothing left to detach
    });

    test('clear empties both books', () {
      final coordinator = PlayerCoordinator();
      addTearDown(coordinator.dispose);

      coordinator
        ..register(_identity('p1'))
        ..attachSession(playerId: PlayerId('p1'), session: _session())
        ..clear();

      expect(coordinator.count, 0);
      expect(coordinator.players, isEmpty);
      expect(coordinator.sessionOf(PlayerId('p1')), isNull);
    });
  });

  group('PageCoordinator', () {
    test('a page holds its players until each detaches', () {
      final coordinator = PageCoordinator();
      addTearDown(coordinator.dispose);

      coordinator
        ..attachPlayer(pageId: 'feed', playerId: PlayerId('p1'))
        ..attachPlayer(pageId: 'feed', playerId: PlayerId('p2'))
        ..attachPlayer(pageId: 'detail', playerId: PlayerId('p1')); // a player on two pages

      expect(coordinator.playersOf('feed'), [PlayerId('p1'), PlayerId('p2')]);

      expect(coordinator.detachPlayer(pageId: 'feed', playerId: PlayerId('p1')), isTrue);
      expect(coordinator.playersOf('feed'), [PlayerId('p2')]);

      expect(coordinator.detachPlayer(pageId: 'feed', playerId: PlayerId('p1')), isFalse); // already gone
      expect(coordinator.detachPlayer(pageId: 'ghost', playerId: PlayerId('p1')), isFalse); // no such page
    });

    test('an emptied page loses its player book but keeps its identity', () {
      final coordinator = PageCoordinator();
      addTearDown(coordinator.dispose);

      coordinator
        ..attachPlayer(pageId: 'feed', playerId: PlayerId('p1'))
        ..detachPlayer(pageId: 'feed', playerId: PlayerId('p1'));

      expect(coordinator.playersOf('feed'), isEmpty);

      coordinator.attachPlayer(pageId: 'feed', playerId: PlayerId('p2')); // the page still works

      expect(coordinator.playersOf('feed'), [PlayerId('p2')]);
    });

    test('page activation is its own book', () {
      final coordinator = PageCoordinator();
      addTearDown(coordinator.dispose);

      expect(coordinator.isActive('feed'), isFalse);

      coordinator.activate('feed');
      expect(coordinator.isActive('feed'), isTrue);

      coordinator.deactivate('feed');
      expect(coordinator.isActive('feed'), isFalse);

      coordinator.deactivate('feed'); // deactivating twice is harmless
    });

    test('removePage clears both books at once', () {
      final coordinator = PageCoordinator();
      addTearDown(coordinator.dispose);

      coordinator
        ..attachPlayer(pageId: 'feed', playerId: PlayerId('p1'))
        ..activate('feed')
        ..removePage('feed');

      expect(coordinator.playersOf('feed'), isEmpty);
      expect(coordinator.isActive('feed'), isFalse);
    });

    test('playersOf answers an unmodifiable copy, empty for strangers', () {
      final coordinator = PageCoordinator();
      addTearDown(coordinator.dispose);

      expect(coordinator.playersOf('ghost'), isEmpty);

      coordinator.attachPlayer(pageId: 'feed', playerId: PlayerId('p1'));

      final players = coordinator.playersOf('feed');
      expect(() => players.add(PlayerId('x')), throwsUnsupportedError);
    });
  });
}
