import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/concurrency/serial_executor.dart';

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('SerialExecutor', () {
    test('tasks run one at a time, in insertion order', () async {
      final executor = SerialExecutor();
      final gate = Completer<void>();
      final order = <String>[];

      final first = executor.execute(() async {
        order.add('a');
        await gate.future;
        order.add('a-done');
      });
      await _settle();
      expect(executor.running, isTrue);
      expect(executor.pendingCount, 0);

      final second = executor.execute(() async => order.add('b'));
      final third = executor.execute(() async => order.add('c'));
      await _settle();
      expect(executor.pendingCount, 2); // enqueueing never blocks on the head

      gate.complete();
      await Future.wait([first, second, third]);

      expect(order, ['a', 'a-done', 'b', 'c']);
      expect(executor.running, isFalse);
    });

    test('a failing task reports to its own caller and the queue survives', () async {
      final executor = SerialExecutor();

      await expectLater(executor.execute(() async => throw StateError('boom')), throwsStateError);

      final value = await executor.execute(() async => 'still alive');
      expect(value, 'still alive');
    });

    test('clear rejects the queued tasks and spares the running one', () async {
      final executor = SerialExecutor();
      final gate = Completer<void>();
      final done = <String>[];

      final running = executor.execute(() async {
        await gate.future;
        done.add('kept');
      });
      final queued = executor.execute(() async => done.add('dropped-1'));
      final queuedToo = executor.execute(() async => done.add('dropped-2'));
      await _settle();

      executor.clear();

      await expectLater(queued, throwsStateError);
      await expectLater(queuedToo, throwsStateError);

      gate.complete();
      await running;
      expect(done, ['kept']); // the running task was never cancelled

      await executor.execute(() async => done.add('fresh'));
      expect(done, ['kept', 'fresh']); // the queue works again
    });

    test('drain waits for the whole queue', () async {
      final executor = SerialExecutor();
      final finished = <int>[];

      final done = [for (var i = 0; i < 3; i++) executor.execute(() async => finished.add(i))];

      await Future.wait(done);
      await executor.drain();

      expect(finished, [0, 1, 2]);
    });
  });

  group('KeyedSerialExecutor', () {
    test('different keys run in parallel, the same key waits its turn', () async {
      final keyed = KeyedSerialExecutor<String>();
      final gateA = Completer<void>();
      final gateB = Completer<void>();
      final started = <String>[];

      final a = keyed.execute('a', () async {
        started.add('a');
        await gateA.future;
      });
      final b = keyed.execute('b', () async {
        started.add('b');
        await gateB.future;
      });
      await _settle();
      expect(started, ['a', 'b']); // independent queues, truly parallel
      expect(keyed.length, 2);

      final order = <int>[];
      final first = keyed.execute('a', () async => order.add(1));
      final second = keyed.execute('a', () async => order.add(2));
      await _settle();
      expect(order, isEmpty); // both queue behind the still-running head

      gateA.complete();
      await a;
      await first;
      await second;
      expect(order, [1, 2]);

      gateB.complete();
      await b;
      expect(keyed.length, 0); // idle queues are dropped behind the callers
    });
  });
}
