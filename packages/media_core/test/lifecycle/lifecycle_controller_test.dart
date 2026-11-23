import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/lifecycle/library.dart';
import 'package:media_core/src/models/lifecycle/library.dart';

/// An observer that records every event it is handed.
class _RecordingObserver implements LifecycleObserver {
  final events = <LifecycleEventType>[];

  @override
  void onLifecycleEvent(LifecycleEvent event) {
    events.add(event.type);
  }
}

/// An observer that throws on the first event it sees.
class _ExplodingObserver implements LifecycleObserver {
  @override
  void onLifecycleEvent(LifecycleEvent event) {
    throw StateError('observer refuses');
  }
}

void main() {
  group('LifecycleController transitions', () {
    test('a fresh controller sits in the not-yet-created phase', () {
      final controller = LifecycleController();

      expect(controller.snapshot.state.created, isFalse);
      expect(controller.snapshot.state.initialized, isFalse);
      expect(controller.snapshot.updatedAt, isNull); // nothing recorded yet
    });

    test('the happy walk records every phase with a fresh stamp', () {
      final controller = LifecycleController();
      addTearDown(controller.dispose);

      final moments = [DateTime(2026), DateTime(2026, 2), DateTime(2026, 3), DateTime(2026, 4)];
      var clockIndex = 0;

      void step(void Function() transition) {
        withClock(Clock(() => moments[clockIndex.clamp(0, moments.length - 1)]), () {
          transition();
        });
        clockIndex++;
      }

      step(controller.create);
      step(controller.initialize);
      step(controller.activate);

      final snapshot = controller.snapshot;

      expect(snapshot.state.created, isTrue);
      expect(snapshot.state.initialized, isTrue);
      expect(snapshot.state.active, isTrue);
      expect(snapshot.updatedAt, moments[2]);
    });

    test('pause keeps the player active — the contract its docs promise', () {
      final controller = LifecycleController();
      addTearDown(controller.dispose);

      controller
        ..create()
        ..activate()
        ..pause();

      final state = controller.snapshot.state;

      expect(state.paused, isTrue);
      // The interface doc, the flag doc and the event enum all read "a pause
      // that keeps the player active" — the old implementation cleared the
      // flag and collapsed paused into the released-from-surface shape.
      expect(state.active, isTrue);
      expect(state.inactive, isFalse);
    });

    test('resume clears the pause and stays on the surface', () {
      final controller = LifecycleController();
      addTearDown(controller.dispose);

      controller
        ..create()
        ..activate()
        ..pause()
        ..resume();

      final state = controller.snapshot.state;

      expect(state.paused, isFalse);
      expect(state.active, isTrue);
    });

    test('deactivate releases the surface flags', () {
      final controller = LifecycleController();
      addTearDown(controller.dispose);

      controller
        ..create()
        ..activate()
        ..deactivate();

      final state = controller.snapshot.state;

      expect(state.inactive, isTrue);
      expect(state.active, isFalse);
      expect(state.paused, isFalse);
    });

    test('detach records the detached flag', () {
      final controller = LifecycleController();
      addTearDown(controller.dispose);

      controller
        ..create()
        ..detach();

      expect(controller.snapshot.state.detached, isTrue);
    });

    test('dispose walks disposing then disposed and closes the books', () async {
      final controller = LifecycleController();

      final events = <LifecycleEventType>[];
      final subscription = controller.events.listen((event) => events.add(event.type));
      final snapshots = <LifecycleSnapshot>[];
      final snapshotSubscription = controller.snapshots.listen(snapshots.add);

      controller.create();
      await Future<void>.delayed(Duration.zero);

      controller.dispose();

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      await snapshotSubscription.cancel();

      expect(events, [LifecycleEventType.created, LifecycleEventType.disposing, LifecycleEventType.disposed]);
      expect(snapshots.last.state.disposed, isTrue);
      expect(controller.snapshot.isDisposed, isTrue);
    });

    test('a disposed controller refuses to be revived', () async {
      final controller = LifecycleController()
        ..create()
        ..dispose();

      final frozen = controller.snapshot.state;

      controller.create(); // no throw, no revival

      await Future<void>.delayed(Duration.zero);

      expect(controller.snapshot.state.disposed, isTrue);
      // History flags survive disposal (created stays), so the refusal is
      // proven by the state being frozen, not by a flag reset.
      expect(controller.snapshot.state, frozen);
    });

    test('dispose is idempotent', () {
      final controller = LifecycleController()
        ..dispose()
        ..dispose(); // second time: silence, not a throw

      expect(controller.snapshot.isDisposed, isTrue);
    });
  });

  group('LifecycleController streams', () {
    test('events replay nothing; snapshots replay the latest', () async {
      final controller = LifecycleController();
      addTearDown(controller.dispose);

      controller.create();

      await Future<void>.delayed(Duration.zero);

      final eventsSeen = <LifecycleEventType>[];
      final eventsSubscription = controller.events.listen((event) => eventsSeen.add(event.type));

      final snapshotsSeen = <LifecycleSnapshot>[];
      final snapshotsSubscription = controller.snapshots.listen(snapshotsSeen.add);

      await Future<void>.delayed(Duration.zero);
      await eventsSubscription.cancel();
      await snapshotsSubscription.cancel();

      expect(eventsSeen, isEmpty); // PublishSubject: no history for latecomers
      expect(snapshotsSeen, hasLength(1)); // BehaviorSubject: the latest value
      expect(snapshotsSeen.single.state.created, isTrue);
    });

    test('snapshot getter answers the latest without subscribing', () {
      final controller = LifecycleController();
      addTearDown(controller.dispose);

      controller.activate();

      expect(controller.snapshot.state.active, isTrue);
    });

    test('a closed snapshot stream hands latecomers the last value then done', () async {
      final controller = LifecycleController()
        ..create()
        ..dispose();

      await expectLater(controller.snapshots, emitsInOrder([isA<LifecycleSnapshot>(), emitsDone]));
    });
  });

  group('LifecycleController observers', () {
    test('observers receive every transition until removed', () {
      final controller = LifecycleController();
      addTearDown(controller.dispose);

      final observer = _RecordingObserver();
      controller
        ..addObserver(observer)
        ..create()
        ..initialize();

      expect(observer.events, [LifecycleEventType.created, LifecycleEventType.initialized]);

      controller
        ..removeObserver(observer)
        ..activate();

      expect(observer.events, hasLength(2)); // the activation never reached it
    });

    test('removing an unknown observer is a quiet no-op', () {
      final controller = LifecycleController();
      addTearDown(controller.dispose);

      controller
        ..removeObserver(_RecordingObserver()) // never added
        ..create();

      expect(controller.snapshot.state.created, isTrue);
    });

    test('a disposed controller drops its observers', () {
      final controller = LifecycleController();
      final observer = _RecordingObserver();
      controller
        ..addObserver(observer)
        ..dispose()
        ..create(); // refused by the disposed guard anyway

      // The observer rides along to the closing disposing/disposed pair —
      // the roster is cleared after the final two transitions — and the
      // refused late create never reaches it.
      expect(observer.events, [LifecycleEventType.disposing, LifecycleEventType.disposed]);
    });

    test('an exploding observer aborts the remaining observers — pinned as-is', () {
      // No contract promises observer isolation: the state is already
      // recorded when the observer loop runs, and the throw surfaces to the
      // caller of the transition. This test pins that honest shape.
      final controller = LifecycleController();
      addTearDown(controller.dispose);

      final exploding = _ExplodingObserver();
      final survivor = _RecordingObserver();
      controller
        ..addObserver(exploding)
        ..addObserver(survivor);

      expect(controller.create, throwsStateError);

      // The transition itself already landed before observers ran.
      expect(controller.snapshot.state.created, isTrue);
      expect(survivor.events, isEmpty); // the explosion cut the walk short

      controller.removeObserver(exploding); // the teardown dispose must not explode again
    });
  });
}
