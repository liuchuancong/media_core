import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/concurrency/mutex.dart';

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('Mutex', () {
    test('protect serializes critical sections and reports its waiters', () async {
      final mutex = Mutex();
      final gate = Completer<void>();
      final order = <String>[];

      final first = mutex.protect(() async {
        order.add('a');
        await gate.future;
        order.add('a-done');
      });
      await _settle();
      expect(mutex.locked, isTrue);
      expect(mutex.waiterCount, 0);

      final second = mutex.protect(() async => order.add('b'));
      await _settle();
      expect(mutex.waiterCount, 1);
      expect(mutex.isIdle, isFalse); // the waiter counts even while the handoff is open

      gate.complete();
      await Future.wait([first, second]);

      expect(order, ['a', 'a-done', 'b']);
      expect(mutex.isIdle, isTrue);
    });

    test('manual acquire and release work, and a stray release is ignored', () async {
      final mutex = Mutex();

      await mutex.acquire();
      expect(mutex.locked, isTrue);

      mutex.release();
      expect(mutex.locked, isFalse);

      mutex.release(); // nobody holds it: silently ignored
      expect(mutex.locked, isFalse);
    });

    test('protectSync returns the value and refuses a second entry', () async {
      final mutex = Mutex();

      expect(mutex.protectSync(() => 42), 42);
      expect(mutex.locked, isFalse);

      await mutex.acquire();
      expect(() => mutex.protectSync(() => 7), throwsStateError);
      mutex.release();
    });
  });

  group('KeyedMutex', () {
    test('a queued waiter keeps the entry alive, and the last interest drops it', () async {
      final keyed = KeyedMutex<String>();
      final gate = Completer<void>();
      final order = <String>[];

      final first = keyed.protect('epg', () async {
        order.add('a');
        await gate.future;
        order.add('a-done');
      });
      await _settle();

      final second = keyed.protect('epg', () async => order.add('b'));
      await _settle();
      expect(keyed.length, 1); // a waiter still relies on this exact mutex

      gate.complete();
      await Future.wait([first, second]);
      expect(order, ['a', 'a-done', 'b']); // serialized, never a second mutex racing it
      expect(keyed.length, 0); // the last interested operation dropped the entry
    });

    test('cleanup only drops mutexes nobody holds or awaits', () async {
      final keyed = KeyedMutex<String>();

      await keyed.protect('cold', () async {});

      keyed.cleanup();
      expect(keyed.length, 0); // idle: dropped

      final gate = Completer<void>();
      final held = keyed.protect('hot', () async {
        await gate.future;
      });
      await _settle();
      keyed.cleanup();
      expect(keyed.length, 1); // held: kept

      gate.complete();
      await held;
    });
  });

  group('ReentrantMutex', () {
    test('a nested protect reuses the held lock and counts the depth', () async {
      final mutex = ReentrantMutex();
      final depths = <int>[];

      await mutex.protect(() async {
        depths.add(mutex.depth);
        await mutex.protect(() async {
          depths.add(mutex.depth);
        });
        depths.add(mutex.depth);
      });

      expect(depths, [1, 2, 1]);
      expect(mutex.locked, isFalse);
      expect(mutex.depth, 0);
    });

    test('the ownership marker lives exactly as long as the protect scope', () async {
      final mutex = ReentrantMutex();
      final inside = <bool>[];

      await mutex.protect(() async {
        inside.add(mutex.isOwnedByCurrentZone);
      });
      inside.add(mutex.isOwnedByCurrentZone);

      expect(inside, [true, false]);
    });

    test('a closure that escapes its scope cannot keep re-entering the lock', () async {
      final mutex = ReentrantMutex();
      late Future<void> Function() escape;

      await mutex.protect(() async {
        escape = () async {
          // Runs after the outer scope finished; reusing the revoked marker
          // would deadlock a fresh acquisition forever.
          await mutex.protect(() async {});
        };
      });

      await escape();
      expect(mutex.locked, isFalse);
    });

    test('manual acquire and release stay strictly exclusive', () async {
      final mutex = ReentrantMutex();
      final gate = Completer<void>();
      final order = <String>[];

      final first = Future<void>(() async {
        await mutex.acquire();
        order.add('a');
        await gate.future;
        mutex.release();
      });
      await _settle();

      final second = Future<void>(() async {
        await mutex.acquire();
        order.add('b');
        mutex.release();
      });
      await _settle();
      expect(order, ['a']); // no zone marker: plain exclusion, no nesting

      gate.complete();
      await Future.wait([first, second]);
      expect(order, ['a', 'b']);
      expect(mutex.depth, 0);
    });
  });
}
