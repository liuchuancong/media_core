import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/bug/fault_event.dart';
import 'package:media_core/src/bug/fault_type.dart';
import 'package:media_core/src/models/bug/library.dart';

FaultConfig _config({FaultType? type, bool enabled = true, double probability = 1.0}) {
  return FaultConfig.of(type: type ?? FaultType.timeout, enabled: enabled, probability: probability);
}

void main() {
  group('FaultEvent construction', () {
    test('an event records the moment it happened under the injected clock', () {
      final moment = DateTime(2026, 3, 1, 12);

      final event = withClock(Clock.fixed(moment), () {
        return FaultEvent.injected(faultId: ' f1 ', config: _config());
      });

      expect(event.faultId, 'f1'); // the id is trimmed
      expect(event.occurredAt, moment);
      expect(event.timestamp, moment);
      expect(event.id, 'f1');
    });

    test('an explicit occurredAt wins over the clock', () {
      final event = FaultEvent.injected(faultId: 'f1', config: _config(), occurredAt: DateTime(2026));

      expect(event.occurredAt, DateTime(2026));
    });

    test('a blank fault id is rejected before it can exist', () {
      expect(() => FaultEvent.injected(faultId: '   ', config: _config()), throwsArgumentError);
    });

    test('a type that disagrees with its config is refused', () {
      expect(
        () => FaultEvent(
          faultId: 'f1',
          type: FaultType.delay,
          config: _config(type: FaultType.timeout),
        ),
        throwsArgumentError,
      );
    });

    test('the injected factory always agrees with its config', () {
      final event = FaultEvent.injected(
        faultId: 'f1',
        config: _config(type: FaultType.chaos),
      );

      expect(event.type, FaultType.chaos);
      expect(event.isChaos, isTrue);
    });

    test('two events with the same fields are equal', () {
      final a = FaultEvent.injected(faultId: 'f1', config: _config(), occurredAt: DateTime(2026), source: 'test');
      final b = FaultEvent.injected(faultId: 'f1', config: _config(), occurredAt: DateTime(2026), source: 'test');

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });
  });

  group('FaultEvent diagnostics', () {
    test('blank attachments do not count as present', () {
      final event = FaultEvent.injected(faultId: 'f1', config: _config(), source: '  ', target: '');

      expect(event.hasSource, isFalse);
      expect(event.hasTarget, isFalse);
      expect(event.hasMetadata, isFalse);
    });

    test('each attached diagnostic is present', () {
      final event = FaultEvent.injected(
        faultId: 'f1',
        config: _config(),
        source: 'scheduler',
        target: 'player-1',
        metadata: const {'attempt': 1},
      );

      expect(event.hasSource, isTrue);
      expect(event.hasTarget, isTrue);
      expect(event.hasMetadata, isTrue);
      expect(event.metadataAs<Map<String, Object?>>(), {'attempt': 1});
      expect(event.metadataAs<String>(), isNull); // a wrong type reads as nothing
    });

    test('the family flags delegate to the type', () {
      final delay = FaultEvent.injected(
        faultId: 'f1',
        config: _config(type: FaultType.delay),
      );
      final backend = FaultEvent.injected(
        faultId: 'f1',
        config: _config(type: FaultType.backendFailure),
      );
      final memory = FaultEvent.injected(
        faultId: 'f1',
        config: _config(type: FaultType.memoryPressure),
      );

      expect(delay.isDelay, isTrue);
      expect(delay.isDisruptive, isFalse);
      expect(backend.isBackendRelated, isTrue);
      expect(backend.isDisruptive, isTrue);
      expect(memory.isResourceRelated, isTrue);
      expect(memory.isStress, isTrue);
    });
  });

  group('FaultEvent surgery', () {
    test('copyWith replaces one field at a time', () {
      final base = FaultEvent.injected(
        faultId: 'f1',
        config: _config(),
        occurredAt: DateTime(2026),
        source: 'a',
        target: 'b',
        metadata: 1,
      );

      final moved = base.copyWith(faultId: 'f2', occurredAt: DateTime(2027), source: 'c', target: 'd', metadata: 2);

      expect(moved.faultId, 'f2');
      expect(moved.occurredAt, DateTime(2027));
      expect(moved.source, 'c');
      expect(moved.target, 'd');
      expect(moved.metadata, 2);

      // The original never changed.
      expect(base.faultId, 'f1');
      expect(base.source, 'a');
    });

    test('copyWith refuses a type that its config does not name', () {
      final event = FaultEvent.injected(
        faultId: 'f1',
        config: _config(type: FaultType.timeout),
      );

      expect(() => event.copyWith(type: FaultType.delay), throwsArgumentError);
    });

    test('copyWith accepts the type its new config names', () {
      final event = FaultEvent.injected(
        faultId: 'f1',
        config: _config(type: FaultType.timeout),
      );
      final other = _config(type: FaultType.delay);

      final moved = event.copyWith(config: other);

      expect(moved.type, FaultType.delay);
    });

    test('the with family sets and the without family clears', () {
      final base = FaultEvent.injected(faultId: 'f1', config: _config(), source: 'a', target: 'b', metadata: 1);

      expect(base.withMetadata(2).metadata, 2);
      expect(base.withoutMetadata().hasMetadata, isFalse);
      expect(base.withSource('c').source, 'c');
      expect(base.withoutSource().hasSource, isFalse);
      expect(base.withTarget('d').target, 'd');
      expect(base.withoutTarget().hasTarget, isFalse);

      // Clearing one attachment keeps the others.
      final stripped = base.withoutSource();
      expect(stripped.hasTarget, isTrue);
      expect(stripped.hasMetadata, isTrue);
    });

    test('withSource can clear by passing null', () {
      final base = FaultEvent.injected(faultId: 'f1', config: _config(), source: 'a');

      expect(base.withSource(null).hasSource, isFalse);
    });
  });

  group('FaultEvent time helpers', () {
    test('isBefore and isAfter read the occurred-at column', () {
      final early = FaultEvent.injected(faultId: 'f1', config: _config(), occurredAt: DateTime(2026));
      final late = FaultEvent.injected(faultId: 'f2', config: _config(), occurredAt: DateTime(2027));

      expect(early.isBefore(late), isTrue);
      expect(late.isAfter(early), isTrue);
      expect(early.isAfter(late), isFalse);
    });

    test('elapsedSince measures from the event to now under the injected clock', () {
      final event = FaultEvent.injected(faultId: 'f1', config: _config(), occurredAt: DateTime(2026));

      final elapsed = withClock(Clock.fixed(DateTime(2026, 1, 1, 0, 0, 2)), event.elapsedSince);

      expect(elapsed, const Duration(seconds: 2));
      expect(event.elapsedSince(DateTime(2026, 1, 1, 0, 0, 10)), const Duration(seconds: 10));
    });
  });

  group('FaultEvent serialization', () {
    test('toMap carries the event and its whole config', () {
      final config = FaultConfig.of(
        type: FaultType.delay,
        probability: 0.5,
        delay: const Duration(milliseconds: 5),
        duration: const Duration(seconds: 1),
        maxOccurrences: 3,
        message: 'slow it down',
        metadata: {'lane': 'cn1'},
      );

      final event = FaultEvent.injected(
        faultId: 'f1',
        config: config,
        occurredAt: DateTime(2026),
        source: 'scheduler',
        target: 'player-1',
        metadata: 'hint',
      );

      final map = event.toMap();

      expect(map['faultId'], 'f1');
      expect(map['type'], 'delay');
      expect(map['occurredAt'], DateTime(2026).toIso8601String());
      expect(map['source'], 'scheduler');
      expect(map['target'], 'player-1');
      expect(map['metadata'], 'hint');

      final configMap = map['config']! as Map<String, Object?>;
      expect(configMap['type'], 'delay');
      expect(configMap['enabled'], isTrue);
      expect(configMap['probability'], 0.5);
      expect(configMap['delay'], const Duration(milliseconds: 5).inMicroseconds);
      expect(configMap['duration'], const Duration(seconds: 1).inMicroseconds);
      expect(configMap['maxOccurrences'], 3);
      expect(configMap['message'], 'slow it down');
      expect(configMap['metadata'], {'lane': 'cn1'});
    });

    test('toString names the event and its attachments', () {
      final event = FaultEvent.injected(faultId: 'f1', config: _config(), occurredAt: DateTime(2026), source: 'a');

      final text = event.toString();

      expect(text, startsWith('FaultEvent('));
      expect(text, contains('faultId: f1'));
      expect(text, contains('type: timeout'));
      expect(text, contains('source: a'));
    });
  });
}
