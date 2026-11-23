import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/cache/cache_entry.dart';
import 'package:media_core/src/cache/cache_eviction.dart';
import 'package:media_core/src/cache/cache_key.dart';

CacheEntry<int> _entry(String key, {required DateTime accessedAt, int sizeBytes = 1}) {
  return CacheEntry<int>(
    key: CacheKey(key),
    value: 0,
    accessedAt: accessedAt,
    createdAt: accessedAt,
    sizeBytes: sizeBytes,
  );
}

void main() {
  final t1 = DateTime(2026);
  final t2 = t1.add(const Duration(minutes: 1));
  final t3 = t1.add(const Duration(minutes: 2));

  group('LruCacheEviction', () {
    test('evicts the least recently touched until the entry limit holds', () {
      const lru = LruCacheEviction<int>();

      final evicted = lru.select(
        [_entry('a', accessedAt: t1), _entry('b', accessedAt: t2), _entry('c', accessedAt: t3)],
        maxEntries: 2,
        maxBytes: 0,
      );

      expect(evicted.map((entry) => entry.key.value), ['a']); // the stalest leads the way out
    });

    test('keeps evicting while the byte budget is over', () {
      const lru = LruCacheEviction<int>();

      final evicted = lru.select(
        [
          _entry('a', accessedAt: t1, sizeBytes: 10),
          _entry('b', accessedAt: t2, sizeBytes: 10),
          _entry('c', accessedAt: t3, sizeBytes: 10),
        ],
        maxEntries: 0,
        maxBytes: 15,
      );

      expect(evicted.map((entry) => entry.key.value), ['a', 'b']); // 30 → 10 bytes, under budget
    });

    test('a lone entry too big for the budget is evicted anyway', () {
      const lru = LruCacheEviction<int>();

      final evicted = lru.select([_entry('a', accessedAt: t1, sizeBytes: 10)], maxEntries: 0, maxBytes: 5);

      expect(evicted, hasLength(1)); // the only way under the budget is out the door
    });

    test('a cache inside its limits evicts nothing, and zero limits are unbounded', () {
      const lru = LruCacheEviction<int>();
      final entries = [_entry('a', accessedAt: t1), _entry('b', accessedAt: t2)];

      expect(lru.select(entries, maxEntries: 5, maxBytes: 0), isEmpty);
      expect(lru.select(entries, maxEntries: 2, maxBytes: 100), isEmpty);
      expect(lru.select(entries, maxEntries: 0, maxBytes: 0), isEmpty); // no limit, no eviction
    });
  });

  group('FifoCacheEviction', () {
    test('reads creation order, blind to touches', () {
      const fifo = FifoCacheEviction<int>();

      final evicted = fifo.select(
        [
          _entry('a', accessedAt: t3), // touched most recently…
          _entry('b', accessedAt: t2),
          _entry('c', accessedAt: t1), // …but created first
        ],
        maxEntries: 2,
        maxBytes: 0,
      );

      expect(evicted.map((entry) => entry.key.value), ['c']); // oldest birth leaves first, recency is irrelevant
    });

    test('obeys the byte budget and skips an already-fitting cache', () {
      const fifo = FifoCacheEviction<int>();

      final evicted = fifo.select(
        [_entry('a', accessedAt: t1, sizeBytes: 8), _entry('b', accessedAt: t2, sizeBytes: 8)],
        maxEntries: 0,
        maxBytes: 10,
      );

      expect(evicted.map((entry) => entry.key.value), ['a']);

      expect(fifo.select([_entry('a', accessedAt: t1, sizeBytes: 4)], maxEntries: 0, maxBytes: 10), isEmpty);
    });
  });
}
