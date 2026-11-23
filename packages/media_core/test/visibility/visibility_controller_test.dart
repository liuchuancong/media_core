import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/models/visibility/library.dart';
import 'package:media_core/src/visibility/visibility_controller.dart';
import 'package:media_core/src/visibility/visibility_observer.dart';

/// A clock the test advances by hand, so durations are exact.
class _TickingClock extends Clock {
  DateTime _now = DateTime(2026);

  void advance(Duration delta) => _now = _now.add(delta);

  @override
  DateTime now() => _now;
}

void main() {
  group('VisibilityController updates', () {
    test('publish once per actual change, not once per call', () async {
      final controller = VisibilityController();
      final changes = <VisibilitySnapshot>[];
      final events = <VisibilityEventType>[];
      final subscription = controller.snapshots.listen(changes.add); // the seed lands first
      final eventsSubscription = controller.events.listen((event) => events.add(event.type));

      controller
        ..update(0.9) // appeared
        ..update(0.5) // still visible, ratio moved
        ..update(0) // disappeared
        ..update(0); // a tick, not a change

      await Future<void>.delayed(Duration.zero);

      expect(changes.skip(1), hasLength(3)); // skip(1) drops the seed
      expect(events, [VisibilityEventType.appeared, VisibilityEventType.visible, VisibilityEventType.disappeared]);
      expect(controller.metrics.changeCount, 3);

      await subscription.cancel();
      await eventsSubscription.cancel();
      await controller.dispose();
    });

    test('a hidden start makes the first update(0) a tick, not a transition', () async {
      final controller = VisibilityController();
      final events = <VisibilityEventType>[];
      final subscription = controller.events.listen((event) => events.add(event.type));

      controller.update(0); // the controller is born hidden: nothing to announce

      await Future<void>.delayed(Duration.zero);

      expect(events, isEmpty);
      expect(controller.metrics.changeCount, 0);

      await subscription.cancel();
      await controller.dispose();
    });

    test('clamps into the 0.0 - 1.0 range before deciding', () async {
      final controller = VisibilityController();
      final changes = <VisibilitySnapshot>[];
      final subscription = controller.snapshots.listen(changes.add);

      controller
        ..update(-3) // clamps to 0.0, which is already the state: no publish
        ..update(7); // clamps to 1.0: appeared

      await Future<void>.delayed(Duration.zero);

      expect(changes.skip(1), hasLength(1));
      expect(controller.snapshot.state.visibility, 1.0);
      expect(controller.snapshot.state.visible, isTrue);

      await subscription.cancel();
      await controller.dispose();
    });

    test('a changed event keeps the ratio it already had', () async {
      final controller = VisibilityController();
      final events = <VisibilityEvent>[];
      final subscription = controller.events.listen(events.add);

      controller
        ..update(0.9)
        ..setViewport(value: true); // a real change: the viewport flag started false

      await Future<void>.delayed(Duration.zero);

      expect(events.last.type, VisibilityEventType.changed);
      expect(events.last.visibility, 0.9); // the setters do not touch the ratio

      await subscription.cancel();
      await controller.dispose();
    });
  });

  group('VisibilityController setters', () {
    test('a repeated value publishes nothing, a real change does', () async {
      final controller = VisibilityController();
      final changes = <VisibilitySnapshot>[];
      final subscription = controller.snapshots.listen(changes.add);

      controller
        ..setViewport(value: false) // already false: silent
        ..setViewport(value: true)
        ..setViewport(value: true) // repeat: silent
        ..setOccluded(value: false) // already false: silent
        ..setOccluded(value: true);

      await Future<void>.delayed(Duration.zero);

      // Only the two real changes; a layout pass calling the setters every
      // frame must not flood the streams.
      expect(changes.skip(1), hasLength(2));
      expect(controller.metrics.changeCount, 0); // setters do not count as visibility flips

      await subscription.cancel();
      await controller.dispose();
    });

    test('an observer sees events until it is removed', () {
      final controller = VisibilityController();
      final seen = <VisibilityEvent>[];
      final observer = _Observer(seen.add);

      controller
        ..addObserver(observer)
        ..update(0.9)
        ..removeObserver(observer)
        ..update(0);

      expect(seen, hasLength(1)); // the removal stopped the second delivery
      expect(seen.single.type, VisibilityEventType.appeared);
    });
  });

  group('VisibilityController metrics', () {
    test('visible and hidden stretches accumulate under a moved clock', () {
      final clock = _TickingClock();

      withClock(clock, () {
        final controller = VisibilityController()..update(0.9); // becomes visible at T

        clock.advance(const Duration(seconds: 10));
        controller.update(0); // goes hidden (only 0 counts): 10s of visible time banked
        clock.advance(const Duration(seconds: 5));
        controller.update(1); // visible again: 5s of hidden time banked

        final metrics = controller.metrics;
        expect(metrics.visibleDuration, const Duration(seconds: 10));
        expect(metrics.hiddenDuration, const Duration(seconds: 5));
        expect(metrics.changeCount, 3);
      });
    });
  });

  group('VisibilityController dispose', () {
    test('closes both streams', () async {
      final controller = VisibilityController();

      await controller.dispose();

      await expectLater(controller.snapshots, emitsInOrder([isA<VisibilitySnapshot>(), emitsDone]));
      await expectLater(controller.events, emitsDone);
    });
  });
}

/// Turns a callback into the [VisibilityObserver] interface.
class _Observer implements VisibilityObserver {
  _Observer(this.onEvent);

  final void Function(VisibilityEvent event) onEvent;

  @override
  void onVisibilityEvent(VisibilityEvent event) => onEvent(event);
}
