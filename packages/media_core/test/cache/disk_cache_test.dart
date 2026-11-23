import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/cache/cache_entry.dart';
import 'package:media_core/src/cache/cache_key.dart';
import 'package:media_core/src/cache/disk_cache.dart';

Uint8List _bytes(List<int> values) => Uint8List.fromList(values);

CacheEntry<Uint8List> _entry(
  String key,
  List<int> values, {
  DateTime? accessedAt,
  DateTime? expiresAt,
  int? sizeBytes,
}) {
  return CacheEntry<Uint8List>(
    key: CacheKey(key),
    value: _bytes(values),
    accessedAt: accessedAt,
    sizeBytes: sizeBytes ?? values.length,
    expiresAt: expiresAt,
  );
}

Future<DiskCache> _cache(Directory dir) async {
  final cache = DiskCache(directory: dir);
  await cache.initialize();
  addTearDown(cache.dispose);

  return cache;
}

/// Reads the raw JSON of a stored entry file without going through the cache.
Map<String, dynamic> _rawFile(DiskCache cache, String key) {
  final file = File('${cache.directory.path}${Platform.pathSeparator}${Uri.encodeComponent(key)}.json');

  return Map<String, dynamic>.from(jsonDecode(file.readAsStringSync()) as Map);
}

void main() {
  final touched = DateTime(2026);
  final stale = DateTime(2020);

  group('DiskCache lifecycle', () {
    test('initialize creates the directory and is idempotent', () async {
      final dir = await Directory.systemTemp.createTemp('mc_disk');
      addTearDown(() => dir.delete(recursive: true));

      expect(dir.existsSync(), isTrue); // createTemp made it already, but the cache keeps its own promise

      final fresh = Directory('${dir.path}${Platform.pathSeparator}nested');
      final cache = DiskCache(directory: fresh);
      await cache.initialize();
      await cache.initialize();

      expect(fresh.existsSync(), isTrue); // created recursively, twice is fine

      await cache.dispose();
    });

    test('a disposed cache refuses everything and is idempotent about it', () async {
      final dir = await Directory.systemTemp.createTemp('mc_disk');
      addTearDown(() => dir.delete(recursive: true));

      final cache = DiskCache(directory: dir);
      await cache.initialize();

      await cache.dispose();
      await cache.dispose();

      expect(cache.read(const CacheKey('k')), throwsStateError);
      expect(cache.write(_entry('k', [1])), throwsStateError);
      expect(cache.remove(const CacheKey('k')), throwsStateError);
      expect(cache.clear(), throwsStateError);
      expect(cache.contains(const CacheKey('k')), throwsStateError);
      expect(cache.entries(), throwsStateError);
    });
  });

  group('DiskCache entries', () {
    test('a written entry round-trips through its file', () async {
      final dir = await Directory.systemTemp.createTemp('mc_disk');
      addTearDown(() => dir.delete(recursive: true));

      final cache = await _cache(dir);

      await cache.write(_entry('k', [1, 2, 3], sizeBytes: 3));

      final entry = await cache.read(const CacheKey('k'));

      expect(entry!.value, _bytes([1, 2, 3]));
      expect(entry.sizeBytes, 3);
      expect(await cache.contains(const CacheKey('k')), isTrue);
    });

    test('an explicit sizeBytes survives the round-trip instead of the byte length', () async {
      final dir = await Directory.systemTemp.createTemp('mc_disk');
      addTearDown(() => dir.delete(recursive: true));

      final cache = await _cache(dir);

      await cache.write(_entry('k', [1], sizeBytes: 999));

      expect((await cache.read(const CacheKey('k')))!.sizeBytes, 999); // the stored number wins
    });

    test('a read touches the entry and rewrites its stamp on disk', () async {
      final dir = await Directory.systemTemp.createTemp('mc_disk');
      addTearDown(() => dir.delete(recursive: true));

      final cache = await _cache(dir);
      await cache.write(_entry('k', [1], accessedAt: touched));

      final entry = await cache.read(const CacheKey('k'));

      expect(entry!.accessedAt.isAfter(touched), isTrue);
      expect(_rawFile(cache, 'k')['accessedAt'], isNot(touched.toIso8601String())); // the file was rewritten
    });

    test('an expired read deletes the file but hands back the stale entry', () async {
      final dir = await Directory.systemTemp.createTemp('mc_disk');
      addTearDown(() => dir.delete(recursive: true));

      final cache = await _cache(dir);
      await cache.write(_entry('k', [1], expiresAt: stale));

      final entry = await cache.read(const CacheKey('k'));

      expect(entry, isNotNull); // the caller classifies the lookup
      expect(entry!.isExpired, isTrue);

      final file = File('${dir.path}${Platform.pathSeparator}${Uri.encodeComponent('k')}.json');
      expect(file.existsSync(), isFalse); // the stale file did not linger
      expect(await cache.contains(const CacheKey('k')), isFalse);
    });

    test('contains decodes without touching, and expired is not "exists"', () async {
      final dir = await Directory.systemTemp.createTemp('mc_disk');
      addTearDown(() => dir.delete(recursive: true));

      final cache = await _cache(dir);
      await cache.write(_entry('live', [1], accessedAt: touched));
      await cache.write(_entry('stale', [2], accessedAt: touched, expiresAt: stale));

      expect(await cache.contains(const CacheKey('live')), isTrue);
      expect(_rawFile(cache, 'live')['accessedAt'], touched.toIso8601String()); // a check did not rewrite it

      expect(await cache.contains(const CacheKey('stale')), isFalse); // expired is no longer there
    });

    test('entries list everything stored without rewriting any of it', () async {
      final dir = await Directory.systemTemp.createTemp('mc_disk');
      addTearDown(() => dir.delete(recursive: true));

      final cache = await _cache(dir);
      await cache.write(_entry('a', [1], accessedAt: touched));
      await cache.write(_entry('b', [2], accessedAt: touched, expiresAt: stale));

      final listed = await cache.entries();

      expect(listed, hasLength(2)); // expired included: the purge sweep decides, not the listing
      expect(listed.where((entry) => entry.isExpired).length, 1);
      expect(_rawFile(cache, 'a')['accessedAt'], touched.toIso8601String()); // untouched by the listing
      expect(_rawFile(cache, 'b')['accessedAt'], touched.toIso8601String());
    });

    test('a corrupt file is dropped on read and skipped on listing', () async {
      final dir = await Directory.systemTemp.createTemp('mc_disk');
      addTearDown(() => dir.delete(recursive: true));

      final cache = await _cache(dir);

      final broken = File('${dir.path}${Platform.pathSeparator}broken.json');
      await broken.writeAsString('{not json at all');
      final notAnObject = File('${dir.path}${Platform.pathSeparator}bare.json');
      await notAnObject.writeAsString('"just a string"');

      expect(await cache.read(const CacheKey('broken')), isNull);
      expect(broken.existsSync(), isFalse); // the undecodable file did not linger

      await cache.write(_entry('good', [1]));
      final listed = await cache.entries();

      expect(listed, hasLength(1)); // the corrupt siblings were skipped, not fatal
      expect(listed.single.key, const CacheKey('good'));
      expect(notAnObject.existsSync(), isTrue); // listing itself deletes nothing
    });

    test('keys round-trip through their file-name encoding', () async {
      final dir = await Directory.systemTemp.createTemp('mc_disk');
      addTearDown(() => dir.delete(recursive: true));

      final cache = await _cache(dir);
      const key = CacheKey('/room/1:Alpha x 中');

      await cache.write(_entry(key.value, [7]));

      final entry = await cache.read(key);

      expect(entry!.key, key);
      expect(entry.value, _bytes([7]));

      expect(await cache.remove(key), isTrue);
      expect(await cache.contains(key), isFalse);
    });

    test('remove takes exactly its own file and clear empties the directory', () async {
      final dir = await Directory.systemTemp.createTemp('mc_disk');
      addTearDown(() => dir.delete(recursive: true));

      final cache = await _cache(dir);
      await cache.write(_entry('a', [1]));
      await cache.write(_entry('b', [2]));

      expect(await cache.remove(const CacheKey('a')), isTrue);
      expect(await cache.remove(const CacheKey('a')), isFalse); // nothing left to take
      expect(await cache.contains(const CacheKey('b')), isTrue);

      await cache.clear();

      expect(await cache.entries(), isEmpty);
      expect(dir.existsSync(), isTrue); // the directory survives its contents

      await cache.write(_entry('c', [3])); // and stays usable
      expect((await cache.read(const CacheKey('c')))!.value, _bytes([3]));
    });
  });
}
