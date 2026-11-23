import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/cache/cache_entry.dart';
import 'package:media_core/src/cache/cache_key.dart';
import 'package:media_core/src/cache/cache_metrics.dart';
import 'package:media_core/src/cache/cache_result.dart';
import 'package:media_core/src/cache/cache_state.dart';

void main() {
  group('CacheKey', () {
    test('a key wraps its raw string and compares by it', () {
      const key = CacheKey('a');

      expect(key.value, 'a');
      expect(key, const CacheKey('a'));
      expect(key == const CacheKey('b'), isFalse);
      expect(key.isNotEmpty, isTrue);
      expect('$key', 'a');
    });

    test('an empty key is refused', () {
      expect(() => CacheKey(''), throwsA(isA<AssertionError>()));
    });
  });

  group('CacheResult', () {
    test('each kind reports itself and carries its entry accordingly', () {
      final entry = CacheEntry<String>(key: const CacheKey('k'), value: 'v');

      final hit = CacheResult<String>.hit(entry);
      expect(hit.isHit, isTrue);
      expect(hit.isMiss, isFalse);
      expect(hit.isExpired, isFalse);
      expect(hit.entry, same(entry));

      const miss = CacheResult<String>.miss();
      expect(miss.isMiss, isTrue);
      expect(miss.entry, isNull); // a miss has nothing to show

      final expired = CacheResult<String>.expired(entry);
      expect(expired.isExpired, isTrue);
      expect(expired.entry, same(entry)); // the stale entry travels for inspection
    });
  });

  group('CacheMetrics', () {
    test('the recorders accumulate and the derived numbers read the totals', () {
      final metrics = const CacheMetrics()
          .recordHit(bytes: 10)
          .recordHit(bytes: 30)
          .recordMiss()
          .recordWrite(bytes: 5)
          .recordRemoval()
          .recordEviction()
          .recordExpiration();

      expect(metrics.hits, 2);
      expect(metrics.misses, 1);
      expect(metrics.lookups, 3);
      expect(metrics.writes, 1);
      expect(metrics.removals, 1);
      expect(metrics.evictions, 1);
      expect(metrics.expirations, 1);
      expect(metrics.bytesRead, 40);
      expect(metrics.bytesWritten, 5);
      expect(metrics.operations, 5); // lookups + writes + removals; evictions/expirations are outcomes, not operations
      expect(metrics.hitRate, closeTo(2 / 3, 1e-9));
      expect(metrics.missRate, closeTo(1 / 3, 1e-9));
    });

    test('the rates stay zero before any lookup happened', () {
      expect(const CacheMetrics().hitRate, 0);
      expect(const CacheMetrics().missRate, 0);
      expect(const CacheMetrics().lookups, 0);
    });

    test('reset returns the all-zero snapshot and toMap carries the derived rates', () {
      final metrics = const CacheMetrics().recordHit().recordMiss().recordMiss();

      expect(metrics.reset(), const CacheMetrics());

      final map = metrics.toMap();

      expect(map['hits'], 1);
      expect(map['misses'], 2);
      expect(map['hitRate'], closeTo(1 / 3, 1e-9));
      expect(map['missRate'], closeTo(2 / 3, 1e-9));
      expect(map['lookups'], 3);
    });
  });

  group('CacheState', () {
    test('the initial state is uninitialized and empty', () {
      const state = CacheState.initial();

      expect(state.initialized, isFalse);
      expect(state.isEmpty, isTrue);
      expect(state.isNotEmpty, isFalse);
      expect(state.size, 0);
      expect(state.sizeBytes, 0);
      expect(state.metrics, const CacheMetrics());
    });

    test('update replaces only what it is given and keeps the lifecycle flag', () {
      const state = CacheState(initialized: true, size: 2, sizeBytes: 20, metrics: CacheMetrics(hits: 1));

      final grown = state.update(size: 3, sizeBytes: 30);

      expect(grown.initialized, isTrue);
      expect(grown.size, 3);
      expect(grown.sizeBytes, 30);
      expect(grown.metrics, state.metrics); // untouched fields carry over
    });

    test('initialize turns the flag on and reset discards everything', () {
      const state = CacheState.initial();

      final started = state.initialize(size: 1, sizeBytes: 8, metrics: const CacheMetrics(writes: 1));

      expect(started.initialized, isTrue);
      expect(started.size, 1);
      expect(started.sizeBytes, 8);
      expect(started.metrics, const CacheMetrics(writes: 1));
      expect(started.isNotEmpty, isTrue);

      expect(started.reset(), const CacheState.initial());
    });

    test('toMap nests the metrics', () {
      const state = CacheState(initialized: true, size: 1, sizeBytes: 2, metrics: CacheMetrics(hits: 3));

      final map = state.toMap();

      expect(map['initialized'], isTrue);
      expect(map['size'], 1);
      expect(map['sizeBytes'], 2);
      expect((map['metrics']! as Map)['hits'], 3);
    });
  });
}
