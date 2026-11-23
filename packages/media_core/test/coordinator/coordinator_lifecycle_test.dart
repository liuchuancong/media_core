import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/coordinator/lifecycle_coordinator.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/lifecycle/lifecycle_snapshot.dart';
import 'package:media_core/src/lifecycle/player_lifecycle.dart';
import 'package:media_core/src/models/lifecycle/library.dart';

/// A lifecycle that records every operation it was asked to run.
class _RecordingLifecycle implements PlayerLifecycle {
  final calls = <String>[];

  @override
  LifecycleSnapshot get snapshot => LifecycleSnapshot.initial();

  @override
  Stream<LifecycleEvent> get events => const Stream.empty();

  @override
  void create() => calls.add('create');

  @override
  void initialize() => calls.add('initialize');

  @override
  void activate() => calls.add('activate');

  @override
  void pause() => calls.add('pause');

  @override
  void resume() => calls.add('resume');

  @override
  void deactivate() => calls.add('deactivate');

  @override
  void detach() => calls.add('detach');

  @override
  void dispose() => calls.add('dispose');
}

void main() {
  group('LifecycleCoordinator registry', () {
    test('register replaces an existing lifecycle for the same player', () {
      final coordinator = LifecycleCoordinator();
      addTearDown(coordinator.dispose);

      final first = _RecordingLifecycle();
      final second = _RecordingLifecycle();
      final id = PlayerId('p1');

      coordinator
        ..register(playerId: id, lifecycle: first)
        ..register(playerId: id, lifecycle: second);

      expect(coordinator.lifecycleOf(id), same(second));
    });

    test('unregister answers whether something was removed', () {
      final coordinator = LifecycleCoordinator();
      addTearDown(coordinator.dispose);

      final id = PlayerId('p1');
      coordinator.register(playerId: id, lifecycle: _RecordingLifecycle());

      expect(coordinator.unregister(id), isTrue);
      expect(coordinator.unregister(id), isFalse); // nothing left to remove
      expect(coordinator.lifecycleOf(id), isNull);
    });

    test('dispose clears the bindings but leaves the lifecycles alive', () async {
      final coordinator = LifecycleCoordinator();
      final lifecycle = _RecordingLifecycle();
      coordinator.register(playerId: PlayerId('p1'), lifecycle: lifecycle);

      await coordinator.dispose();

      expect(coordinator.lifecycleOf(PlayerId('p1')), isNull);
      expect(lifecycle.calls, isEmpty); // the coordinator does not own what it bound
    });
  });

  group('LifecycleCoordinator dispatch', () {
    test('each event type reaches its own lifecycle operation', () {
      final coordinator = LifecycleCoordinator();
      addTearDown(coordinator.dispose);

      final cases = <(LifecycleEventType, String)>[
        (LifecycleEventType.created, 'create'),
        (LifecycleEventType.initialized, 'initialize'),
        (LifecycleEventType.activated, 'activate'),
        (LifecycleEventType.paused, 'pause'),
        (LifecycleEventType.resumed, 'resume'),
        (LifecycleEventType.inactive, 'deactivate'),
        (LifecycleEventType.detached, 'detach'),
        (LifecycleEventType.disposing, 'dispose'),
      ];

      for (final (type, operation) in cases) {
        final lifecycle = _RecordingLifecycle();
        final id = PlayerId('p1');
        coordinator
          ..register(playerId: id, lifecycle: lifecycle)
          ..dispatch(
            playerId: id,
            event: LifecycleEvent.of(type: type),
          );

        expect(lifecycle.calls, [operation]);
        coordinator.unregister(id);
      }
    });

    test('the disposed confirmation event runs nothing', () {
      final coordinator = LifecycleCoordinator();
      addTearDown(coordinator.dispose);

      final lifecycle = _RecordingLifecycle();
      final id = PlayerId('p1');
      coordinator
        ..register(playerId: id, lifecycle: lifecycle)
        ..dispatch(
          playerId: id,
          event: LifecycleEvent.of(type: LifecycleEventType.disposed),
        );

      expect(lifecycle.calls, isEmpty); // disposing already ran the teardown
    });

    test('a dispatch for an unregistered player is silently dropped', () {
      final coordinator = LifecycleCoordinator();
      addTearDown(coordinator.dispose);

      coordinator.dispatch(
        playerId: PlayerId('ghost'),
        event: LifecycleEvent.of(type: LifecycleEventType.paused),
      );
    });
  });

  group('LifecycleCoordinator operations', () {
    test('the explicit operations mirror the dispatch table', () {
      final coordinator = LifecycleCoordinator();
      addTearDown(coordinator.dispose);

      final lifecycle = _RecordingLifecycle();
      final id = PlayerId('p1');
      coordinator
        ..register(playerId: id, lifecycle: lifecycle)
        ..create(id)
        ..initialize(id)
        ..activate(id)
        ..pause(id)
        ..resume(id)
        ..deactivate(id)
        ..detach(id);

      expect(lifecycle.calls, ['create', 'initialize', 'activate', 'pause', 'resume', 'deactivate', 'detach']);
    });

    test('operations for an unregistered player do nothing', () {
      final coordinator = LifecycleCoordinator();
      addTearDown(coordinator.dispose);

      // No explosion, no state: the binding simply is not there.
      coordinator
        ..create(PlayerId('ghost'))
        ..initialize(PlayerId('ghost'))
        ..activate(PlayerId('ghost'))
        ..pause(PlayerId('ghost'))
        ..resume(PlayerId('ghost'))
        ..deactivate(PlayerId('ghost'))
        ..detach(PlayerId('ghost'));
    });

    test('disposeLifecycle runs the teardown and removes the binding', () {
      final coordinator = LifecycleCoordinator();

      final lifecycle = _RecordingLifecycle();
      final id = PlayerId('p1');
      coordinator
        ..register(playerId: id, lifecycle: lifecycle)
        ..disposeLifecycle(id);

      expect(lifecycle.calls, ['dispose']);
      expect(coordinator.lifecycleOf(id), isNull);

      coordinator.disposeLifecycle(id); // a second pass has nothing to tear down
    });
  });
}
