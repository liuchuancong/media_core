import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/event/event_context.dart';
import 'package:media_core/src/event/event_filter.dart';
import 'package:media_core/src/event/event_priority.dart';
import 'package:media_core/src/event/player_event.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/event/library.dart';

GenericPlayerEvent _event(PlayerEventType type, {EventPriority? priority, EventContext? context}) =>
    GenericPlayerEvent(type: type, priority: priority ?? EventPriority.normal, context: context);

void main() {
  group('AllowAllEventFilter', () {
    test('every event passes', () {
      const filter = AllowAllEventFilter();

      expect(filter.accepts(_event(PlayerEventType.playback)), isTrue);
      expect(filter.accepts(_event(PlayerEventType.error)), isTrue);
    });
  });

  group('EventTypeFilter', () {
    test('listed kinds pass, strangers do not', () {
      const filter = EventTypeFilter({PlayerEventType.cache, PlayerEventType.recording});

      expect(filter.accepts(_event(PlayerEventType.cache)), isTrue);
      expect(filter.accepts(_event(PlayerEventType.recording)), isTrue);
      expect(filter.accepts(_event(PlayerEventType.playback)), isFalse);
    });

    test('an unknown kind passes by default and can be shut out', () {
      const defaultFilter = EventTypeFilter({PlayerEventType.playback});
      const strictFilter = EventTypeFilter({PlayerEventType.playback}, includeUnknown: false);

      expect(defaultFilter.accepts(_event(PlayerEventType.unknown)), isTrue);
      expect(strictFilter.accepts(_event(PlayerEventType.unknown)), isFalse);
    });
  });

  group('EventPriorityFilter', () {
    test('the boundary itself passes, anything quieter does not', () {
      const filter = EventPriorityFilter(EventPriority.high);

      expect(filter.accepts(_event(PlayerEventType.playback, priority: EventPriority.critical)), isTrue);
      expect(filter.accepts(_event(PlayerEventType.playback, priority: EventPriority.high)), isTrue);
      expect(filter.accepts(_event(PlayerEventType.playback, priority: EventPriority.normal)), isFalse);
      expect(filter.accepts(_event(PlayerEventType.playback, priority: EventPriority.low)), isFalse);
    });
  });

  group('EventContextFilter', () {
    test('an event with no context matches nothing, even an empty filter', () {
      const filter = EventContextFilter();

      expect(filter.accepts(_event(PlayerEventType.playback)), isFalse);
    });

    test('supplied ids must match; omitted ids are not part of the match', () {
      final filter = EventContextFilter(playerId: PlayerId('p1'), sourceId: SourceId('src1'));

      final matching = _event(
        PlayerEventType.playback,
        context: EventContext(playerId: PlayerId('p1'), sourceId: SourceId('src1')),
      );
      final wrongSource = _event(
        PlayerEventType.playback,
        context: EventContext(playerId: PlayerId('p1'), sourceId: SourceId('other')),
      );
      final otherPlayer = _event(
        PlayerEventType.playback,
        context: EventContext(playerId: PlayerId('p9'), sourceId: SourceId('src1')),
      );

      expect(filter.accepts(matching), isTrue);
      expect(filter.accepts(wrongSource), isFalse);
      expect(filter.accepts(otherPlayer), isFalse);
    });

    test('a bare context with no ids satisfies an empty filter', () {
      const filter = EventContextFilter();

      expect(filter.accepts(_event(PlayerEventType.playback, context: EventContext())), isTrue);
    });
  });

  group('CompositeEventFilter', () {
    test('every sub-filter must agree', () {
      const composite = CompositeEventFilter([
        EventTypeFilter({PlayerEventType.cache}),
        EventPriorityFilter(EventPriority.high),
      ]);

      expect(composite.accepts(_event(PlayerEventType.cache, priority: EventPriority.critical)), isTrue);
      expect(composite.accepts(_event(PlayerEventType.playback, priority: EventPriority.critical)), isFalse);
      expect(composite.accepts(_event(PlayerEventType.cache, priority: EventPriority.low)), isFalse);
    });
  });
}
