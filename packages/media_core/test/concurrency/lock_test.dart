import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/concurrency/lock.dart';

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('synchronized serializes critical sections', () async {
    final lock = AsyncLock();
    final gate = Completer<void>();
    final order = <String>[];

    final first = lock.synchronized(() async {
      order.add('a');
      await gate.future;
      order.add('a-done');
    });
    await _settle();
    expect(lock.locked, isTrue);

    final second = lock.synchronized(() async => order.add('b'));
    await _settle();
    expect(lock.waiterCount, 1);

    gate.complete();
    await Future.wait([first, second]);

    expect(order, ['a', 'a-done', 'b']);
    expect(lock.isIdle, isTrue);
  });

  test('a release without a holder is ignored', () async {
    final lock = AsyncLock()
      ..release() // nobody holds it
      ..release(); // and a second stray is equally harmless

    expect(lock.locked, isFalse);
    expect(lock.isIdle, isTrue);
  });

  test('a queued waiter keeps the keyed entry alive', () async {
    final locks = KeyedAsyncLock<String>();
    final gate = Completer<void>();
    final order = <String>[];

    final first = locks.synchronized('player-1', () async {
      order.add('a');
      await gate.future;
      order.add('a-done');
    });
    await _settle();

    final second = locks.synchronized('player-1', () async => order.add('b'));
    await _settle();
    expect(locks.length, 1); // the waiter still relies on this exact lock

    gate.complete();
    await Future.wait([first, second]);
    expect(order, ['a', 'a-done', 'b']);
    expect(locks.length, 0);
  });

  test('cleanup drops only the locks nobody holds or awaits', () async {
    final locks = KeyedAsyncLock<String>();

    await locks.synchronized('cold', () async {});
    locks.cleanup();
    expect(locks.length, 0);

    final gate = Completer<void>();
    final held = locks.synchronized('hot', () async {
      await gate.future;
    });
    await _settle();
    locks.cleanup();
    expect(locks.length, 1);

    gate.complete();
    await held;
  });
}
