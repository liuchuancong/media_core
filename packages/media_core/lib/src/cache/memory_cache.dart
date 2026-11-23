import 'package:media_core/src/cache/cache_entry.dart';
import 'package:media_core/src/cache/cache_eviction.dart';
import 'package:media_core/src/cache/cache_key.dart';
import 'package:media_core/src/cache/cache_storage.dart';
import 'package:media_core_memory/media_core_memory.dart';

/// In-memory cache storage.
///
/// [MemoryCache] provides a fast process-local cache and uses an eviction
/// policy when configured limits are exceeded.
///
/// It does not persist data across process restarts.
final class MemoryCache<T> implements CacheStorage<T> {
  /// Creates a process-local cache bounded by [maxEntries] and [maxBytes].
  ///
  /// A zero limit means the corresponding dimension is unbounded. When no
  /// [eviction] policy is given, least-recently-used eviction is applied.
  MemoryCache({this.maxEntries = 0, this.maxBytes = 0, CacheEviction<T>? eviction})
    : eviction = eviction ?? LruCacheEviction<T>();

  /// Maximum number of entries kept before eviction runs; zero is unbounded.
  final int maxEntries;

  /// Maximum total size in bytes kept before eviction runs; zero is unbounded.
  final int maxBytes;

  /// Policy deciding which entries are removed when the limits are exceeded.
  final CacheEviction<T> eviction;

  final Map<CacheKey, CacheEntry<T>> _entries = <CacheKey, CacheEntry<T>>{};

  /// Entries dropped by the eviction policy so far.
  ///
  /// Eviction happens inside this layer, where the manager cannot see it, so
  /// the manager reads the delta of this counter across a write to credit its
  /// `metrics.evictions` — without it that counter would stay zero forever.
  int _evictedCount = 0;

  /// Total entries this cache has evicted over its lifetime.
  int get evictedCount => _evictedCount;

  /// Ledger of the entries held in memory.
  ///
  /// Unlike most modules this one reports measured bytes: [CacheEntry.sizeBytes]
  /// knows what it holds, so the cache is the one consumer whose report is a
  /// real number rather than an estimate.
  /// This instance's key in the shared account.
  late final String _memoryKey = memoryContributorKey(this);

  final MemoryAccount _memory = MediaCoreMemory.of(MemoryModule.cache);

  bool _initialized = false;
  bool _disposed = false;

  @override
  Future<void> initialize() async {
    _ensureNotDisposed();

    _initialized = true;
  }

  @override
  Future<CacheEntry<T>?> read(CacheKey key) async {
    _ensureReady();

    final entry = _entries[key];

    if (entry == null) {
      return null;
    }

    if (entry.isExpired) {
      // The stale entry is pruned here but still returned: the caller is the
      // one that classifies the lookup as expired, and a caller that reads
      // through this interface directly gets the same answer disk storage
      // gives. Returning null instead would misreport the lookup as a miss.
      _entries.remove(key);
      _reportMemory();

      return entry;
    }

    final touched = entry.touch();
    _entries[key] = touched;

    return touched;
  }

  @override
  Future<void> write(CacheEntry<T> entry) async {
    _ensureReady();

    _entries[entry.key] = entry;
    _evictIfNeeded();
    _reportMemory();
  }

  @override
  Future<bool> remove(CacheKey key) async {
    _ensureReady();

    final removed = _entries.remove(key) != null;
    _reportMemory();

    return removed;
  }

  @override
  Future<void> clear() async {
    _ensureReady();

    _entries.clear();
    _reportMemory();
  }

  @override
  Future<bool> contains(CacheKey key) async {
    _ensureReady();

    final entry = _entries[key];

    if (entry == null) {
      return false;
    }

    if (entry.isExpired) {
      _entries.remove(key);
      _reportMemory();

      return false;
    }

    return true;
  }

  @override
  Future<List<CacheEntry<T>>> entries() async {
    _ensureReady();

    // The contract is "all stored entries": listing is a read, not a purge.
    // Expired entries stay in the answer so the manager's removeExpired can
    // find and count them; pruning them here would hide them from that sweep
    // and drop them from the metrics as well.
    return List<CacheEntry<T>>.unmodifiable(_entries.values);
  }

  /// Removes entries selected by the configured eviction policy.
  List<CacheEntry<T>> evict() {
    _ensureReady();

    final current = _entries.values.toList(growable: false);

    final selected = eviction.select(current, maxEntries: maxEntries, maxBytes: maxBytes);

    for (final entry in selected) {
      _entries.remove(entry.key);
    }

    _evictedCount += selected.length;
    _reportMemory();

    return List<CacheEntry<T>>.unmodifiable(selected);
  }

  /// Number of entries currently held in memory.
  int get length => _entries.length;

  /// Total size in bytes of the entries currently held in memory.
  int get sizeBytes {
    return _entries.values.fold<int>(0, (total, entry) => total + entry.sizeBytes);
  }

  /// Reports the entries and their measured size.
  void _reportMemory() {
    _memory.report(
      _memoryKey,
      items: _entries.length,
      bytes: sizeBytes,
      note: '${_entries.length} entr(y|ies)${maxBytes == 0 ? '' : ', limit ${maxBytes ~/ 1024}KB'}',
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }

    _disposed = true;
    _entries.clear();
    _memory.withdraw(_memoryKey);
  }

  void _evictIfNeeded() {
    final current = _entries.values.toList(growable: false);

    final selected = eviction.select(current, maxEntries: maxEntries, maxBytes: maxBytes);

    for (final entry in selected) {
      _entries.remove(entry.key);
    }

    _evictedCount += selected.length;
  }

  void _ensureReady() {
    _ensureNotDisposed();

    if (!_initialized) {
      throw StateError('MemoryCache has not been initialized.');
    }
  }

  void _ensureNotDisposed() {
    if (_disposed) {
      throw StateError('MemoryCache has been disposed.');
    }
  }
}
