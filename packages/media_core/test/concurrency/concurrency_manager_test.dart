import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/concurrency/concurrency_key.dart';
import 'package:media_core/src/concurrency/concurrency_manager.dart';

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('the four families', () {
    test('withLock serializes one key and leaves others free', () async {
      final manager = ConcurrencyManager();
      final gateA = Completer<void>();
      final gateB = Completer<void>();
      final started = <String>[];

      final a1 = manager.withLock('a', () async {
        started.add('a1');
        await gateA.future;
      });
      final a2 = manager.withLock('a', () async => started.add('a2'));
      final b1 = manager.withLock('b', () async {
        started.add('b1');
        await gateB.future;
      });
      await _settle();
      expect(started, ['a1', 'b1']); // b never waited for a

      gateA.complete();
      gateB.complete();
      await Future.wait([a1, a2, b1]);
      expect(started, ['a1', 'b1', 'a2']);
    });

    test('executeSerial keeps a key FIFO', () async {
      final manager = ConcurrencyManager();
      final order = <int>[];

      await Future.wait([
        manager.executeSerial('k', () async => order.add(1)),
        manager.executeSerial('k', () async => order.add(2)),
        manager.executeSerial('k', () async => order.add(3)),
      ]);

      expect(order, [1, 2, 3]);
    });

    test('withMutex excludes and withLimit caps', () async {
      final manager = ConcurrencyManager();
      final gate = Completer<void>();
      var concurrent = 0;
      var peak = 0;

      final mutexOrder = <String>[];
      final first = manager.withMutex('state', () async {
        mutexOrder.add('a');
        await gate.future;
        mutexOrder.add('a-done');
      });
      await _settle();
      final second = manager.withMutex('state', () async => mutexOrder.add('b'));
      await _settle();
      expect(mutexOrder, ['a']);

      final holds = [
        for (var i = 0; i < 3; i++)
          manager.withLimit('net', 2, () async {
            concurrent++;
            if (concurrent > peak) {
              peak = concurrent;
            }
            await Future<void>.delayed(Duration.zero);
            concurrent--;
          }),
      ];
      await Future.wait(holds);
      expect(peak, 2); // the cap held even with three contenders

      gate.complete();
      await Future.wait([first, second]);
      expect(mutexOrder, ['a', 'a-done', 'b']);
    });
  });

  group('cleanup discipline', () {
    test('a lock with a queued waiter survives cleanup', () async {
      final manager = ConcurrencyManager();
      final gate = Completer<void>();

      final first = manager.withLock('k', () async {
        await gate.future;
      });
      await _settle();
      final second = manager.withLock('k', () async {});
      await _settle();

      final held = manager.getLock('k');
      manager.cleanup();

      expect(manager.getLock('k'), same(held)); // dropping it here would race the waiter

      gate.complete();
      await Future.wait([first, second]);

      manager.cleanup();
      expect(manager.getLock('k'), isNull); // truly idle now
    });

    test('a mutex with a queued waiter survives cleanup', () async {
      final manager = ConcurrencyManager();
      final gate = Completer<void>();

      final first = manager.withMutex('k', () async {
        await gate.future;
      });
      await _settle();
      final second = manager.withMutex('k', () async {});
      await _settle();

      final held = manager.getMutex('k');
      manager.cleanup();

      expect(manager.getMutex('k'), same(held));

      gate.complete();
      await Future.wait([first, second]);

      manager.cleanup();
      expect(manager.getMutex('k'), isNull);
    });

    test('a limit with a parked acquire survives cleanup', () async {
      final manager = ConcurrencyManager();
      final gate = Completer<void>();

      final first = manager.withLimit('k', 1, () async {
        await gate.future;
      });
      await _settle();
      final second = manager.withLimit('k', 1, () async {});
      await _settle();

      final held = manager.getLimit('k');
      manager.cleanup();

      expect(manager.getLimit('k'), same(held)); // the parked permit must not be orphaned

      gate.complete();
      await Future.wait([first, second]);

      manager.cleanup();
      expect(manager.getLimit('k'), isNull);
    });

    test('a serial executor still running survives cleanup', () async {
      final manager = ConcurrencyManager();
      final gate = Completer<void>();

      final first = manager.executeSerial('k', () async {
        await gate.future;
      });
      await _settle();
      unawaited(manager.executeSerial('k', () async {}));
      await _settle();

      manager.cleanup();
      expect(manager.getExecutor('k'), isNotNull);

      gate.complete();
      await first;
    });
  });

  group('the ledger', () {
    test('the first caller fixes a limit and later calls keep it', () async {
      final manager = ConcurrencyManager();

      await manager.withLimit('net', 2, () async {});
      expect(manager.getLimit('net')!.maxConcurrent, 2);

      await manager.withLimit('net', 5, () async {});
      expect(manager.getLimit('net')!.maxConcurrent, 2); // the bucket stands; the argument is read once
    });

    test('clear empties every family and the counters agree', () async {
      final manager = ConcurrencyManager();

      await manager.withLock('l', () async {});
      await manager.withMutex('m', () async {});
      await manager.withLimit('c', 1, () async {});
      await manager.executeSerial('s', () async {});
      expect(manager.resourceCount, 4);

      manager.clear();

      expect(manager.isEmpty, isTrue);
    });
  });

  group('ConcurrencyKey', () {
    test('equal keys share a bucket, and the value reads scope:name', () {
      const key = ConcurrencyKey(scope: 'decoder', name: 'hw');
      const twin = ConcurrencyKey(scope: 'decoder', name: 'hw');
      const other = ConcurrencyKey(scope: 'decoder', name: 'sw');

      expect(key.value, 'decoder:hw');
      expect(key, twin);
      expect(key.hashCode, twin.hashCode);
      expect(key, isNot(other));
      expect(key.hasScope('decoder'), isTrue);
      expect(key.hasScope('network'), isFalse);

      // The pair works as a map key: one entry for both spellings.
      final buckets = <ConcurrencyKey, int>{key: 1};
      buckets[twin] = 2;
      expect(buckets, hasLength(1));
      expect(buckets[key], 2);
    });
  });
}
