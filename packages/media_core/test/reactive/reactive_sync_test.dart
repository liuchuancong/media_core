import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/reactive/library.dart';

void main() {
  group('StreamGate', () {
    test('next hands out fresh generations and invalidate matches it', () {
      final gate = StreamGate();

      final first = gate.next();
      final second = gate.next();

      expect(second, first + 1);
      expect(gate.isCurrent(first), isFalse);
      expect(gate.isCurrent(second), isTrue);
      expect(gate.invalidate(), second + 1);
    });

    test('run refuses a disposed gate and stays silent for a live one', () async {
      final gate = StreamGate();

      expect(await gate.run(() async => 'live'), 'live');

      gate.dispose();

      final dead = await gate.run(() async => 'dead');

      expect(dead, isNull);
      expect(gate.isDisposed, isTrue);
      expect(gate.isAlive, isFalse);
    });

    test('latest answers only while its generation is current', () async {
      final gate = StreamGate();

      final stale = gate.latest(() async {
        gate.next(); // a newer operation starts mid-flight
        return 'stale';
      });

      expect(await stale, isNull);

      final fresh = gate.latest(() async => 'fresh');

      expect(await fresh, 'fresh');
    });

    test('latest rethrows while current and swallows when stale', () async {
      final gate = StreamGate();

      await expectLater(gate.latest(() async => throw StateError('boom')), throwsStateError);

      final stale = gate.latest(() async {
        gate.next();
        throw StateError('stale boom');
      });

      expect(await stale, isNull); // stale failure never reaches the caller
    });

    test('latestVoid reports currency instead of the value', () async {
      final gate = StreamGate();

      expect(await gate.latestVoid(() async {}), isTrue);

      final stale = gate.latestVoid(() async {
        gate.next();
      });

      expect(await stale, isFalse);
    });

    test('begin and canContinue drive multi-stage operations', () async {
      final gate = StreamGate();

      final operation = gate.begin();
      expect(gate.canContinue(operation), isTrue);

      gate.begin(); // a newer operation replaces it

      expect(gate.canContinue(operation), isFalse);
    });

    test('dispose is idempotent and silences next', () {
      final gate = StreamGate();
      final generation = gate.generation;

      gate
        ..dispose()
        ..dispose();

      // dispose bumps once to invalidate; next() then answers the current
      // generation quietly instead of advancing past it.
      expect(gate.next(), gate.generation);
      expect(gate.isCurrent(generation), isFalse);
    });
  });

  group('StreamSingleFlight', () {
    test('concurrent callers of one key share a single execution', () async {
      final gate = StreamSingleFlight<String>();

      var runs = 0;
      Future<String> action() async {
        runs++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return 'result';
      }

      final a = gate.run('url', action);
      final b = gate.run('url', action);

      expect(identical(a, b), isTrue); // the very same future

      expect(await a, 'result');
      expect(await b, 'result');
      expect(runs, 1);
      expect(gate.isRunning('url'), isFalse); // done and deregistered
    });

    test('different keys run independently', () async {
      final gate = StreamSingleFlight<int>();

      final results = await Future.wait([gate.run('a', () async => 1), gate.run('b', () async => 2)]);

      expect(results, [1, 2]);
      expect(gate.length, 0);
    });

    test('a failed run deregisters the key and reports to its caller', () async {
      final gate = StreamSingleFlight<int>();

      await expectLater(gate.run('x', () async => throw StateError('boom')), throwsStateError);

      expect(gate.isRunning('x'), isFalse);

      final retry = gate.run('x', () async => 9);

      expect(await retry, 9); // the key is reusable after the failure
    });

    test('forget detaches the caller from a still-running operation', () async {
      final gate = StreamSingleFlight<int>();
      final gate2 = Completer<int>();

      final running = gate.run('k', () => gate2.future);

      gate.forget('k');

      expect(gate.isRunning('k'), isFalse);

      gate2.complete(1);

      expect(await running, 1); // the operation itself was never cancelled

      await gate.run('k', () async => 2); // the key is free again
    });

    test('clear detaches every running operation', () async {
      final gate = StreamSingleFlight<int>();
      final hold = Completer<int>();

      final running = gate.run('a', () => hold.future);
      unawaited(gate.run('b', () => hold.future));

      gate.clear();

      expect(gate.length, 0);

      hold.complete(7);

      expect(await running, 7);
    });
  });

  group('StreamConcurrencyLimiter', () {
    test('at most maxConcurrent actions run at once', () async {
      final limiter = StreamConcurrencyLimiter(2);
      final gate = Completer<void>();

      var running = 0;
      var peak = 0;

      Future<int> work() async {
        running++;
        peak = running > peak ? running : peak;
        await gate.future;
        running--;
        return 1;
      }

      final futures = [limiter.run(work), limiter.run(work), limiter.run(work), limiter.run(work)];

      await Future<void>.delayed(Duration.zero);

      expect(limiter.activeCount, 2);
      expect(limiter.queuedCount, 2);
      expect(peak, 2); // never above the limit

      gate.complete();

      expect(await Future.wait(futures), [1, 1, 1, 1]);
      expect(limiter.activeCount, 0);
    });

    test('the queue drains in FIFO order', () async {
      final limiter = StreamConcurrencyLimiter(1);
      final order = <String>[];

      final gate = Completer<void>();
      final first = limiter.run(() async {
        order.add('first');
        await gate.future;
        return 1;
      });
      final second = limiter.run(() async {
        order.add('second');
        return 2;
      });
      final third = limiter.run(() async {
        order.add('third');
        return 3;
      });

      await Future<void>.delayed(Duration.zero);
      gate.complete();

      expect(await first, 1);
      expect(await second, 2);
      expect(await third, 3);
      expect(order, ['first', 'second', 'third']);
    });

    test('a full queue refuses new work with a StateError', () async {
      final limiter = StreamConcurrencyLimiter(1, queueLimit: 1);
      final gate = Completer<void>();

      unawaited(limiter.run(() => gate.future)); // running
      final queued = limiter.run(() async => 2); // the single queue slot

      await expectLater(limiter.run(() async => 3), throwsStateError); // queue full

      gate.complete();

      expect(await queued, 2);
    });

    test('clearQueue fails pending work and leaves runners alone', () async {
      final limiter = StreamConcurrencyLimiter(1);
      final gate = Completer<void>();

      final running = limiter.run(() async {
        await gate.future;
        return 'ran';
      });
      final pending = limiter.run(() async => 'queued');

      limiter.clearQueue();

      await expectLater(pending, throwsStateError);

      gate.complete();

      expect(await running, 'ran'); // the in-flight action finished untouched
    });

    test('the constructor refuses a non-positive limit', () {
      expect(() => StreamConcurrencyLimiter(0), throwsA(isA<AssertionError>()));
    });
  });

  group('StreamScheduler', () {
    test('once fires after the delay and leaves the ledger', () {
      fakeAsync((async) {
        final scheduler = StreamScheduler();
        final ran = <String>[];

        scheduler.once(const Duration(milliseconds: 100), () => ran.add('fired'));

        expect(scheduler.timerCount, 1);

        async.elapse(const Duration(milliseconds: 100));

        expect(ran, ['fired']);
        expect(scheduler.timerCount, 0);
      });
    });

    test('once refuses a disposed scheduler', () async {
      final scheduler = StreamScheduler()
        ..dispose()
        ..dispose(); // idempotent

      expect(scheduler.isDisposed, isTrue);
      expect(() => scheduler.once(const Duration(milliseconds: 1), () {}), throwsStateError);
      expect(() => scheduler.periodic(const Duration(milliseconds: 1), () async {}), throwsStateError);
    });

    test('periodic skips overlapping ticks instead of queueing them', () {
      fakeAsync((async) {
        final scheduler = StreamScheduler();
        final gate = Completer<void>();
        var executions = 0;

        final task = scheduler.periodic(const Duration(milliseconds: 50), () async {
          executions++;
          await gate.future; // first callback hangs for a while
        });

        async.elapse(const Duration(milliseconds: 200));

        expect(executions, 1); // ticks during the slow callback were skipped
        expect(task.isRunning, isTrue);
        expect(task.executionCount, 0); // not counted until the callback lands

        gate.complete();
        // Advance just past the hung callback's landing, not a full interval:
        // a full interval would fire a fresh tick that, with the gate now
        // done, starts and lands immediately too — executionCount 2 there is
        // correct, not a skip failure.
        async.elapse(const Duration(milliseconds: 1));

        expect(task.executionCount, 1);
        expect(task.isRunning, isFalse);

        task.cancel();

        expect(task.isCancelled, isTrue);
        expect(scheduler.timerCount, 0); // unregistered through onCancel
      });
    });

    test('cancelAll and cancel stop scheduled work', () {
      fakeAsync((async) {
        final scheduler = StreamScheduler();
        final ran = <String>[];

        final a = scheduler.once(const Duration(milliseconds: 50), () => ran.add('a'));
        scheduler
          ..once(const Duration(milliseconds: 50), () => ran.add('b'))
          ..cancel(a); // one of two
        async.elapse(const Duration(milliseconds: 60));

        expect(ran, ['b']);

        scheduler
          ..once(const Duration(milliseconds: 50), () => ran.add('c'))
          ..cancelAll();
        async.elapse(const Duration(milliseconds: 60));

        expect(ran, ['b']);
      });
    });

    test('dispose stops everything', () {
      fakeAsync((async) {
        final scheduler = StreamScheduler();
        final ran = <String>[];

        scheduler
          ..once(const Duration(milliseconds: 50), () => ran.add('x'))
          ..dispose();

        async.elapse(const Duration(milliseconds: 100));

        expect(ran, isEmpty);
      });
    });
  });

  group('KeyedStreamScheduler', () {
    test('rescheduling a key replaces the pending task', () {
      fakeAsync((async) {
        final scheduler = KeyedStreamScheduler();
        final ran = <String>[];

        scheduler.schedule('epg', const Duration(milliseconds: 100), () => ran.add('old'));
        async.elapse(const Duration(milliseconds: 50));
        scheduler.schedule('epg', const Duration(milliseconds: 100), () => ran.add('new'));

        expect(scheduler.isScheduled('epg'), isTrue);
        expect(scheduler.length, 1);

        async.elapse(const Duration(milliseconds: 120));

        expect(ran, ['new']); // the old timer was cancelled at reschedule
      });
    });

    test('keys are independent', () {
      fakeAsync((async) {
        final scheduler = KeyedStreamScheduler();
        final ran = <String>[];

        scheduler
          ..schedule('epg', const Duration(milliseconds: 50), () => ran.add('epg'))
          ..schedule('iptv', const Duration(milliseconds: 100), () => ran.add('iptv'));

        async.elapse(const Duration(milliseconds: 60));
        scheduler.cancel('iptv');
        async.elapse(const Duration(milliseconds: 100));

        expect(ran, ['epg']);
      });
    });

    test('schedule after dispose is quiet', () {
      fakeAsync((async) {
        final scheduler = KeyedStreamScheduler();
        final ran = <String>[];

        scheduler
          ..schedule('epg', const Duration(milliseconds: 50), () => ran.add('x'))
          ..dispose()
          ..schedule('epg', const Duration(milliseconds: 50), () => ran.add('late')); // ignored
        async.elapse(const Duration(milliseconds: 100));

        expect(ran, isEmpty); // dispose cancelled the first, dispose ignored the second
      });
    });
  });

  group('StreamQueue', () {
    test('tasks run strictly in submission order', () async {
      final queue = StreamQueue<String>();
      final order = <String>[];

      final gate = Completer<void>();
      final first = queue.add(() async {
        order.add('first-start');
        await gate.future;
        order.add('first-end');
        return '1';
      });
      final second = queue.add(() async {
        order.add('second');
        return '2';
      });

      await Future<void>.delayed(Duration.zero);
      expect(order, ['first-start']); // the second task has not started

      gate.complete();

      expect(await first, '1');
      expect(await second, '2');
      expect(order, ['first-start', 'first-end', 'second']);
      expect(queue.isIdle, isTrue);
    });

    test('idle completes when the backlog drains', () async {
      final queue = StreamQueue<String>();

      await queue.idle; // already idle: immediate

      final gate = Completer<void>();
      unawaited(queue.add(() => gate.future));

      final drained = queue.idle;

      await Future<void>.delayed(Duration.zero);
      var drainedDone = false;
      unawaited(drained.then((_) => drainedDone = true));

      await Future<void>.delayed(Duration.zero);
      expect(drainedDone, isFalse); // still working

      gate.complete();
      await drained;

      expect(drainedDone, isTrue);
    });

    test('a failed task reports to its caller and lets the queue continue', () async {
      final queue = StreamQueue<String>();

      final failing = queue.add(() async => throw StateError('boom'));
      final next = queue.add(() async => 'after');

      await expectLater(failing, throwsStateError);
      expect(await next, 'after');
    });

    test('clear discards pending work and keeps the runner', () async {
      final queue = StreamQueue<String>();
      final gate = Completer<void>();

      final running = queue.add(() async {
        await gate.future;
        return 'ran';
      });
      final pending = queue.add(() async => 'dropped');

      queue.clear();

      await expectLater(pending, throwsStateError);

      gate.complete();

      expect(await running, 'ran');
    });

    test('dispose refuses new tasks, finishes the runner, drops the rest', () async {
      final queue = StreamQueue<String>();
      final gate = Completer<void>();

      final running = queue.add(() async {
        await gate.future;
        return 'ran';
      });
      final pending = queue.add(() async => 'dropped');

      queue
        ..dispose()
        ..dispose(); // idempotent

      await expectLater(pending, throwsStateError);
      await expectLater(queue.add(() async => 'late'), throwsStateError);

      gate.complete();

      expect(await running, 'ran'); // the runner was allowed to finish
    });

    test('the counters track running and pending separately', () async {
      final queue = StreamQueue<String>();
      final gate = Completer<void>();

      unawaited(queue.add(() => gate.future));
      unawaited(queue.add(() async => 'b')); // plain statements, cascade sections won't silence unawaited_futures

      await Future<void>.delayed(Duration.zero);

      expect(queue.isRunning, isTrue);
      expect(queue.length, 2); // running + pending
      expect(queue.pendingCount, 1);

      gate.complete();
      await queue.wait();

      expect(queue.length, 0);
    });

    test('StreamTaskQueue wraps the same behaviour for fire-and-forget work', () async {
      final queue = StreamTaskQueue();
      final ran = <int>[];

      queue
        ..schedule(() async => ran.add(1))
        ..schedule(() async => ran.add(2));

      await queue.wait();

      expect(ran, [1, 2]);
      expect(queue.isIdle, isTrue);
    });
  });

  group('StreamMutex', () {
    test('run serializes operations', () async {
      final mutex = StreamMutex();
      final order = <String>[];

      final gate = Completer<void>();
      final first = mutex.run(() async {
        order.add('first-start');
        await gate.future;
        order.add('first-end');
      });
      final second = mutex.run(() async {
        order.add('second');
      });

      await Future<void>.delayed(Duration.zero);
      expect(order, ['first-start']);
      expect(mutex.isLocked, isTrue);

      gate.complete();

      await first;
      await second;

      expect(order, ['first-start', 'first-end', 'second']);
      expect(mutex.isLocked, isFalse);
      expect(mutex.pendingCount, 0);
    });

    test('a failing holder releases the lock to the next waiter', () async {
      final mutex = StreamMutex();

      final failing = mutex.run(() async => throw StateError('boom'));
      final next = mutex.run(() async => 'after');

      await expectLater(failing, throwsStateError);
      expect(await next, 'after');
    });

    test('tryRun wins only when the mutex is free', () async {
      final mutex = StreamMutex();
      final gate = Completer<void>();

      final held = mutex.run(() => gate.future);

      expect(await mutex.tryRun(() async => 'busy'), isNull); // locked: null

      gate.complete();
      await held;

      expect(await mutex.tryRun(() async => 'free'), 'free');
    });

    test('wait resolves after the current holder finishes', () async {
      final mutex = StreamMutex();
      final gate = Completer<void>();

      unawaited(mutex.run(() => gate.future));

      final waiting = mutex.wait();

      await Future<void>.delayed(Duration.zero);
      var done = false;
      unawaited(waiting.then((_) => done = true));

      await Future<void>.delayed(Duration.zero);
      expect(done, isFalse);

      gate.complete();
      await waiting;

      expect(done, isTrue);
    });

    test('dispose rejects new runs and queued runs', () async {
      final mutex = StreamMutex();
      final gate = Completer<void>();

      final held = mutex.run(() => gate.future);
      // Let the holder pass its pre-action checkpoint so its action is
      // genuinely running before dispose lands — only a started run is
      // allowed to finish a disposed mutex.
      await Future<void>.delayed(Duration.zero);

      final queued = mutex.run(() async => 'queued');

      mutex
        ..dispose()
        ..dispose(); // idempotent

      await expectLater(mutex.run(() async => 'late'), throwsStateError);

      gate.complete();
      await held; // the started holder finishes regardless
      await expectLater(queued, throwsStateError); // queued behind a disposed mutex fails fast
    });

    test('dispose fails fast a run whose action never started', () async {
      final mutex = StreamMutex();
      final gate = Completer<void>();

      final accepted = mutex.run(() => gate.future);

      mutex.dispose();

      // The run was accepted, but its action never began, so dispose fails
      // it fast instead of executing new work on a disposed mutex.
      await expectLater(accepted, throwsStateError);
    });
  });

  group('KeyedStreamMutex serialization', () {
    test('same key serializes, different keys run in parallel', () async {
      final mutex = KeyedStreamMutex();
      final order = <String>[];
      final gate = Completer<void>();

      final a1 = mutex.run('a', () async {
        order.add('a1');
        await gate.future;
        order.add('a1-end');
      });
      final a2 = mutex.run('a', () async => order.add('a2'));
      final b = mutex.run('b', () async => order.add('b'));

      await Future<void>.delayed(Duration.zero);

      expect(order, ['a1', 'b']); // b did not wait behind a1

      gate.complete();

      await a1;
      await a2;
      await b;

      expect(order, ['a1', 'b', 'a1-end', 'a2']);
    });

    test('the per-key entry is dropped once the key goes idle', () async {
      final mutex = KeyedStreamMutex();

      await mutex.run('a', () async {});

      expect(mutex.length, 0); // the idle key was cleaned up
    });

    test('wait answers immediately for an unknown key', () async {
      final mutex = KeyedStreamMutex();

      await mutex.wait('ghost'); // immediate for an unknown key
    });

    test('dispose rejects further runs', () async {
      final mutex = KeyedStreamMutex()
        ..dispose()
        ..dispose(); // idempotent

      await expectLater(mutex.run('a', () async => 1), throwsStateError);
    });
  });

  group('StreamCache', () {
    test('set and get round-trip, remove and clear empty it', () {
      final cache = StreamCache<String>()..set('k', 'v');

      expect(cache.get('k'), 'v');
      expect(cache.containsKey('k'), isTrue);
      expect(cache.length, 1);

      expect(cache.remove('k'), 'v');
      expect(cache.get('k'), isNull);
      expect(cache.remove('ghost'), isNull);

      cache
        ..set('a', '1')
        ..set('b', '2')
        ..clear();

      expect(cache.length, 0);
    });

    test('expired entries answer null and clean themselves up', () async {
      // The cache reads the clock package, which fakeAsync does not drive:
      // a movable fake clock advances time by hand instead.
      var now = DateTime(2026);

      await withClock(Clock(() => now), () async {
        final cache = StreamCache<String>()..set('k', 'v', ttl: const Duration(milliseconds: 50));

        expect(cache.get('k'), 'v');

        now = now.add(const Duration(milliseconds: 60));

        expect(cache.get('k'), isNull);
        expect(cache.containsKey('k'), isFalse);
        expect(cache.length, 0); // the expired row was dropped on read
      });
    });

    test('defaultTtl applies when set omits one', () async {
      var now = DateTime(2026);

      await withClock(Clock(() => now), () async {
        final cache = StreamCache<String>(defaultTtl: const Duration(milliseconds: 50))
          ..set('defaulted', 'v')
          ..set('fallback', 'v2', ttl: null); // null is the omitted form: it inherits the default

        now = now.add(const Duration(milliseconds: 60));

        expect(cache.get('defaulted'), isNull);
        expect(cache.get('fallback'), isNull); // ttl: null falls back to defaultTtl
      });
    });

    test('a negative ttl removes the entry instead of storing it', () {
      final cache = StreamCache<String>()
        ..set('k', 'v')
        ..set('k', 'v2', ttl: const Duration(milliseconds: -1));

      expect(cache.get('k'), isNull); // negative ttl is a removal
    });

    test('getOrSet loads once and caches the answer', () async {
      final cache = StreamCache<String>();
      var loads = 0;

      Future<String> loader() async {
        loads++;
        return 'loaded';
      }

      expect(await cache.getOrSet('k', loader), 'loaded');
      expect(await cache.getOrSet('k', loader), 'loaded');

      expect(loads, 1); // the second read hit the cache
    });

    test('a failing loader propagates and caches nothing', () async {
      final cache = StreamCache<String>();

      await expectLater(cache.getOrSet('k', () async => throw StateError('boom')), throwsStateError);

      expect(cache.containsKey('k'), isFalse);
    });

    test('getOrSet with ttl stamps the fresh entry', () async {
      var now = DateTime(2026);

      await withClock(Clock(() => now), () async {
        final cache = StreamCache<String>();

        await cache.getOrSet('k', () async => 'v', ttl: const Duration(milliseconds: 50));

        expect(cache.get('k'), 'v');

        now = now.add(const Duration(milliseconds: 60));

        expect(cache.get('k'), isNull);
      });
    });

    test('keys, values and toMap sweep expired rows first', () async {
      var now = DateTime(2026);

      await withClock(Clock(() => now), () async {
        final cache = StreamCache<String>()
          ..set('live', 'v')
          ..set('dead', 'v2', ttl: const Duration(milliseconds: 10));

        now = now.add(const Duration(milliseconds: 20));

        expect(cache.keys, ['live']);
        expect(cache.values, ['v']);
        expect(cache.toMap(), {'live': 'v'});
      });
    });

    test('dispose aliases clear', () {
      final cache = StreamCache<String>()
        ..set('k', 'v')
        ..dispose();

      expect(cache.length, 0);
    });

    test('a zero ttl expires on the next read', () {
      var now = DateTime(2026);

      withClock(Clock(() => now), () {
        final cache = StreamCache<String>()..set('k', 'v', ttl: Duration.zero);

        // isAfter is strict: a read at the stamp instant itself survives.
        expect(cache.get('k'), 'v');

        now = now.add(const Duration(microseconds: 1));

        expect(cache.get('k'), isNull); // any strictly later read is expired
      });
    });
  });
}
