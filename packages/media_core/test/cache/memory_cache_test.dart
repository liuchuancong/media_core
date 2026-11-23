import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/cache/cache_entry.dart';
import 'package:media_core/src/cache/cache_eviction.dart';
import 'package:media_core/src/cache/cache_key.dart';
import 'package:media_core/src/cache/memory_cache.dart';
import 'package:media_core_memory/media_core_memory.dart';

CacheEntry<int> _entry(String key, int value, {DateTime? accessedAt, DateTime? expiresAt, int sizeBytes = 1}) {
  return CacheEntry<int>(
    key: CacheKey(key),
    value: value,
    accessedAt: accessedAt,
    sizeBytes: sizeBytes,
    expiresAt: expiresAt,
  );
}

/// A policy that trims from the front of the storage order until within limits.
class _TrimOldestFirst implements CacheEviction<int> {
  const _TrimOldestFirst();

  @override
  List<CacheEntry<int>> select(List<CacheEntry<int>> entries, {required int maxEntries, required int maxBytes}) {
    if (maxEntries > 0 && entries.length > maxEntries) {
      return entries.take(entries.length - maxEntries).toList();
    }

    return const <CacheEntry<int>>[];
  }
}

void main() {
  final stale = DateTime(2020);

  group('MemoryCache lifecycle', () {
    test('a cache refuses reads before it is initialized', () async {
      final cache = MemoryCache<int>();

      await expectLater(cache.read(const CacheKey('k')), throwsStateError);

      await cache.initialize();
      await cache.initialize(); // idempotent

      expect(await cache.read(const CacheKey('k')), isNull); // ready now, simply empty

      await cache.dispose();
    });

    test('a disposed cache refuses everything and is idempotent about it', () async {
      final cache = MemoryCache<int>(); // dispose works from any lifecycle point

      await cache.dispose();
      await cache.dispose();

      expect(cache.read(const CacheKey('k')), throwsStateError);
      expect(cache.write(_entry('k', 1)), throwsStateError);
      expect(cache.remove(const CacheKey('k')), throwsStateError);
      expect(cache.clear(), throwsStateError);
      expect(cache.entries(), throwsStateError);
      expect(cache.contains(const CacheKey('k')), throwsStateError);
      expect(cache.evict, throwsStateError);
      expect(cache.length, 0); // the passive getters read the emptied truth instead of guarding
      expect(cache.sizeBytes, 0);
    });

    test('write and read round-trip the value', () async {
      final cache = MemoryCache<int>();
      await cache.initialize();
      addTearDown(cache.dispose);

      await cache.write(_entry('k', 42, sizeBytes: 4));

      final entry = await cache.read(const CacheKey('k'));

      expect(entry!.value, 42);
      expect(entry.sizeBytes, 4);
      expect(cache.length, 1);
      expect(cache.sizeBytes, 4);
      expect(await cache.contains(const CacheKey('k')), isTrue);
      expect(await cache.contains(const CacheKey('nope')), isFalse);
    });

    test('a read refreshes the access stamp the policy sorts by', () async {
      final cache = MemoryCache<int>();
      await cache.initialize();
      addTearDown(cache.dispose);

      await cache.write(_entry('k', 1, accessedAt: DateTime(2026)));

      final touched = await cache.read(const CacheKey('k'));

      expect(touched!.accessedAt.isAfter(DateTime(2026)), isTrue); // the touch is the point

      // A re-read re-touches: never older than the previous stamp (the clock
      // may have moved between the two reads, so equality is not promised).
      final reread = await cache.read(const CacheKey('k'));
      expect(reread!.accessedAt.isBefore(touched.accessedAt), isFalse);
    });

    test('a read of an absent key answers null without drama', () async {
      final cache = MemoryCache<int>();
      await cache.initialize();
      addTearDown(cache.dispose);

      expect(await cache.read(const CacheKey('ghost')), isNull);
    });
  });

  group('MemoryCache expiry', () {
    test('an expired read prunes the entry but hands back the stale one', () async {
      final cache = MemoryCache<int>();
      await cache.initialize();
      addTearDown(cache.dispose);

      await cache.write(_entry('k', 1, expiresAt: stale));

      final entry = await cache.read(const CacheKey('k'));

      expect(entry, isNotNull); // the caller classifies the lookup, not the storage
      expect(entry!.isExpired, isTrue);
      expect(cache.length, 0); // but the cache did not keep it
      expect(await cache.contains(const CacheKey('k')), isFalse);
    });

    test('contains answers false for expired entries and releases their bytes', () async {
      final account = MediaCoreMemory.of(MemoryModule.cache);
      final cache = MemoryCache<int>();
      await cache.initialize();
      addTearDown(cache.dispose);

      final before = account.bytes;
      await cache.write(_entry('k', 1, expiresAt: stale, sizeBytes: 777));
      expect(account.bytes, before + 777); // the write reported its bytes

      expect(await cache.contains(const CacheKey('k')), isFalse);
      expect(account.bytes, before); // the pruning was reported too
    });

    test('entries list everything stored, expired included', () async {
      final cache = MemoryCache<int>();
      await cache.initialize();
      addTearDown(cache.dispose);

      await cache.write(_entry('live', 1));
      await cache.write(_entry('stale', 2, expiresAt: stale));

      final listed = await cache.entries();

      expect(listed, hasLength(2)); // listing is a read, not a purge — removeExpired decides
      expect(listed.where((entry) => entry.isExpired).length, 1);

      expect(() => listed.add(_entry('x', 3)), throwsUnsupportedError);
    });
  });

  group('MemoryCache eviction', () {
    test('the entry limit evicts the least recently touched on write', () async {
      final cache = MemoryCache<int>(maxEntries: 2);
      await cache.initialize();
      addTearDown(cache.dispose);

      await cache.write(_entry('a', 1, accessedAt: DateTime(2026)));
      await cache.write(_entry('b', 2, accessedAt: DateTime(2026, 1, 2)));
      await cache.write(_entry('c', 3, accessedAt: DateTime(2026, 1, 3)));

      expect(cache.length, 2);
      expect(await cache.contains(const CacheKey('a')), isFalse); // the stalest left
      expect(cache.evictedCount, 1);
    });

    test('the byte budget evicts until the total fits', () async {
      final cache = MemoryCache<int>(maxBytes: 15);
      await cache.initialize();
      addTearDown(cache.dispose);

      await cache.write(_entry('a', 1, sizeBytes: 10, accessedAt: DateTime(2026)));
      await cache.write(_entry('b', 2, sizeBytes: 10, accessedAt: DateTime(2026, 1, 2)));
      await cache.write(_entry('c', 3, sizeBytes: 10, accessedAt: DateTime(2026, 1, 3)));

      expect(cache.length, 1); // 30 bytes offered, 10 kept
      expect(cache.sizeBytes, 10);
      expect(cache.evictedCount, 2);
    });

    test('an explicit evict respects the limit and accounts what was removed', () async {
      final account = MediaCoreMemory.of(MemoryModule.cache);
      final cache = MemoryCache<int>(maxEntries: 1, eviction: const _TrimOldestFirst());
      await cache.initialize();
      addTearDown(cache.dispose);

      final before = account.bytes;
      await cache.write(_entry('a', 1, sizeBytes: 5, accessedAt: DateTime(2026)));
      await cache.write(_entry('b', 2, sizeBytes: 6, accessedAt: DateTime(2026, 1, 2)));

      expect(cache.length, 1); // the write-path eviction already fired
      expect(cache.evictedCount, 1);

      final evicted = cache.evict();

      expect(evicted, isEmpty); // within the limit, nothing to do
      expect(cache.evictedCount, 1); // no double counting on an idle sweep
      expect(account.bytes, before + 6); // only the survivor is still accounted
    });
  });

  group('MemoryCache removal', () {
    test('remove takes exactly its own key and clear takes everything', () async {
      final cache = MemoryCache<int>();
      await cache.initialize();
      addTearDown(cache.dispose);

      await cache.write(_entry('a', 1));
      await cache.write(_entry('b', 2));

      expect(await cache.remove(const CacheKey('a')), isTrue);
      expect(await cache.remove(const CacheKey('a')), isFalse); // nothing left to take

      expect(await cache.contains(const CacheKey('b')), isTrue);
      expect(cache.length, 1);

      await cache.clear();

      expect(cache.length, 0);
      expect(cache.sizeBytes, 0);
    });
  });
}
