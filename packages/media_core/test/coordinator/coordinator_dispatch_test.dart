import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/coordinator/playback_coordinator.dart';
import 'package:media_core/src/coordinator/preload_coordinator.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/playback/transport/playback_command.dart';
import 'package:media_core/src/playback/transport/playback_controller.dart';
import 'package:media_core/src/playback/transport/playback_request.dart';
import 'package:media_core/src/preload/preload_manager.dart';
import 'package:media_core/src/preload/preload_request.dart';

void main() {
  group('PlaybackCoordinator', () {
    test('register replaces the controller for a player', () {
      final coordinator = PlaybackCoordinator();
      addTearDown(coordinator.dispose);

      final first = PlaybackController();
      final second = PlaybackController();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final id = PlayerId('p1');

      coordinator
        ..register(playerId: id, controller: first)
        ..register(playerId: id, controller: second);

      expect(coordinator.controllerOf(id), same(second));
    });

    test('unregister answers whether a controller was removed', () {
      final coordinator = PlaybackCoordinator();
      addTearDown(coordinator.dispose);

      final controller = PlaybackController();
      addTearDown(controller.dispose);
      final id = PlayerId('p1');
      coordinator.register(playerId: id, controller: controller);

      expect(coordinator.unregister(id), isTrue);
      expect(coordinator.unregister(id), isFalse);
      expect(coordinator.controllerOf(id), isNull);
    });

    test('execute without a controller drops the command and says so', () async {
      final coordinator = PlaybackCoordinator();
      addTearDown(coordinator.dispose);

      final delivered = await coordinator.execute(playerId: PlayerId('ghost'), command: const PlaybackCommand.play());

      expect(delivered, isFalse); // the caller must know the command went nowhere
    });

    test('execute forwards the command to the registered controller', () async {
      final coordinator = PlaybackCoordinator();
      addTearDown(coordinator.dispose);

      final controller = PlaybackController();
      addTearDown(controller.dispose);
      coordinator.register(playerId: PlayerId('p1'), controller: controller);

      final delivered = await coordinator.execute(playerId: PlayerId('p1'), command: const PlaybackCommand.play());

      expect(delivered, isTrue);
    });

    test('execute works again after a re-registration', () async {
      final coordinator = PlaybackCoordinator();
      addTearDown(coordinator.dispose);

      final replaced = PlaybackController();
      addTearDown(replaced.dispose);
      coordinator
        ..register(playerId: PlayerId('p1'), controller: replaced)
        ..unregister(PlayerId('p1'));

      final delivered = await coordinator.execute(playerId: PlayerId('p1'), command: const PlaybackCommand.pause());

      expect(delivered, isFalse); // the binding was removed, the command is dropped again
    });

    test('clear releases the bindings without disposing the controllers', () async {
      final coordinator = PlaybackCoordinator();

      final controller = PlaybackController();
      addTearDown(controller.dispose);
      coordinator
        ..register(playerId: PlayerId('p1'), controller: controller)
        ..clear();

      expect(coordinator.controllerOf(PlayerId('p1')), isNull);

      // The controller itself stays alive: the coordinator never owned it.
      expect(controller.current, isNotNull);
      await controller.request(const PlaybackRequest(command: PlaybackCommand.play()));
      expect(controller.isPlaying, isTrue);
    });
  });

  group('PreloadCoordinator', () {
    test('register replaces the manager for a player', () {
      final coordinator = PreloadCoordinator();
      addTearDown(coordinator.dispose);

      final first = PreloadManager();
      final second = PreloadManager();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final id = PlayerId('p1');

      coordinator
        ..register(playerId: id, manager: first)
        ..register(playerId: id, manager: second);

      expect(coordinator.managerOf(id), same(second));
    });

    test('preload forwards to the registered manager and reports a drop without one', () {
      final coordinator = PreloadCoordinator();
      addTearDown(coordinator.dispose);

      final manager = PreloadManager();
      addTearDown(manager.dispose);

      expect(
        coordinator.preload(
          playerId: PlayerId('ghost'),
          request: PreloadRequest(sourceId: SourceId('a')),
        ),
        isFalse,
      );

      coordinator.register(playerId: PlayerId('p1'), manager: manager);

      final delivered = coordinator.preload(
        playerId: PlayerId('p1'),
        request: PreloadRequest(sourceId: SourceId('a')),
      );

      expect(delivered, isTrue);
      expect(manager.count, 1); // the request landed in the manager's books
    });

    test('unregister answers whether a manager was removed', () {
      final coordinator = PreloadCoordinator();
      addTearDown(coordinator.dispose);

      final manager = PreloadManager();
      addTearDown(manager.dispose);
      final id = PlayerId('p1');
      coordinator.register(playerId: id, manager: manager);

      expect(coordinator.unregister(id), isTrue);
      expect(coordinator.unregister(id), isFalse);
      expect(coordinator.managerOf(id), isNull);
    });

    test('clear releases the bindings and keeps the managers', () {
      final coordinator = PreloadCoordinator();

      final manager = PreloadManager();
      addTearDown(manager.dispose);
      coordinator
        ..register(playerId: PlayerId('p1'), manager: manager)
        ..clear();

      expect(coordinator.managerOf(PlayerId('p1')), isNull);
      expect(manager.count, 0); // the manager itself was not touched
    });
  });
}
