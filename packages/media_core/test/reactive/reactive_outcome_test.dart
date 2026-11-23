import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/reactive/library.dart';

void main() {
  group('StreamRetry.run', () {
    test('a first-attempt success never retries', () async {
      var attempts = 0;

      final result = await StreamRetry.run(() async {
        attempts++;
        return 'ok';
      });

      expect(result, 'ok');
      expect(attempts, 1);
    });

    test('a retry succeeds after the quiet window', () async {
      var attempts = 0;

      final result = await StreamRetry.run(() async {
        attempts++;
        if (attempts < 2) {
          throw StateError('boom');
        }
        return 'recovered';
      }, options: const StreamRetryOptions(delay: Duration(milliseconds: 10)));

      expect(result, 'recovered');
      expect(attempts, 2);
    });

    test('the budget running out rethrows the last error with its trace', () async {
      var attempts = 0;

      await expectLater(
        StreamRetry.run(() async {
          attempts++;
          throw StateError('boom $attempts');
        }, options: const StreamRetryOptions(maxAttempts: 2, delay: Duration.zero)),
        throwsA(isA<StateError>().having((error) => error.message, 'message', 'boom 2')),
      );
      expect(attempts, 2); // maxAttempts counts the first try
    });

    test('shouldRetry vetoes specific failures', () async {
      var attempts = 0;

      await expectLater(
        StreamRetry.run(() async {
          attempts++;
          throw StateError('permanent');
        }, options: StreamRetryOptions(shouldRetry: (error, stackTrace, attempt) => false)),
        throwsStateError,
      );

      expect(attempts, 1); // vetoed on the first failure
    });

    test('onRetry observes each scheduled retry with its delay', () async {
      final observations = <String>[];

      await StreamRetry.run(
        () async {
          if (observations.isEmpty) {
            throw StateError('once');
          }
          return 'ok';
        },
        options: StreamRetryOptions(
          maxAttempts: 2,
          delay: const Duration(milliseconds: 25),
          onRetry: (error, stackTrace, attempt, nextDelay) => observations.add('$attempt:${nextDelay.inMilliseconds}'),
        ),
      );

      expect(observations, ['1:25']);
    });

    test('calculateDelay grows geometrically and caps at maxDelay', () {
      const options = StreamRetryOptions(maxDelay: Duration(seconds: 4));

      expect(StreamRetry.calculateDelay(options, 1), const Duration(seconds: 1));
      expect(StreamRetry.calculateDelay(options, 2), const Duration(seconds: 2));
      expect(StreamRetry.calculateDelay(options, 3), const Duration(seconds: 4)); // capped
      expect(StreamRetry.calculateDelay(options, 4), const Duration(seconds: 4)); // stays capped
    });

    test('jitter adds up to its bound, never beyond', () {
      const options = StreamRetryOptions(delay: Duration(milliseconds: 100), jitter: Duration(milliseconds: 50));

      for (var i = 0; i < 20; i++) {
        final delay = StreamRetry.calculateDelay(options, 1);

        expect(delay.inMilliseconds, inInclusiveRange(100, 150));
      }
    });

    test('constructor refuses a zero attempt budget and a shrinking factor', () {
      // An assert, not an ArgumentError: budget sanity is a debug contract.
      // Runtime asserts: const invocation would move the failure to compile time.
      expect(() => StreamRetryOptions(maxAttempts: 0), throwsA(isA<AssertionError>()));
      expect(() => StreamRetryOptions(backoffFactor: 0.5), throwsA(isA<AssertionError>()));
    });
  });

  group('StreamRetryController', () {
    test('run retries inside its own generation', () async {
      final controller = StreamRetryController(options: const StreamRetryOptions(maxAttempts: 2, delay: Duration.zero));

      var attempts = 0;
      final result = await controller.run(() async {
        attempts++;
        if (attempts == 1) {
          throw StateError('boom');
        }
        return 'ok';
      });

      expect(result, 'ok');
      expect(attempts, 2);
    });

    test('cancel stops the chain after the current operation finishes', () async {
      final controller = StreamRetryController(options: const StreamRetryOptions(delay: Duration.zero));

      var attempts = 0;
      final chain = controller.run(() async {
        attempts++;
        throw StateError('boom $attempts');
      });

      controller.cancel();

      await expectLater(chain, throwsStateError);
      expect(attempts, 1); // no second try after the invalidation
    });

    test('dispose refuses further runs', () async {
      final controller = StreamRetryController()
        ..dispose()
        ..dispose(); // idempotent
      expect(controller.isDisposed, isTrue);
      expect(controller.isAlive, isFalse);
      expect(() => controller.run(() async => 1), throwsStateError);
      expect(controller.cancel, returnsNormally);
    });
  });

  group('StreamRetryPredicates', () {
    test('until gates by attempt number', () {
      final predicate = StreamRetryPredicates.until(2);

      expect(predicate(StateError('x'), StackTrace.empty, 1), isTrue);
      expect(predicate(StateError('x'), StackTrace.empty, 2), isFalse);
    });

    test('where delegates to the error test', () {
      final predicate = StreamRetryPredicates.where((error) => error is StateError);

      expect(predicate(StateError('x'), StackTrace.empty, 1), isTrue);
      expect(predicate(Exception('x'), StackTrace.empty, 1), isFalse);
      expect(StreamRetryPredicates.always(StateError('x'), StackTrace.empty, 1), isTrue);
      expect(StreamRetryPredicates.never(StateError('x'), StackTrace.empty, 1), isFalse);
    });
  });

  group('StreamSafe', () {
    test('run wraps success and failure', () async {
      final ok = await StreamSafe.run(() async => 5);

      expect(ok.isSuccess, isTrue);
      expect(ok.value, 5);
      expect(ok.requireValue, 5);

      final bad = await StreamSafe.run(() async => throw StateError('boom'));

      expect(bad.isError, isTrue);
      expect(bad.error, isStateError);
      expect(bad.stackTrace, isNotNull);
      expect(bad.valueOrNull, isNull);
      expect(() => bad.requireValue, throwsStateError);
    });

    test('withFallback and tryRun answer their fallbacks', () async {
      expect(await StreamSafe.withFallback(() async => throw StateError('boom'), 'fallback'), 'fallback');
      expect(await StreamSafe.withFallback(() async => 'value', 'fallback'), 'value');

      expect(await StreamSafe.tryRun(() async => throw StateError('boom')), isNull);
      expect(await StreamSafe.tryRun(() async => 3), 3);
    });

    test('runAndReport observes and rethrows with the original trace', () async {
      final reported = <Object>[];
      final trace = StackTrace.current;

      await expectLater(
        StreamSafe.runAndReport(
          () => Future<int>.error(StateError('boom'), trace),
          onError: (error, stackTrace) => reported.add(error),
        ),
        throwsStateError,
      );

      expect(reported.single, isStateError);
    });

    test('mapError converts while keeping the trace', () async {
      final trace = StackTrace.current;

      await expectLater(
        StreamSafe.mapError<int>(
          () => Future<int>.error(StateError('boom'), trace),
          convertError: (error, stackTrace) => 'converted',
        ),
        throwsA('converted'),
      );
    });

    test('ignore and ignoreWithReport swallow errors', () async {
      await StreamSafe.ignore(() async => throw StateError('boom')); // no throw

      final reported = <Object>[];
      await StreamSafe.ignoreWithReport(
        () async => throw StateError('boom'),
        onError: (error, stackTrace) => reported.add(error),
      );

      expect(reported.single, isStateError);
    });

    test('when gates on the condition, tryWhen converts errors to null', () async {
      var ran = false;
      expect(await StreamSafe.when(condition: false, action: () async => ran = true), isNull);
      expect(ran, isFalse);

      expect(await StreamSafe.when(condition: true, action: () async => 7), 7);

      expect(await StreamSafe.tryWhen(condition: true, action: () async => throw StateError('boom')), isNull);
    });

    test('withTimeout answers the fallback on timeout, tryWithTimeout null', () {
      fakeAsync((async) {
        // fakeAsync bodies are synchronous: capture results via then().
        final settled = <Object?>[];
        unawaited(
          StreamSafe.withTimeout(
            () => Completer<int>().future,
            timeout: const Duration(milliseconds: 50),
            fallback: -1,
          ).then(settled.add),
        );
        unawaited(
          StreamSafe.tryWithTimeout(
            () => Completer<int>().future,
            timeout: const Duration(milliseconds: 50),
          ).then(settled.add),
        );

        async.elapse(const Duration(milliseconds: 60));

        expect(settled, [-1, null]);
      });
    });

    test('result wraps an existing future', () async {
      final ok = await StreamSafe.result(Future<int>.value(1));

      expect(ok.value, 1);

      final bad = await StreamSafe.result(Future<int>.error(StateError('boom')));

      expect(bad.isError, isTrue);
    });
  });

  group('StreamSafeSync', () {
    test('the three sync shapes mirror the async ones', () {
      expect(StreamSafeSync.run(() => 1).value, 1);
      expect(StreamSafeSync.run<int>(() => throw StateError('boom')).error, isStateError);

      expect(StreamSafeSync.withFallback(() => throw StateError('boom'), 'x'), 'x');
      expect(StreamSafeSync.tryRun<int>(() => throw StateError('boom')), isNull);
    });
  });

  group('StreamResult', () {
    test('the four states answer their own rows', () {
      final loading = StreamResults.loading<int>(message: 'fetching');
      expect(loading.isLoading, isTrue);
      expect(loading.message, 'fetching');

      final success = StreamResults.success<int>(5);
      expect(success.isSuccess, isTrue);
      expect(success.data, 5);

      final error = StreamResults.error<int>(StateError('boom'), message: 'shown');
      expect(error.isError, isTrue);
      expect(error.error, isStateError);
      expect(error.message, 'shown');

      final empty = StreamResults.empty<int>();
      expect(empty.isEmpty, isTrue);
    });

    test('when covers every state', () {
      String describe(StreamResult<int> result) => result.when(
        loading: () => 'loading',
        success: (data) => 'success:$data',
        error: (error, stackTrace) => 'error',
        empty: () => 'empty',
      );

      expect(describe(StreamResults.loading<int>()), 'loading');
      expect(describe(StreamResults.success<int>(1)), 'success:1');
      expect(describe(StreamResults.error<int>(StateError('x'))), 'error');
      expect(describe(StreamResults.empty<int>()), 'empty');
    });

    test('map transforms success and preserves the error rows', () {
      final doubled = StreamResults.success<int>(3).map((value) => value * 2);

      expect(doubled, isA<StreamSuccess<int>>());
      expect((doubled as StreamSuccess<int>).data, 6);

      final trace = StackTrace.current;
      final mappedError = StreamResults.error<int>(StateError('boom'), stackTrace: trace, message: 'm').map((v) => v);

      expect(mappedError, isA<StreamErrorResult<int>>());
      expect((mappedError as StreamErrorResult<int>).message, 'm');
      expect(mappedError.stackTrace, same(trace));

      final mappedLoading = StreamResults.loading<int>().map((v) => v);

      expect(mappedLoading, isA<StreamLoadingResult<int>>());

      final mappedEmpty = StreamResults.empty<int>().map((v) => v);

      expect(mappedEmpty, isA<StreamEmptyResult<int>>());
    });

    test('the error row carries its stack trace', () {
      final trace = StackTrace.current;
      final error = StreamResults.error<int>(StateError('boom'), stackTrace: trace);

      expect(error.stackTrace, same(trace));
      expect(StreamResults.error<int>(StateError('boom')).stackTrace, isNull);
    });
  });

  group('StreamEvent', () {
    test('every event kind answers its own predicate', () {
      final events = <StreamEvent>[
        const StreamValueChanged<int>(value: 2),
        const StreamLoading(message: 'l'),
        const StreamLoaded<int>(value: 1),
        StreamError(StateError('boom')),
        const StreamCompleted(),
        const StreamCancelled(reason: 'r'),
        const StreamReset(),
        const StreamNotification('refresh'),
      ];

      expect(events[0].isValueChanged, isTrue);
      expect(events[1].isLoading, isTrue);
      expect(events[2].isLoaded, isTrue);
      expect(events[3].isError, isTrue);
      expect(events[4].isCompleted, isTrue);
      expect(events[5].isCancelled, isTrue);
      expect(events[6].isReset, isTrue);
      expect(events[7].isNotification, isTrue);
    });

    test('valueChanged carries the previous value', () {
      const event = StreamValueChanged<int>(value: 2, previous: 1);

      expect(event.value, 2);
      expect(event.previous, 1);
      expect(event.toString(), contains('value: 2'));
    });

    test('errorEvent surfaces only errors', () {
      final error = StreamError(StateError('boom'));

      expect(error.errorEvent, same(error));
      expect(const StreamCompleted().errorEvent, isNull);
    });

    test('valueOf extracts typed payloads', () {
      const changed = StreamValueChanged<int>(value: 3);
      const loaded = StreamLoaded<int>(value: 4);
      const other = StreamCompleted();

      expect(changed.valueOf<int>(), 3);
      expect(changed.valueOf<String>(), isNull); // type mismatch: null
      expect(loaded.valueOf<int>(), 4);
      expect(other.valueOf<int>(), isNull);
    });
  });

  group('StreamState', () {
    test('the seed greets listeners and answers value reads', () async {
      final state = StreamState<int>(3);

      expect(state.value, 3);
      expect(state.hasValue, isTrue);
      expect(state.isClosed, isFalse);

      final seen = <int>[];
      final subscription = state.listen(seen.add);

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      await state.close();

      expect(seen, [3]);
    });

    test('value setter, add and update all write through one guard', () {
      final state = StreamState<int>(1)..value = 2;
      expect(state.value, 2);

      state.update((current) => current + 1);
      expect(state.value, 3);
    });

    test('writes after close are quiet', () async {
      final state = StreamState<int>(1);

      await state.close();
      state
        ..add(2) // ignored
        ..value =
            3 // ignored
        ..update((current) => current + 9) // ignored
        ..addError(StateError('ignored')); // ignored
      expect(state.isClosed, isTrue);
      expect(state.value, 1);
    });

    test('NullableStreamState starts empty and accepts null writes', () async {
      final state = NullableStreamState<String>();

      expect(state.value, isNull);

      final seen = <String?>[];
      final subscription = state.listen(seen.add);

      state
        ..value = 'a'
        ..value = null;
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(seen, [null, 'a', null]); // the null seed replays too

      await state.dispose(); // alias of close
      expect(state.isClosed, isTrue);
    });
  });
}
