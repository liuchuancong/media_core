import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/concurrency/exclusive_task.dart';

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('tasks chain strictly in arrival order', () async {
    final task = ExclusiveTask();
    final gate = Completer<void>();
    final order = <String>[];

    final first = task.run(() async {
      order.add('a');
      await gate.future;
      order.add('a-done');
    });
    await _settle();
    expect(task.running, isTrue);

    final second = task.run(() async => order.add('b'));
    await _settle();
    expect(order, ['a']); // the second waits on the first

    gate.complete();
    await Future.wait([first, second]);

    expect(order, ['a', 'a-done', 'b']);
    expect(task.running, isFalse);
  });

  test('wait spans the whole chain, not just the newest task', () async {
    final task = ExclusiveTask();
    final gate = Completer<void>();

    final runner = task.run(() async {
      await gate.future;
    });
    final tail = task.run(() async {});
    final waiting = task.wait();
    await _settle();

    gate.complete();
    await Future.wait([runner, tail, waiting]); // returns when the whole chain finished
  });

  test('reset frees the door without cancelling the runner', () async {
    final task = ExclusiveTask();
    final gate = Completer<void>();
    final events = <String>[];

    final runner = task.run(() async {
      await gate.future;
      events.add('old done');
    });
    await _settle();

    task.reset();

    await task.run(() async => events.add('new ran')); // starts beside the old one
    expect(events, contains('new ran'));

    gate.complete();
    await runner;
    expect(events, ['new ran', 'old done']); // the old task still finished
  });

  test('keyed queues are independent and cleaned when idle', () async {
    final tasks = KeyedExclusiveTask<String>();
    final gate = Completer<void>();
    final started = <String>[];

    final a = tasks.run('a', () async {
      started.add('a');
      await gate.future;
    });
    final b = tasks.run('b', () async {
      started.add('b');
      await gate.future;
    });
    await _settle();
    expect(started, ['a', 'b']); // different keys run in parallel
    expect(tasks.length, 2);

    gate.complete();
    await Future.wait([a, b]);

    tasks.cleanup();
    expect(tasks.length, 0);
  });
}
