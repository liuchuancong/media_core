import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/util/library.dart';

void main() {
  group('RetryUtils.run', () {
    test('a first-try success never retries', () async {
      var calls = 0;

      final result = await RetryUtils.run(() async {
        calls++;
        return 'ok';
      });

      expect(result, 'ok');
      expect(calls, 1);
    });

    test('a failing action burns every attempt and rethrows the last error', () async {
      var calls = 0;

      await expectLater(
        RetryUtils.run(() async {
          calls++;
          throw StateError('boom $calls');
        }),
        throwsA(predicate((e) => e.toString().contains('boom 3'))),
      );

      expect(calls, 3);
    });

    test('zero attempts is a construction error', () {
      expect(RetryUtils.run(() async => 'x', maxAttempts: 0), throwsArgumentError);
    });

    test('the predicate can stop the ladder early', () async {
      var calls = 0;

      await expectLater(
        RetryUtils.run(
          () async {
            calls++;
            throw StateError('no');
          },
          maxAttempts: 5,
          shouldRetry: (_, _, attempt) => attempt < 2,
        ),
        throwsA(isA<StateError>()),
      );

      expect(calls, 2); // second failure is the last word
    });

    test('always and never answer their names', () {
      expect(RetryUtils.always(StateError('x'), StackTrace.empty, 1), isTrue);
      expect(RetryUtils.never(StateError('x'), StackTrace.empty, 1), isFalse);
    });

    test('until and on build the predicates they describe', () {
      final untilTwo = RetryUtils.until(2);

      expect(untilTwo(StateError('x'), StackTrace.empty, 1), isTrue);
      expect(untilTwo(StateError('x'), StackTrace.empty, 2), isFalse);

      final onState = RetryUtils.on<StateError>();

      expect(onState(StateError('x'), StackTrace.empty, 1), isTrue);
      expect(onState(const FormatException('x'), StackTrace.empty, 1), isFalse);
    });
  });

  group('RetryUtils.exponential', () {
    test('backoff waits its geometric share between attempts', () {
      fakeAsync((async) {
        var calls = 0;
        final stamps = <Duration>[];
        Object? outcome;

        unawaited(
          RetryUtils.exponential<String>(
            () async {
              stamps.add(clock.now().difference(DateTime(2026)));
              calls++;
              if (calls < 3) {
                throw StateError('not yet');
              }
              return 'ok';
            },
            initialDelay: const Duration(milliseconds: 10),
            maxDelay: const Duration(milliseconds: 15),
          ).then<Object?>((value) => outcome = value, onError: (Object error) => outcome = error),
        );

        async.elapse(const Duration(milliseconds: 100));

        expect(calls, 3);
        expect(outcome, 'ok');
        // The dead-parameter history means these gaps are the contract: the
        // first wait is the initial delay, the second is clamped at maxDelay.
        expect(stamps[1] - stamps[0] >= const Duration(milliseconds: 10), isTrue);
        expect(stamps[2] - stamps[1] >= const Duration(milliseconds: 15), isTrue);
      });
    });

    test('every attempt fails and the last error surfaces', () {
      fakeAsync((async) {
        Object? outcome;

        // <Object?> lets both handlers answer the same type; a typed then
        // rejects the error handler that answers nothing.
        unawaited(
          RetryUtils.exponential<String>(
            () async => throw StateError('still bad'),
            maxAttempts: 2,
            initialDelay: const Duration(milliseconds: 1),
          ).then<Object?>((value) => outcome = value, onError: (Object error) => outcome = error),
        );

        async.elapse(const Duration(milliseconds: 50));

        expect(outcome, isA<StateError>());
      });
    });

    test('construction rows refuse nonsense', () {
      expect(RetryUtils.exponential(() async => 'x', maxAttempts: 0), throwsArgumentError);
      expect(RetryUtils.exponential(() async => 'x', multiplier: 0), throwsArgumentError);
    });
  });

  group('RetryUtils.backoff', () {
    test('the geometric curve doubles from the base', () {
      expect(
        RetryUtils.backoff(1, base: const Duration(milliseconds: 100), jitter: false),
        const Duration(milliseconds: 100),
      );
      expect(
        RetryUtils.backoff(2, base: const Duration(milliseconds: 100), jitter: false),
        const Duration(milliseconds: 200),
      );
      expect(
        RetryUtils.backoff(3, base: const Duration(milliseconds: 100), jitter: false),
        const Duration(milliseconds: 400),
      );
    });

    test('the cap holds even far up the curve', () {
      expect(
        RetryUtils.backoff(10, base: const Duration(milliseconds: 100), max: const Duration(seconds: 1), jitter: false),
        const Duration(seconds: 1),
      );
    });

    test('jitter stays inside the cap', () {
      // Far up the curve the jittered value always exceeds max, so the
      // post-jitter cap pins the answer at exactly max.
      for (var i = 0; i < 32; i++) {
        expect(
          RetryUtils.backoff(8, base: const Duration(milliseconds: 100), max: const Duration(seconds: 1)),
          const Duration(seconds: 1),
        );
      }

      // Mid-curve, jitter lands between the clean value and clean + half.
      for (var i = 0; i < 32; i++) {
        final value = RetryUtils.backoff(2, base: const Duration(milliseconds: 100), max: const Duration(seconds: 1));

        expect(value >= const Duration(milliseconds: 200), isTrue);
        expect(value <= const Duration(milliseconds: 300), isTrue);
      }
    });
  });

  group('FutureUtils', () {
    test('tryExecute answers null on failure and calls onError', () async {
      final errors = <Object>[];

      expect(await FutureUtils.tryExecute(() async => 'fine'), 'fine');
      expect(
        await FutureUtils.tryExecute(() async => throw StateError('x'), onError: (error, _) => errors.add(error)),
        isNull,
      );
      expect(errors, hasLength(1));
    });

    test('sequence runs in order, parallel runs together', () async {
      final order = <int>[];

      final sequential = await FutureUtils.sequence([
        () async {
          order.add(1);
          return 'a';
        },
        () async {
          order.add(2);
          return 'b';
        },
      ]);

      expect(sequential, ['a', 'b']);
      expect(order, [1, 2]);

      final parallel = await FutureUtils.parallel([() async => 'x', () async => 'y']);

      expect(parallel, ['x', 'y']);
    });

    test('firstSuccess answers the first pass and the last error when all fail', () async {
      final result = await FutureUtils.firstSuccess([() async => throw StateError('first'), () async => 'second']);

      expect(result, 'second');

      await expectLater(
        FutureUtils.firstSuccess([() async => throw ArgumentError('a'), () async => throw StateError('b')]),
        throwsA(isA<StateError>()), // the last error is the one that surfaces
      );
    });

    test('firstSuccess on an empty list says so', () {
      expect(FutureUtils.firstSuccess<int>([]), throwsStateError);
    });

    test('catchError answers null — it never builds a Result', () async {
      expect(await FutureUtils.catchError(() async => 42), 42);
      expect(await FutureUtils.catchError<int>(() async => throw StateError('x')), isNull);
    });

    test('memoize runs the action once and shares the future', () async {
      var calls = 0;
      final memoized = FutureUtils.memoize(() async => ++calls);

      final first = memoized();
      final second = memoized();

      expect(await first, 1);
      expect(await second, 1); // shared future, not a second run
      expect(calls, 1);
    });

    test('succeeds and fails read the same future both ways', () async {
      final good = Future<int>.value(1);
      final bad = Future<int>.error(StateError('x'));

      // All four listeners attach before the first await: a failing future
      // with no listener yet would detonate as an unhandled zone error.
      final goodSucceeds = FutureUtils.succeeds(good);
      final goodFails = FutureUtils.fails(good);
      final badSucceeds = FutureUtils.succeeds(bad);
      final badFails = FutureUtils.fails(bad);

      expect(await goodSucceeds, isTrue);
      expect(await goodFails, isFalse);
      expect(await badSucceeds, isFalse);
      expect(await badFails, isTrue);
    });

    test('fireAndForget swallows the error', () async {
      var ran = false;

      FutureUtils.fireAndForget(() async {
        ran = true;
        throw StateError('quiet');
      });

      await Future<void>.delayed(Duration.zero);

      expect(ran, isTrue);
    });
  });

  group('DisposeUtils', () {
    test('cancel, close and closeSink forgive null', () async {
      await DisposeUtils.cancel(null);
      await DisposeUtils.close(null);
      await DisposeUtils.closeSink(null);
      DisposeUtils.cancelTimer(null);
    });

    test('close closes an open controller once', () async {
      final controller = StreamController<int>();

      await DisposeUtils.close(controller);

      expect(controller.isClosed, isTrue);
      await DisposeUtils.close(controller); // idempotent
    });

    test('cancelAll cancels every subscription', () async {
      final controller = StreamController<int>.broadcast();
      final first = controller.stream.listen((_) {});
      final second = controller.stream.listen((_) {});

      await DisposeUtils.cancelAll([first, second, null]);

      expect(controller.hasListener, isFalse); // every listener is gone

      await first.cancel(); // idempotent: the lint's bookkeeping matches the test's
      await second.cancel();
    });

    test('disposeAll runs every action even when one throws, then rethrows the first error', () async {
      final ran = <String>[];

      await expectLater(
        DisposeUtils.disposeAll([() => ran.add('a'), () => throw StateError('middle'), () => ran.add('c')]),
        throwsA(isA<StateError>()),
      );

      expect(ran, ['a', 'c']); // the thrower did not orphan the cleanup after it
    });

    test('Disposable runs actions in reverse order', () async {
      final disposable = DisposeUtils.create();
      final order = <String>[];

      disposable
        ..add(() => order.add('first'))
        ..add(() => order.add('second'));

      await disposable.dispose();

      expect(order, ['second', 'first']);
      expect(disposable.isDisposed, isTrue);
    });

    test('Disposable keeps disposing when an action throws', () async {
      final disposable = Disposable();
      final ran = <String>[];

      disposable
        ..add(() => throw StateError('first to run throws'))
        ..add(() => ran.add('later'));

      await expectLater(disposable.dispose(), throwsA(isA<StateError>()));

      expect(ran, ['later']); // the remaining action still ran
      expect(disposable.isDisposed, isTrue);
    });

    test('an add after dispose runs immediately, not never', () async {
      final disposable = Disposable();
      await disposable.dispose();

      var syncRan = false;
      disposable.add(() => syncRan = true);

      expect(syncRan, isTrue); // sync actions answer at once

      var asyncRan = false;
      disposable.add(() async {
        asyncRan = true;
      });

      await Future<void>.delayed(Duration.zero);

      expect(asyncRan, isTrue); // async actions are pushed forward, not dropped
    });
  });

  group('StreamUtils.recover', () {
    test('an error becomes the fallback value — not silence', () async {
      final recovered = StreamUtils.recover(Stream<int>.error(StateError('x')), (error, stackTrace) => -1);

      expect(await recovered.toList(), [-1]); // the fallback is dead code no more
    });

    test('values pass through untouched', () async {
      final recovered = StreamUtils.recover(Stream.fromIterable([1, 2]), (error, stackTrace) => -1);

      expect(await recovered.toList(), [1, 2]);
    });
  });

  group('StreamUtils basics', () {
    test('ignoreErrors drops errors but keeps values', () async {
      final controller = StreamController<int>();
      final combined = StreamUtils.ignoreErrors(controller.stream);

      final done = combined.toList();

      controller
        ..add(1)
        ..addError(StateError('x'))
        ..add(2);

      unawaited(controller.close());

      expect(await done, [1, 2]);
    });

    test('firstOrNull and lastOrNull forgive empty and error streams', () async {
      expect(await StreamUtils.firstOrNull<int>(const Stream.empty()), isNull);
      expect(await StreamUtils.lastOrNull<int>(const Stream.empty()), isNull);
      expect(await StreamUtils.firstOrNull<int>(Stream.value(7)), 7);
      expect(await StreamUtils.lastOrNull<int>(Stream.fromIterable([1, 2, 3])), 3);
      expect(await StreamUtils.firstOrNull<int>(Stream<int>.error(StateError('x'))), isNull);
    });

    test('count and hasValue answer their questions', () async {
      expect(await StreamUtils.count(Stream.fromIterable([1, 2, 3])), 3);
      expect(await StreamUtils.count<int>(const Stream.empty()), 0);
      expect(await StreamUtils.hasValue(Stream.value(1)), isTrue);
      expect(await StreamUtils.hasValue<int>(const Stream.empty()), isFalse);
    });

    test('waitFor finds the match or reports the stream ran dry', () async {
      expect(await StreamUtils.waitFor(Stream.fromIterable([1, 2, 3]), (v) => v == 2), 2);

      expect(StreamUtils.waitFor(Stream.fromIterable([1, 2]), (v) => v == 9), throwsStateError);
    });

    test('whereNotNull keeps the non-null rows', () async {
      final stream = Stream<int?>.fromIterable([1, null, 2, null]);

      expect(await StreamUtils.whereNotNull(stream).toList(), [1, 2]);
    });

    test('asBroadcast hands back an already-broadcast stream as itself', () async {
      final broadcast = Stream<int>.fromIterable([1]).asBroadcastStream();

      expect(StreamUtils.asBroadcast(broadcast), same(broadcast));
    });

    test('debounce lets only the last value through the quiet window', () {
      fakeAsync((async) {
        final source = StreamController<int>();
        final debounced = StreamUtils.debounce(source.stream, const Duration(milliseconds: 50));

        final received = <int>[];
        final subscription = debounced.listen(received.add);

        source
          ..add(1)
          ..add(2)
          ..add(3);

        async.elapse(const Duration(milliseconds: 60));

        expect(received, [3]); // only the last of the burst survived

        unawaited(subscription.cancel());
        unawaited(source.close());
      });
    });

    test('debounce closes with the source and drops a pending tail', () {
      fakeAsync((async) {
        final source = StreamController<int>();
        final debounced = StreamUtils.debounce(source.stream, const Duration(milliseconds: 50));

        final received = <int>[];
        var closed = false;
        debounced.listen(received.add, onDone: () => closed = true);

        source.add(1);
        async.elapse(const Duration(milliseconds: 60));
        source.add(2); // inside the window when done arrives
        unawaited(source.close());

        async.elapse(const Duration(milliseconds: 60));

        expect(received, [1]); // the pending 2 never fired: the timer died with the source
        expect(closed, isTrue);
      });
    });
  });
}
