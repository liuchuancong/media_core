import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/cache/cache_entry.dart';
import 'package:media_core/src/cache/cache_key.dart';
import 'package:media_core/src/cache/cache_manager.dart';
import 'package:media_core/src/cache/cache_result.dart';
import 'package:media_core/src/cache/disk_cache.dart';
import 'package:media_core/src/cache/memory_cache.dart';

CacheEntry<int> _intEntry(String key, int value, {DateTime? expiresAt, int sizeBytes = 1}) {
  return CacheEntry<int>(key: CacheKey(key), value: value, sizeBytes: sizeBytes, expiresAt: expiresAt);
}

CacheEntry<Uint8List> _byteEntry(String key, List<int> values, {DateTime? expiresAt}) {
  return CacheEntry<Uint8List>(
    key: CacheKey(key),
    value: Uint8List.fromList(values),
    sizeBytes: values.length,
    expiresAt: expiresAt,
  );
}

Future<(CacheManager<Uint8List>, MemoryCache<Uint8List>, DiskCache)> _twoLayerManager() async {
  final dir = await Directory.systemTemp.createTemp('mc_mgr');
  addTearDown(() => dir.delete(recursive: true));

  final memory = MemoryCache<Uint8List>();
  final storage = DiskCache(directory: dir);
  final manager = CacheManager<Uint8List>(memory: memory, storage: storage);

  await manager.initialize();
  addTearDown(manager.dispose);

  return (manager, memory, storage);
}

void main() {
  final stale = DateTime(2020);

  group('CacheManager lifecycle', () {
    test('operations before initialization are refused', () async {
      final manager = CacheManager<int>(memory: MemoryCache<int>());

      expect(manager.initialized, isFalse);
      expect(manager.get(const CacheKey('k')), throwsStateError);
      expect(manager.put(const CacheKey('k'), 1), throwsStateError);
      expect(manager.remove(const CacheKey('k')), throwsStateError);
      expect(manager.clear(), throwsStateError);
      expect(manager.contains(const CacheKey('k')), throwsStateError);
      expect(manager.removeExpired(), throwsStateError);
      expect(manager.entries(), throwsStateError);
    });

    test('initialize is idempotent and opens the layers', () async {
      final manager = CacheManager<int>(memory: MemoryCache<int>());
      addTearDown(manager.dispose);

      await manager.initialize();
      await manager.initialize();

      expect(manager.initialized, isTrue);
      expect(manager.state.initialized, isTrue);
      expect(manager.size, 0);
    });

    test('a disposed manager refuses everything and is idempotent about it', () async {
      final manager = CacheManager<int>(memory: MemoryCache<int>());

      await manager.dispose();
      await manager.dispose();

      expect(manager.put(const CacheKey('k'), 1), throwsStateError);
      expect(manager.get(const CacheKey('k')), throwsStateError);
    });
  });

  group('CacheManager lookups', () {
    test('a memory hit serves the value and counts the hit', () async {
      final manager = CacheManager<int>(memory: MemoryCache<int>());
      addTearDown(manager.dispose);
      await manager.initialize();

      await manager.put(const CacheKey('k'), 42, sizeBytes: 4, metadata: {'m': 1});

      final result = await manager.get(const CacheKey('k'));

      expect(result, isA<CacheHit<int>>());
      expect(result.entry!.value, 42);
      expect(result.entry!.sizeBytes, 4);
      expect(result.entry!.metadata, {'m': 1});
      expect(manager.metrics.hits, 1);
      expect(manager.metrics.bytesRead, 4);
      expect(manager.metrics.misses, 0);
      expect(manager.size, 1);
      expect(manager.sizeBytes, 4);
    });

    test('a put stamps the ttl it was given', () async {
      final manager = CacheManager<int>(memory: MemoryCache<int>());
      addTearDown(manager.dispose);
      await manager.initialize();

      await manager.put(const CacheKey('k'), 1, ttl: const Duration(minutes: 10));

      final entry = (await manager.get(const CacheKey('k'))).entry!;

      expect(entry.hasExpiration, isTrue);
      expect(entry.expiresAt!.isAfter(DateTime.now().add(const Duration(minutes: 9))), isTrue);
    });

    test('a miss on both layers counts a miss', () async {
      final manager = CacheManager<int>(memory: MemoryCache<int>());
      addTearDown(manager.dispose);
      await manager.initialize();

      final result = await manager.get(const CacheKey('ghost'));

      expect(result.isMiss, isTrue);
      expect(result.entry, isNull);
      expect(manager.metrics.misses, 1);
      expect(manager.metrics.hits, 0);
    });

    test('a storage hit is promoted into memory for the next read', () async {
      final (manager, memory, disk) = await _twoLayerManager();

      // An entry only the disk layer holds — written by an earlier session.
      await disk.write(_byteEntry('k', [1, 2]));
      expect(await memory.contains(const CacheKey('k')), isFalse);

      final result = await manager.get(const CacheKey('k'));

      expect(result.isHit, isTrue);
      expect(result.entry!.value, Uint8List.fromList([1, 2]));
      expect(manager.metrics.hits, 1);
      expect(await memory.contains(const CacheKey('k')), isTrue); // promoted, not just served
    });

    test('an expired storage entry is reported as expired, not as a miss', () async {
      final manager = CacheManager<int>(memory: MemoryCache<int>());
      addTearDown(manager.dispose);
      await manager.initialize();

      await manager.put(const CacheKey('k'), 1, ttl: const Duration(seconds: -1));

      final result = await manager.get(const CacheKey('k'));

      expect(result.isExpired, isTrue);
      expect(result.entry, isNotNull);
      expect(manager.metrics.expirations, 1);
      expect(manager.metrics.misses, 0);
      expect(manager.metrics.hits, 0);
    });

    test('an expired memory entry is an expiration too, not a miss', () async {
      final manager = CacheManager<int>(memory: MemoryCache<int>());
      addTearDown(manager.dispose);
      await manager.initialize();

      await manager.putEntry(_intEntry('k', 1, expiresAt: stale));

      final result = await manager.get(const CacheKey('k'));

      expect(result.isExpired, isTrue);
      expect(manager.metrics.expirations, 1); // both layers speak the same language
      expect(manager.metrics.misses, 0);
    });

    test('contains is satisfied by any single layer', () async {
      final (manager, _, disk) = await _twoLayerManager();

      await disk.write(_byteEntry('disk-only', [1])); // memory never saw it

      expect(await manager.contains(const CacheKey('disk-only')), isTrue);
      expect(await manager.contains(const CacheKey('ghost')), isFalse);
    });
  });

  group('CacheManager mutations', () {
    test('remove takes a key out of every layer and counts once', () async {
      final (manager, _, _) = await _twoLayerManager();

      await manager.put(const CacheKey('k'), Uint8List.fromList([1]));

      expect(await manager.remove(const CacheKey('k')), isTrue);
      expect(await manager.remove(const CacheKey('k')), isFalse);
      expect(await manager.contains(const CacheKey('k')), isFalse);
      expect(manager.metrics.removals, 1); // one logical removal, however many layers it touched
      expect(manager.size, 0);
    });

    test('clear empties every layer', () async {
      final (manager, _, _) = await _twoLayerManager();

      await manager.put(const CacheKey('a'), Uint8List.fromList([1]));
      await manager.put(const CacheKey('b'), Uint8List.fromList([2]));

      await manager.clear();

      expect(manager.size, 0);
      expect(await manager.contains(const CacheKey('a')), isFalse);
      expect(await manager.entries(), isEmpty);
    });

    test('entries list both layers, memory-only managers list their own', () async {
      final (twoLayer, _, disk) = await _twoLayerManager();

      await disk.write(_byteEntry('disk-only', [1]));
      await twoLayer.put(const CacheKey('mem'), Uint8List.fromList([2]));

      final keys = (await twoLayer.entries()).map((entry) => entry.key.value).toSet();

      expect(keys, {'disk-only', 'mem'});

      final memoryOnly = CacheManager<int>(memory: MemoryCache<int>());
      addTearDown(memoryOnly.dispose);
      await memoryOnly.initialize();
      await memoryOnly.put(const CacheKey('k'), 1);

      expect((await memoryOnly.entries()).single.value, 1);
    });

    test('removeExpired sweeps both layers and counts what it took', () async {
      final (manager, memory, disk) = await _twoLayerManager();

      await memory.write(_byteEntry('mem-gone', [1], expiresAt: stale)); // memory-only stale entry
      await disk.write(_byteEntry('disk-gone', [2], expiresAt: stale)); // disk-only stale entry
      await manager.putEntry(_byteEntry('kept', [3])); // a live one, both layers

      final removed = await manager.removeExpired();

      expect(removed, 2);
      expect(manager.metrics.expirations, 2);
      expect(await manager.contains(const CacheKey('mem-gone')), isFalse);
      expect(await manager.contains(const CacheKey('disk-gone')), isFalse);
      expect(await manager.contains(const CacheKey('kept')), isTrue);
    });

    test('a memory-only purge counts its own expired entries too', () async {
      final manager = CacheManager<int>(memory: MemoryCache<int>());
      addTearDown(manager.dispose);
      await manager.initialize();

      await manager.putEntry(_intEntry('a', 1, expiresAt: stale));
      await manager.putEntry(_intEntry('b', 2, expiresAt: stale));
      await manager.putEntry(_intEntry('c', 3));

      final removed = await manager.removeExpired();

      expect(removed, 2); // the purge sees what the listing kept visible
      expect(manager.metrics.expirations, 2);
      expect(manager.size, 1);
      expect((await manager.get(const CacheKey('c'))).isHit, isTrue);
    });
  });

  group('CacheManager accounting', () {
    test('the size reads across both layers instead of the fastest one', () async {
      final (manager, _, disk) = await _twoLayerManager();

      await disk.write(_byteEntry('disk-only', [1, 2])); // bypass: the disk remembers, memory never saw it

      await manager.get(const CacheKey('never')); // a miss refreshes the accounting

      expect(manager.size, 1); // the disk-only entry is tracked too
      expect(manager.sizeBytes, 2);

      await manager.putEntry(_byteEntry('disk-only', [1, 2])); // now both layers hold it

      expect(manager.size, 1); // one entry across two layers, not two entries
    });

    test('writes that evict credit the eviction counter', () async {
      final manager = CacheManager<int>(memory: MemoryCache<int>(maxEntries: 1));
      addTearDown(manager.dispose);
      await manager.initialize();

      await manager.put(const CacheKey('a'), 1);
      await manager.put(const CacheKey('b'), 2);

      expect(manager.metrics.evictions, 1); // the write itself pushed 'a' out
      expect(manager.metrics.writes, 2);
      expect(manager.size, 1);
      expect((await manager.get(const CacheKey('b'))).entry!.value, 2);
    });
  });
}
