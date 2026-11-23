import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/concurrency/concurrency_limit.dart';

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('the cap is enforced and the queue drains in order', () async {
    final limit = ConcurrencyLimit(2);
    final gate = Completer<void>();
    var running = 0;
    var peak = 0;

    Future<void> hold() => limit.withPermit(() async {
      running++;
      if (running > peak) {
        peak = running;
      }
      await gate.future;
      running--;
    });

    final first = hold();
    final second = hold();
    await _settle();
    expect(limit.isFull, isTrue);
    expect(limit.hasCapacity, isFalse);

    final third = hold();
    await _settle();
    expect(limit.hasWaiters, isTrue); // the third is parked on the pool
    expect(limit.isIdle, isFalse);

    gate.complete();
    await Future.wait([first, second, third]);

    expect(peak, 2); // never more than the cap
    expect(limit.isIdle, isTrue);
    expect(limit.current, 0);
  });

  test('releasing a permit nobody holds is refused', () async {
    final limit = ConcurrencyLimit(1);

    expect(limit.release, throwsStateError);
  });

  test('a non-positive cap is rejected', () {
    expect(() => ConcurrencyLimit(0), throwsArgumentError);
    expect(() => ConcurrencyLimit(-3), throwsArgumentError);
  });

  test('a parked acquire keeps the limit alive for its container', () async {
    final limit = ConcurrencyLimit(1);
    final gate = Completer<void>();

    final first = limit.withPermit(() async {
      await gate.future;
    });
    await _settle();

    final second = limit.acquire(); // parked mid-handoff window counts too
    await _settle();
    expect(limit.hasWaiters, isTrue);
    expect(limit.isIdle, isFalse); // a container dropping it here would over-issue

    limit.release();
    await second; // the freed permit goes to the parked acquire
    gate.complete();
    await first;
  });
}
