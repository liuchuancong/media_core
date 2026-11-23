import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/concurrency/semaphore.dart';

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('permits are capped and handed to waiters in line order', () async {
    final semaphore = AsyncSemaphore(1);
    final order = <int>[];

    await semaphore.acquire();
    expect(semaphore.available, 0);
    expect(semaphore.activeCount, 1);

    final waiters = <Future<void>>[
      for (var i = 0; i < 3; i++)
        () async {
          await semaphore.acquire();
          order.add(i);
          semaphore.release();
        }(),
    ];
    await _settle();
    expect(semaphore.waitingCount, 3);

    semaphore.release();
    await Future.wait(waiters);
    // Each waiter releases the next one the moment it enters, so the whole
    // line cascades in microtasks — and the order it printed is the FIFO proof.
    expect(order, [0, 1, 2]);
    expect(semaphore.available, 1); // every handoff transferred the permit
  });

  test('a release beyond the maximum is silently dropped', () async {
    final semaphore = AsyncSemaphore(2)
      ..release()
      ..release()
      ..release();

    expect(semaphore.available, 2); // never issued past the cap
  });

  test('clearWaiters rejects the line and leaves the balance intact', () async {
    final semaphore = AsyncSemaphore(1);

    await semaphore.acquire();
    final waiter = semaphore.acquire();
    await _settle();

    semaphore.clearWaiters();
    await expectLater(waiter, throwsStateError);

    expect(semaphore.available, 0); // the holder keeps its permit
    expect(semaphore.waitingCount, 0);

    semaphore.release();
    expect(semaphore.available, 1); // the count balances again
  });

  test('a non-positive capacity is rejected', () {
    // The guard is an assert: loud in debug, compiled out in release.
    expect(() => AsyncSemaphore(0), throwsA(isA<AssertionError>()));
    expect(() => AsyncSemaphore(-1), throwsA(isA<AssertionError>()));
  });
}
