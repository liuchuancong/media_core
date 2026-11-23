import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/event/event_dispatcher.dart' as mc;
import 'package:media_core/src/event/event_filter.dart';
import 'package:media_core/src/event/event_priority.dart';
import 'package:media_core/src/event/player_event.dart';
import 'package:media_core/src/event/player_event_bus.dart';
import 'package:media_core/src/models/event/library.dart';

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

GenericPlayerEvent _event(PlayerEventType type, {EventPriority? priority}) =>
    GenericPlayerEvent(type: type, data: {'n': type.name}, priority: priority ?? EventPriority.normal);

void main() {
  group('PlayerEventBus', () {
    test('a published event reaches an unfiltered subscriber', () async {
      final bus = PlayerEventBus();
      final seen = <PlayerEvent>[];
      bus.subscribe(seen.add);
      addTearDown(bus.dispose);

      bus.publish(_event(PlayerEventType.playback));
      await _settle();

      expect(seen, hasLength(1));
      expect(seen.single.type, PlayerEventType.playback);
    });

    test('publishAll keeps the order it was handed', () async {
      final bus = PlayerEventBus();
      final seen = <PlayerEventType>[];
      bus.subscribe((event) => seen.add(event.type));
      addTearDown(bus.dispose);

      bus.publishAll([
        _event(PlayerEventType.buffering),
        _event(PlayerEventType.playback),
        _event(PlayerEventType.cache),
      ]);
      await _settle();

      expect(seen, [PlayerEventType.buffering, PlayerEventType.playback, PlayerEventType.cache]);
    });

    test('a type filter delivers only its kinds', () async {
      final bus = PlayerEventBus();
      final seen = <PlayerEvent>[];
      bus.subscribe(seen.add, filter: const EventTypeFilter({PlayerEventType.lifecycle, PlayerEventType.error}));
      addTearDown(bus.dispose);

      bus
        ..publish(_event(PlayerEventType.playback))
        ..publish(_event(PlayerEventType.error))
        ..publish(_event(PlayerEventType.lifecycle));
      await _settle();

      expect(seen.map((e) => e.type), [PlayerEventType.error, PlayerEventType.lifecycle]);
    });

    test('a minimum priority bars quieter traffic from the subscriber', () async {
      final bus = PlayerEventBus();
      final seen = <PlayerEvent>[];
      bus.subscribe(seen.add, minimumPriority: EventPriority.high);
      addTearDown(bus.dispose);

      bus
        ..publish(_event(PlayerEventType.diagnostics)) // low
        ..publish(_event(PlayerEventType.playback)) // normal
        ..publish(_event(PlayerEventType.playback, priority: EventPriority.high))
        ..publish(const PlayerErrorEvent(error: 'boom')); // error events default high
      await _settle();

      expect(seen, hasLength(2));
    });

    test('pause holds delivery and resume releases what was held', () async {
      final bus = PlayerEventBus();
      final seen = <PlayerEvent>[];
      final subscription = bus.subscribe(seen.add);
      addTearDown(bus.dispose);

      subscription.pause();
      bus.publish(_event(PlayerEventType.playback));
      await _settle();
      expect(seen, isEmpty);

      subscription.resume();
      await _settle();
      expect(seen, hasLength(1)); // the held event came through
    });

    test('next() resolves with the first event the filter accepts', () async {
      final bus = PlayerEventBus();
      addTearDown(bus.dispose);

      final waiting = bus.next(filter: const EventTypeFilter({PlayerEventType.fallback}));
      await _settle();

      bus.publish(_event(PlayerEventType.playback));
      await _settle();
      bus.publish(_event(PlayerEventType.fallback));

      expect((await waiting).type, PlayerEventType.fallback);
    });

    test('a cancelled subscription stops receiving and cancel is idempotent', () async {
      final bus = PlayerEventBus();
      final seen = <PlayerEvent>[];
      final subscription = bus.subscribe(seen.add);
      addTearDown(bus.dispose);

      await subscription.cancel();
      await subscription.cancel(); // idempotent

      bus.publish(_event(PlayerEventType.playback));
      await _settle();

      expect(subscription.isCancelled, isTrue);
      expect(seen, isEmpty);
    });

    test('dispose rejects further use and is idempotent', () async {
      final bus = PlayerEventBus();

      await bus.dispose();
      await bus.dispose();

      expect(bus.isDisposed, isTrue);
      expect(() => bus.publish(_event(PlayerEventType.playback)), throwsStateError);
      expect(() => bus.subscribe((_) {}), throwsStateError);
      expect(bus.next, throwsStateError);
    });
  });

  group('EventSubscription', () {
    test('pause and resume drive delivery through the subscription', () async {
      final bus = PlayerEventBus();
      final seen = <PlayerEvent>[];
      final subscription = bus.subscribe(seen.add);
      addTearDown(bus.dispose);

      subscription.pause();
      bus.publish(_event(PlayerEventType.playback));
      await _settle();
      expect(seen, isEmpty);

      subscription.resume();
      await _settle();
      expect(seen, hasLength(1));
    });
  });

  group('EventDispatcher', () {
    test('subscribeOnce fires once and removes itself from the registry', () async {
      final bus = PlayerEventBus();
      final dispatcher = bus.dispatcher;
      final seen = <PlayerEvent>[];
      addTearDown(bus.dispose);

      final subscription = dispatcher.subscribeOnce(seen.add);
      await _settle();
      expect(dispatcher.isDisposed, isFalse);

      bus.publish(_event(PlayerEventType.playback));
      await _settle();
      expect(seen, hasLength(1));

      bus.publish(_event(PlayerEventType.playback));
      await _settle();

      expect(seen, hasLength(1)); // the one-shot stayed dead
      expect(subscription.isCancelled, isTrue);
    });

    test('a one-shot listener that throws still consumes its one shot', () async {
      final seen = <PlayerEvent>[];
      final escaped = <Object>[];

      // The delivery microtask runs in the zone the subscription was
      // registered in, so the bus lives inside the guarded zone too — a
      // listener throw surfaces there, and that is delivery-host business
      // (same as for a plain subscribe). The contract under test is that
      // the cancellation ran before the throw: the subscription is dead.
      await runZonedGuarded(() async {
        final bus = PlayerEventBus();

        bus.dispatcher.subscribeOnce((event) {
          seen.add(event);
          throw StateError('listener exploded');
        });

        bus.publish(_event(PlayerEventType.playback));
        await _settle();

        bus.publish(_event(PlayerEventType.playback));
        await _settle();
        await bus.dispose();
      }, (error, stackTrace) => escaped.add(error));

      expect(escaped, hasLength(1)); // the listener's own throw, reported once
      expect(seen, hasLength(1)); // the one-shot stayed dead after its single fire
    });

    test('dispatchTo answers whether the filter let the event through', () {
      final dispatcher = mc.EventDispatcher();

      final delivered = dispatcher.dispatchTo(
        _event(PlayerEventType.cache),
        (_) {},
        filter: const EventTypeFilter({PlayerEventType.cache}),
      );
      final rejected = dispatcher.dispatchTo(
        _event(PlayerEventType.playback),
        (_) {},
        filter: const EventTypeFilter({PlayerEventType.cache}),
      );

      expect(delivered, isTrue);
      expect(rejected, isFalse);
    });

    test('cancelAll silences every subscriber at once', () async {
      final bus = PlayerEventBus();
      final dispatcher = bus.dispatcher;
      final first = <PlayerEvent>[];
      final second = <PlayerEvent>[];
      dispatcher
        ..subscribe(first.add)
        ..subscribe(second.add);
      addTearDown(bus.dispose);

      await dispatcher.cancelAll();

      bus.publish(_event(PlayerEventType.playback));
      await _settle();

      expect(first, isEmpty);
      expect(second, isEmpty);
    });
  });

  group('EventSubscription paper trail', () {
    test('a subscription remembers the filter it was built with', () async {
      final bus = PlayerEventBus();
      addTearDown(bus.dispose);

      const filter = EventTypeFilter({PlayerEventType.cache});
      final subscription = bus.subscribe((_) {}, filter: filter);

      expect(subscription.filter, filter);
      expect(subscription.once, isFalse);
      expect(subscription.isCancelled, isFalse);
    });
  });
}
