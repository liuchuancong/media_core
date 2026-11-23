import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/adapter/select/player_adapter_registry.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/kernel/player_kernel.dart';
import 'package:media_core/src/models/pool/library.dart';
import 'package:media_core/src/models/source/player_source.dart';
import 'package:media_core/src/pool/alloc/player_pool_allocator.dart';
import 'package:media_core/src/pool/alloc/player_pool_recycler.dart';
import 'package:media_core/src/pool/alloc/pool_player_host.dart';
import 'package:media_core/src/pool/control/player_pool.dart';
import 'package:media_core/src/pool/control/player_pool_manager.dart';
import 'package:media_core/src/pool/model/player_pool_config.dart';
import 'package:media_core/src/source/types/source_format.dart';
import 'package:media_core/src/source/types/source_protocol.dart';
import 'package:media_core/src/testing/factory/test_player_factory.dart';
import 'package:media_core/src/testing/fake/fake_player_adapter.dart';
import 'package:media_core_memory/media_core_memory.dart';

/// The pool module's residual seams: the allocation/recycling helpers, the
/// manager's ledger and metrics arithmetic, the facade's memory reporting,
/// the config defaults, and the kernel-backed host wrappers. The orchestrator
/// above them is covered by `playback_pool_orchestrator_test.dart`.
void main() {
  group('PlayerPoolAllocator', () {
    test('allocation answers the first available player, or nothing', () {
      final allocator = PlayerPoolAllocator();

      expect(
        allocator.allocate(availablePlayers: [PlayerId('a'), PlayerId('b')], sessionId: SessionId('s1')),
        PlayerId('a'),
      );
      expect(allocator.allocate(availablePlayers: const [], sessionId: SessionId('s1')), isNull);
    });

    test('allocation is possible exactly when a player is listed', () {
      final allocator = PlayerPoolAllocator();

      expect(allocator.canAllocate([PlayerId('a')]), isTrue);
      expect(allocator.canAllocate(const []), isFalse);
    });

    test('the candidate picker answers the head of the list', () {
      final allocator = PlayerPoolAllocator();

      expect(allocator.selectCandidate([PlayerId('a'), PlayerId('b')]), PlayerId('a'));
      expect(allocator.selectCandidate(const <PlayerId>[]), isNull);
    });
  });

  group('PlayerPoolRecycler', () {
    test('an empty shelf or a spent budget recycles nothing', () {
      final recycler = PlayerPoolRecycler();

      expect(recycler.findCandidates(idlePlayers: const [], maxCount: 3), isEmpty);
      expect(recycler.findCandidates(idlePlayers: [PlayerId('a')], maxCount: 0), isEmpty);
      expect(recycler.findCandidates(idlePlayers: [PlayerId('a')], maxCount: -1), isEmpty);
    });

    test('the whole idle shelf comes back when it fits the budget, sealed', () {
      final recycler = PlayerPoolRecycler();
      final candidates = recycler.findCandidates(idlePlayers: [PlayerId('a'), PlayerId('b')], maxCount: 2);

      expect(candidates, <PlayerId>[PlayerId('a'), PlayerId('b')]);
      expect(() => candidates.add(PlayerId('c')), throwsUnsupportedError, reason: 'callers must not grow the answer');
    });

    test('an oversized shelf is trimmed to the budget head-first', () {
      final recycler = PlayerPoolRecycler();

      expect(
        recycler.findCandidates(idlePlayers: [PlayerId('a'), PlayerId('b'), PlayerId('c')], maxCount: 2),
        <PlayerId>[PlayerId('a'), PlayerId('b')],
      );
    });

    test('every idle player is recyclable and the picker answers the head', () {
      final recycler = PlayerPoolRecycler();

      expect(recycler.canRecycle(PlayerId('a')), isTrue);
      expect(recycler.selectCandidate([PlayerId('a'), PlayerId('b')]), PlayerId('a'));
      expect(recycler.selectCandidate(const <PlayerId>[]), isNull);
    });
  });

  group('PlayerPoolManager bookkeeping', () {
    test('the seed state answers nothing yet; the first publish speaks', () {
      final manager = PlayerPoolManager();
      addTearDown(manager.dispose);

      expect(manager.state.totalPlayers, 0);
      expect(manager.state.initialized, isFalse, reason: 'the seed is not a publish');
      expect(manager.state.isFull, isFalse);
    });

    test('adding players publishes and a repeat add does not grow the ledger', () async {
      final manager = PlayerPoolManager();
      addTearDown(manager.dispose);
      final states = <PlayerPoolState>[];
      final subscription = manager.states.listen(states.add);
      addTearDown(subscription.cancel);

      manager
        ..add(PlayerId('a'))
        ..add(PlayerId('a'));
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(manager.state.totalPlayers, 1);
      expect(states.last.totalPlayers, 1);
    });

    test('removing an unknown player answers no and touches no metrics', () {
      final manager = PlayerPoolManager();
      addTearDown(manager.dispose);

      expect(manager.remove(PlayerId('ghost')), isFalse);
      expect(manager.snapshot.metrics.destroyedCount, 0);
    });

    test('removing a busy player tears down its whole row', () async {
      final manager = PlayerPoolManager();
      addTearDown(manager.dispose);
      manager.add(PlayerId('a'));
      final allocated = manager.allocate(sessionId: SessionId('s1'));

      expect(manager.remove(allocated!), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(manager.state.totalPlayers, 0);
      expect(manager.state.activePlayers, 0);
      expect(manager.snapshot.metrics.destroyedCount, 1);
    });

    test('allocation books the session and empties the idle shelf', () async {
      final manager = PlayerPoolManager();
      addTearDown(manager.dispose);
      manager.add(PlayerId('a'));

      final allocated = manager.allocate(sessionId: SessionId('s1'));
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(allocated, PlayerId('a'));
      expect(manager.state.activePlayerIds, <PlayerId>[PlayerId('a')]);
      expect(manager.state.activeSessionIds, <SessionId>[SessionId('s1')]);
      expect(manager.state.idlePlayers, 0);
      expect(manager.snapshot.metrics.allocationCount, 1);
    });

    test('an allocation with nothing to hand out answers null and counts the failure', () {
      final manager = PlayerPoolManager();
      addTearDown(manager.dispose);
      manager.add(PlayerId('a'));

      expect(manager.allocate(sessionId: SessionId('s1')), PlayerId('a'));
      expect(manager.allocate(sessionId: SessionId('s2')), isNull);

      expect(manager.snapshot.metrics.allocationFailureCount, 1);
      expect(manager.snapshot.metrics.allocationCount, 1);
      expect(manager.state.activePlayers, 1, reason: 'a refused allocation changes no ledger');
    });

    test('allocation skips the players already spoken for', () {
      final manager = PlayerPoolManager();
      addTearDown(manager.dispose);
      manager
        ..add(PlayerId('a'))
        ..add(PlayerId('b'))
        ..reserve(PlayerId('a'), sessionId: SessionId('owner'));

      expect(manager.allocate(sessionId: SessionId('s1')), PlayerId('b'));
    });

    test('a reserve answers the ledger without an allocation entry', () {
      final manager = PlayerPoolManager();
      addTearDown(manager.dispose);

      expect(manager.reserve(PlayerId('ghost'), sessionId: SessionId('s1')), isFalse);

      manager.add(PlayerId('a'));
      expect(manager.reserve(PlayerId('a'), sessionId: SessionId('creator')), isTrue);
      expect(manager.state.activePlayerIds, <PlayerId>[PlayerId('a')]);
      expect(manager.snapshot.metrics.allocationCount, 0, reason: 'a reservation is not an allocation');
    });

    test('releasing an unallocated player counts the failure; a real one returns to idle', () async {
      final manager = PlayerPoolManager();
      addTearDown(manager.dispose);
      manager.add(PlayerId('a'));

      expect(manager.release(PlayerId('ghost')), isFalse);
      expect(manager.snapshot.metrics.recycleFailureCount, 1);

      final allocated = manager.allocate(sessionId: SessionId('s1'));
      expect(manager.release(allocated!), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(manager.state.idlePlayers, 1);
      expect(manager.state.activeSessionIds, isEmpty);
      expect(manager.snapshot.metrics.recycleCount, 1);
    });

    test('the average rides the total over the count and survives a later failure', () {
      final manager = PlayerPoolManager();
      addTearDown(manager.dispose);
      manager
        ..add(PlayerId('a'))
        ..add(PlayerId('b'))
        ..allocate(sessionId: SessionId('s1'))
        ..allocate(sessionId: SessionId('s2'));
      final settled = manager.snapshot.metrics.averageAllocationTime;

      expect(settled, isNotNull);
      expect(manager.snapshot.metrics.peakCount, 2);

      manager
        ..remove(PlayerId('a'))
        ..remove(PlayerId('b'));
      expect(manager.allocate(sessionId: SessionId('s3')), isNull);

      expect(
        manager.snapshot.metrics.averageAllocationTime,
        settled,
        reason: 'a failed allocation must not clear the average',
      );
      expect(manager.snapshot.metrics.peakCount, 2, reason: 'the peak outlives the players');
    });

    test('the pool is full at the cap and never full when the cap is zero', () async {
      final capped = PlayerPoolManager(config: const PlayerPoolConfig(maxPlayers: 2));
      addTearDown(capped.dispose);
      capped.add(PlayerId('a'));

      await Future<void>.delayed(const Duration(milliseconds: 1));
      expect(capped.state.isFull, isFalse);

      capped.add(PlayerId('b'));
      await Future<void>.delayed(const Duration(milliseconds: 1));
      expect(capped.state.isFull, isTrue);

      final unlimited = PlayerPoolManager();
      addTearDown(unlimited.dispose);
      unlimited
        ..add(PlayerId('a'))
        ..add(PlayerId('b'))
        ..add(PlayerId('c'));
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(unlimited.state.isFull, isFalse);
    });

    test('a late subscriber lands on the latest state; dispose seals the stream', () async {
      final manager = PlayerPoolManager()
        ..add(PlayerId('a'))
        ..add(PlayerId('b'));

      final lateStates = <PlayerPoolState>[];
      final subscription = manager.states.listen(lateStates.add);

      await Future<void>.delayed(const Duration(milliseconds: 1));
      expect(lateStates.single.totalPlayers, 2, reason: 'the latest value is what a newcomer reads');
      await subscription.cancel();

      await manager.dispose();

      // A subject replays its cached value even after close, then the stream
      // ends — one state, then done.
      final afterClose = <Object?>[];
      final closing = manager.states.listen(afterClose.add, onDone: () => afterClose.add(null));
      await Future<void>.delayed(const Duration(milliseconds: 1));
      await closing.cancel();

      expect(afterClose, hasLength(2));
      expect(afterClose.first, isA<PlayerPoolState>());
      expect(afterClose.last, isNull, reason: 'the closed stream still terminates');
    });
  });

  group('PlayerPool facade and its memory ledger', () {
    test('the facade allocates, releases and re-allocates through one ledger', () {
      final pool = PlayerPool();
      addTearDown(pool.dispose);
      pool
        ..add(PlayerId('a'))
        ..add(PlayerId('b'));

      final first = pool.allocate(sessionId: SessionId('s1'));
      expect(first, PlayerId('a'));
      expect(pool.release(first!), isTrue);
      expect(
        pool.allocate(sessionId: SessionId('s2')),
        PlayerId('a'),
        reason: 'the returned player is back in circulation',
      );
      expect(pool.release(PlayerId('ghost')), isFalse);
    });

    test('a creator-reserved player is not handed out by the facade', () {
      final pool = PlayerPool();
      addTearDown(pool.dispose);
      pool
        ..add(PlayerId('a'))
        ..add(PlayerId('b'));

      expect(pool.reserve(PlayerId('a'), sessionId: SessionId('creator')), isTrue);
      expect(pool.allocate(sessionId: SessionId('s1')), PlayerId('b'));
      // Both players are spoken for now — the creator-held one by reserve,
      // the other by the allocation above — so the recycle shelf is bare.
      expect(pool.recycleCandidates(maxCount: 5), isEmpty);
    });

    test('the recycle shelf answers idle players head-first within the budget', () {
      final pool = PlayerPool();
      addTearDown(pool.dispose);
      pool
        ..add(PlayerId('a'))
        ..add(PlayerId('b'))
        ..add(PlayerId('c'));

      expect(pool.recycleCandidates(maxCount: 2), <PlayerId>[PlayerId('a'), PlayerId('b')]);
    });

    test('the pool reports its decoder ledger and withdraws it on dispose', () async {
      final pool = PlayerPool();
      addTearDown(pool.dispose);
      final account = MediaCoreMemory.account(MemoryModule.pool)!;

      final before = account.snapshot();
      pool
        ..add(PlayerId('a'))
        ..add(PlayerId('b'));
      final stocked = account.snapshot();

      // Deltas, not absolutes: the pool account is process-global and other
      // tests may hold contributors in it.
      expect(stocked.items - before.items, 2);
      expect(stocked.bytes - before.bytes, 2 * MemoryEstimates.videoStream720p);

      await pool.dispose();
      final emptied = account.snapshot();
      expect(emptied.items - before.items, 0);
    });
  });

  group('PlayerPoolConfig', () {
    test('the defaults describe a lazy one-spare pool', () {
      const config = PlayerPoolConfig();

      expect(config.maxPlayers, 0, reason: 'zero is unlimited');
      expect(config.initialSize, 0);
      expect(config.lazyCreate, isTrue);
      expect(config.enableRecycle, isTrue);
      expect(config.idleTimeout, isNull);
      expect(config.keepWarm, isFalse);
      expect(config.warmSize, 0, reason: 'zero is unbounded');
      expect(config.maxActivePlayers, 1);
      expect(config.preloadCount, 1, reason: 'one neighbour on each side');
      expect(config.playVisibilityThreshold, 0.6);
      expect(config.pauseVisibilityThreshold, 0.4);
      expect(config.preloadTimeout, isNull);
      expect(config.reuseIdlePlayers, isTrue);
    });

    test('a copy swaps one field and keeps the rest; equal configs are equal', () {
      const config = PlayerPoolConfig(warmSize: 2, keepWarm: true);

      final edited = config.copyWith(maxPlayers: 5);

      expect(edited.maxPlayers, 5);
      expect(edited.warmSize, 2);
      expect(edited.keepWarm, isTrue);
      expect(config.maxPlayers, 0, reason: 'the original is untouched');
      expect(config, const PlayerPoolConfig(warmSize: 2, keepWarm: true));
      expect(config, isNot(const PlayerPoolConfig(warmSize: 3, keepWarm: true)));
    });
  });

  group('KernelPoolPlayerHandle and KernelPoolPlayerHost', () {
    test('a released player comes back from acquire; a disposed one leaves the pool', () async {
      final kernel = PlayerKernel()
        ..registerBackend(
          PlayerAdapterRegistration(
            id: 'fake',
            factory: TestPlayerFactory.fakeAdapterFactory(),
            capabilities: const FakePlayerAdapterBehavior().capabilities,
          ),
        );
      addTearDown(kernel.dispose);

      final created = await kernel.create(
        source: PlayerSource.of(
          id: SourceId('reusable'),
          uri: Uri.parse('https://example.com/reusable.mp4'),
          protocol: SourceProtocol.https,
          format: SourceFormat.mp4,
        ),
      );
      final handle = KernelPoolPlayerHandle(created);

      expect(handle.id, created.id.value);
      expect(handle.isDisposed, isFalse);

      final host = KernelPoolPlayerHost(kernel);
      await host.release(handle);

      final again = await host.acquire();
      expect(again.id, created.id.value, reason: 'release hands the player back for reuse, not for disposal');

      await host.disposeHandle(again);
      expect(again.isDisposed, isTrue);

      final fresh = await host.acquire();
      expect(fresh.id, isNot(created.id.value), reason: 'the disposed player left the pool');
      await host.disposeHandle(fresh);
    });
  });
}
