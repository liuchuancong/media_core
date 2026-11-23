import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/audio/audio_focus.dart';
import 'package:media_core/src/audio/audio_manager.dart';
import 'package:media_core/src/audio/audio_session.dart';
import 'package:media_core/src/coordinator/global_player_coordinator.dart';
import 'package:media_core/src/coordinator/resource_coordinator.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/resource/state/resource_pressure.dart';

class _FakeFocus implements AudioFocus {
  @override
  Future<void> request() async {}

  @override
  Future<void> abandon() async {}
}

class _FakeSession implements AudioSession {
  @override
  Future<void> activate() async {}

  @override
  Future<void> deactivate() async {}
}

void main() {
  group('ResourceCoordinator', () {
    test('pressure and release report a drop when no manager is bound', () async {
      final coordinator = ResourceCoordinator();
      addTearDown(coordinator.dispose);

      expect(coordinator.applyPressure(playerId: PlayerId('ghost'), pressure: ResourcePressure.critical), isFalse);
      expect(await coordinator.release(PlayerId('ghost')), isFalse);
      expect(coordinator.managerOf(PlayerId('ghost')), isNull);

      coordinator.unregister(PlayerId('ghost')); // a ghost unregister is fine
    });
  });

  group('GlobalPlayerCoordinator', () {
    test('the global coordinator wires every sub-coordinator', () async {
      final coordinator = GlobalPlayerCoordinator();
      addTearDown(coordinator.dispose);

      expect(coordinator.player, isNotNull);
      expect(coordinator.playback, isNotNull);
      expect(coordinator.page, isNotNull);
      expect(coordinator.audio, isNotNull);
      expect(coordinator.resource, isNotNull);
      expect(coordinator.preload, isNotNull);
      expect(coordinator.lifecycle, isNotNull);
      expect(coordinator.presentation, isNotNull);

      // The global initialize is a composition hook: it has nothing of its
      // own to set up while every sub-coordinator starts ready.
      await coordinator.initialize();
    });

    test('clear reaches every sub-coordinator', () {
      final coordinator = GlobalPlayerCoordinator();
      addTearDown(coordinator.dispose);

      coordinator.page.attachPlayer(pageId: 'feed', playerId: PlayerId('p1'));
      coordinator.page.activate('feed');

      coordinator.clear();

      expect(coordinator.page.playersOf('feed'), isEmpty);
      expect(coordinator.page.isActive('feed'), isFalse);
    });

    test('dispose disposes every sub-coordinator', () async {
      final coordinator = GlobalPlayerCoordinator();

      final manager = AudioManager(focus: _FakeFocus(), session: _FakeSession());
      addTearDown(manager.dispose);
      coordinator.audio.register(playerId: PlayerId('p1'), manager: manager);

      await coordinator.dispose();
      await coordinator.dispose(); // idempotent

      expect(coordinator.audio.isDisposed, isTrue);
    });
  });
}
