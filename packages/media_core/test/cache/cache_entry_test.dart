import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/cache/cache_entry.dart';
import 'package:media_core/src/cache/cache_key.dart';

/// A clock the test advances by hand, so timestamps move deterministically.
class _TickingClock extends Clock {
  DateTime _now = DateTime(2026, 1, 1, 12);

  void advance(Duration delta) => _now = _now.add(delta);

  @override
  DateTime now() => _now;
}

void main() {
  group('CacheEntry stamps', () {
    test('a fresh entry stamps now, and a backdated creation keeps its own access stamp', () {
      withClock(_TickingClock()..advance(const Duration(hours: 3)), () {
        final entry = CacheEntry<String>(key: const CacheKey('k'), value: 'v');

        expect(entry.createdAt, DateTime(2026, 1, 1, 15));
        expect(entry.accessedAt, entry.createdAt); // fresh means untouched
      });

      final backdated = CacheEntry<String>(key: const CacheKey('k'), value: 'v', createdAt: DateTime(2025, 6));

      expect(backdated.accessedAt, DateTime(2025, 6)); // falls back on createdAt, not on now
    });

    test('an entry with no deadline never expires', () {
      final entry = CacheEntry<String>(key: const CacheKey('k'), value: 'v');

      expect(entry.hasExpiration, isFalse);
      expect(entry.isValid, isTrue);
      expect(entry.isExpired, isFalse);
    });

    test('the deadline moment itself is already expired', () {
      final entry = CacheEntry<String>(key: const CacheKey('k'), value: 'v', expiresAt: DateTime(2026, 3));

      withClock(Clock.fixed(DateTime(2026, 3).subtract(const Duration(milliseconds: 1))), () {
        expect(entry.isExpired, isFalse); // still one breath before the line
      });

      withClock(Clock.fixed(DateTime(2026, 3)), () {
        expect(entry.isExpired, isTrue); // not isBefore means over
        expect(entry.isValid, isFalse);
      });
    });

    test('age and idle duration read the clock, not each other', () {
      final clock = _TickingClock()..advance(const Duration(days: 2));

      withClock(clock, () {
        final entry = CacheEntry<String>(
          key: const CacheKey('k'),
          value: 'v',
          createdAt: DateTime(2026),
          accessedAt: DateTime(2026, 1, 3, 12), // the current moment of the fake clock
        );

        expect(entry.age, const Duration(days: 2, hours: 12));
        expect(entry.idleDuration, Duration.zero);

        clock.advance(const Duration(hours: 5));

        expect(entry.age, const Duration(days: 2, hours: 17));
        expect(entry.idleDuration, const Duration(hours: 5));
      });
    });

    test('touch refreshes the access stamp and keeps the identity', () {
      final clock = _TickingClock();

      withClock(clock, () {
        final entry = CacheEntry<String>(
          key: const CacheKey('k'),
          value: 'v',
          createdAt: DateTime(2026),
          sizeBytes: 10,
        );

        clock.advance(const Duration(minutes: 9));

        final touched = entry.touch();

        expect(touched.accessedAt, DateTime(2026, 1, 1, 12, 9));
        expect(touched.createdAt, entry.createdAt);
        expect(touched.value, 'v');
        expect(touched.sizeBytes, 10);
        expect(touched.expiresAt, entry.expiresAt);
        expect(touched.key, same(entry.key));

        expect(entry.touch(accessedAt: DateTime(2020)).accessedAt, DateTime(2020)); // an explicit stamp wins
      });
    });

    test('copyWith replaces what it is given and keeps the rest', () {
      final entry = CacheEntry<String>(
        key: const CacheKey('k'),
        value: 'v',
        createdAt: DateTime(2026),
        expiresAt: DateTime(2026, 1, 2),
        sizeBytes: 4,
        metadata: const {'a': 1},
      );

      final renamed = entry.copyWith(value: 'w', sizeBytes: 9);

      expect(renamed.value, 'w');
      expect(renamed.sizeBytes, 9);
      expect(renamed.key, entry.key);
      expect(renamed.createdAt, entry.createdAt);
      expect(renamed.expiresAt, entry.expiresAt);
      expect(renamed.metadata, entry.metadata);
    });

    test('toMap serializes the entry, and the encoder shapes the value', () {
      final entry = CacheEntry<String>(
        key: const CacheKey('k'),
        value: 'abc',
        createdAt: DateTime(2026),
        accessedAt: DateTime(2026),
        expiresAt: DateTime(2026, 1, 2),
        sizeBytes: 3,
        metadata: const {'a': 1},
      );

      final map = entry.toMap();

      expect(map['key'], 'k');
      expect(map['value'], 'abc');
      expect(map['createdAt'], '2026-01-01T00:00:00.000');
      expect(map['accessedAt'], '2026-01-01T00:00:00.000');
      expect(map['expiresAt'], '2026-01-02T00:00:00.000');
      expect(map['sizeBytes'], 3);
      expect(map['metadata'], {'a': 1});

      expect(entry.toMap(valueEncoder: (value) => 'enc:$value')['value'], 'enc:abc');
    });

    test('entries with the same facts are equal', () {
      final a = CacheEntry<String>(key: const CacheKey('k'), value: 'v', createdAt: DateTime(2026));
      final b = CacheEntry<String>(key: const CacheKey('k'), value: 'v', createdAt: DateTime(2026));

      expect(a, equals(b));
      expect(a == b.copyWith(value: 'w'), isFalse);
    });
  });
}
