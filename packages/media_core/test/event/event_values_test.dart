import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/event/event_context.dart';
import 'package:media_core/src/event/event_priority.dart';
import 'package:media_core/src/event/player_event.dart';
import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/identity/operation_id.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/request_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/slot_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/event/library.dart';

void main() {
  group('EventPriorityValue', () {
    test('the ranks order low, normal, high, critical', () {
      const low = EventPriorityValue(EventPriority.low);
      const normal = EventPriorityValue(EventPriority.normal);
      const high = EventPriorityValue(EventPriority.high);
      const critical = EventPriorityValue(EventPriority.critical);

      expect(low < normal, isTrue);
      expect(normal < high, isTrue);
      expect(high < critical, isTrue);
      expect(critical > high, isTrue);
      expect(high >= high, isTrue);
      expect(high <= high, isTrue);
      expect(normal <= low, isFalse);
    });

    test('equal priorities compare equal and read equal as values', () {
      const a = EventPriorityValue(EventPriority.high);
      const b = EventPriorityValue(EventPriority.high);

      expect(a, b);
      expect(a >= b, isTrue);
      expect(a > b, isFalse);
    });
  });

  group('GenericPlayerEvent', () {
    test('copyWithContext swaps the context and keeps the payload', () {
      final context = EventContext(playerId: PlayerId('p1'));
      const event = GenericPlayerEvent(type: PlayerEventType.cache, data: {'action': 'preload'});

      final copied = event.copyWithContext(context);

      expect(copied.context, context);
      expect(copied.data, {'action': 'preload'});
      expect(copied.type, PlayerEventType.cache);
    });

    test('equality reads type, context, priority and data', () {
      const data = {'action': 'preload'};
      const a = GenericPlayerEvent(type: PlayerEventType.cache, data: data);
      const b = GenericPlayerEvent(type: PlayerEventType.cache, data: data);
      const different = GenericPlayerEvent(type: PlayerEventType.cache, data: {'action': 'drop'});

      expect(a, b);
      expect(a, isNot(different));
    });

    test('toMap carries type, priority, context and payload', () {
      const event = GenericPlayerEvent(type: PlayerEventType.cache, data: {'action': 'preload'});

      final map = event.toMap();

      expect(map['type'], 'cache');
      expect(map['priority'], 'normal');
      expect(map['data'], {'action': 'preload'});
      expect(map['context'], isNull);
    });
  });

  group('PlayerErrorEvent', () {
    test('errors default to high priority and carry their trace', () {
      final event = PlayerErrorEvent(error: StateError('engine died'), stackTrace: StackTrace.current);

      expect(event.type, PlayerEventType.error);
      expect(event.priority, EventPriority.high);
      expect(event.hasStackTrace, isTrue);
      expect(event.toMap()['error'], contains('engine died'));
    });

    test('a missing trace is reported as absent, not empty', () {
      const event = PlayerErrorEvent(error: 'boom');

      expect(event.hasStackTrace, isFalse);
      expect(event.toMap()['stackTrace'], isNull);
    });

    test('critical is opt-in', () {
      const event = PlayerErrorEvent(error: 'fatal', priority: EventPriority.critical);

      expect(event.isCritical, isTrue);
    });
  });

  group('PlayerLifecycleEvent', () {
    test('the action rides the payload and survives a context copy', () {
      final context = EventContext(playerId: PlayerId('p1'));
      const event = PlayerLifecycleEvent(action: 'opened', data: {'uri': 'https://example.com/a.flv'});

      final copied = event.copyWithContext(context);

      expect(copied.action, 'opened');
      expect(copied.data, {'uri': 'https://example.com/a.flv'});
      expect(copied.context, context);
      expect(copied.toMap()['action'], 'opened');
    });
  });

  group('EventContext', () {
    test('a fresh context stamps the current time by itself', () {
      final stamp = DateTime(2026, 3, 1, 12);

      final context = withClock(Clock.fixed(stamp), EventContext.new);

      expect(context.timestamp, stamp);
    });

    test('copyWith keeps the fields it was not given', () {
      final context = EventContext(playerId: PlayerId('p1'), metadata: const {'k': 'v'});

      final updated = context.copyWith(sourceId: SourceId('src1'));

      expect(updated.sourceId, SourceId('src1'));
      expect(updated.playerId, PlayerId('p1'));
      expect(updated.hasMetadata, isTrue);
    });

    test('the flag readers agree with the fields they watch', () {
      final bare = EventContext();
      final full = EventContext(
        playerId: PlayerId('p1'),
        sessionId: SessionId('s1'),
        slotId: SlotId('slot'),
        sourceId: SourceId('src'),
        operationId: OperationId('op'),
        requestId: RequestId('req'),
        generationId: GenerationId('gen'),
        metadata: const {'k': 'v'},
      );

      expect(bare.hasPlayer, isFalse);
      expect(full.hasPlayer, isTrue);
      expect(full.hasSession, isTrue);
      expect(full.hasSlot, isTrue);
      expect(full.hasSource, isTrue);
      expect(full.hasOperation, isTrue);
      expect(full.hasRequest, isTrue);
      expect(full.hasGeneration, isTrue);
      expect(full.hasMetadata, isTrue);
    });

    test('toMap renders every id and the timestamp as ISO-8601', () {
      final stamp = DateTime.utc(2026, 3, 1, 12);
      final context = EventContext(playerId: PlayerId('p1'), timestamp: stamp);

      final map = context.toMap();

      expect(map['playerId'], 'p1');
      expect(map['timestamp'], '2026-03-01T12:00:00.000Z');
    });

    test('equality includes the timestamp', () {
      final stamp = DateTime(2026, 3);
      final a = EventContext(playerId: PlayerId('p1'), timestamp: stamp);
      final b = EventContext(playerId: PlayerId('p1'), timestamp: stamp);
      final later = EventContext(playerId: PlayerId('p1'), timestamp: stamp.add(const Duration(days: 1)));

      expect(a, b);
      expect(a, isNot(later));
    });
  });
}
