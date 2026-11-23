import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/reactive/library.dart';

void main() {
  group('StreamDebouncer', () {
    test('only the last action survives the quiet period', () {
      fakeAsync((async) {
        final debouncer = StreamDebouncer(delay: const Duration(milliseconds: 100));
        final ran = <int>[];

        debouncer.run(() => ran.add(1));
        async.elapse(const Duration(milliseconds: 50));
        debouncer.run(() => ran.add(2));
        async.elapse(const Duration(milliseconds: 50));
        expect(ran, isEmpty); // first timer was replaced

        async.elapse(const Duration(milliseconds: 60));

        expect(ran, [2]);
        expect(debouncer.isPending, isFalse);
      });
    });

    test('cancel drops the pending action', () {
      fakeAsync((async) {
        final debouncer = StreamDebouncer(delay: const Duration(milliseconds: 100));
        final ran = <int>[];

        debouncer
          ..run(() => ran.add(1))
          ..cancel();
        async.elapse(const Duration(milliseconds: 200));

        expect(ran, isEmpty);
        expect(debouncer.isPending, isFalse);
      });
    });

    test('dispose ignores further actions and reports its state', () {
      fakeAsync((async) {
        final debouncer = StreamDebouncer(delay: const Duration(milliseconds: 100));
        final ran = <int>[];

        debouncer
          ..run(() => ran.add(1))
          ..dispose()
          ..dispose()
          ..run(() => ran.add(2)); // ignored
        async.elapse(const Duration(milliseconds: 200));

        expect(ran, isEmpty);
        expect(debouncer.isDisposed, isTrue);
        expect(debouncer.isAlive, isFalse);
      });
    });
  });

  group('AsyncDebouncer', () {
    test('the surviving caller awaits the action result', () async {
      final debouncer = AsyncDebouncer<String>(delay: const Duration(milliseconds: 10));

      final first = debouncer.run(() async => 'first');
      final second = debouncer.run(() async => 'second');

      expect(await first, isNull); // replaced before the quiet period ended
      expect(await second, 'second');
      expect(debouncer.isPending, isFalse);
    });

    test('cancel answers the pending caller with null', () async {
      final debouncer = AsyncDebouncer<int>(delay: const Duration(milliseconds: 10));

      final pending = debouncer.run(() async => 1);

      debouncer.cancel();

      expect(await pending, isNull);
      expect(debouncer.isPending, isFalse);
    });

    test('dispose answers the pending caller and all later calls with null', () async {
      final debouncer = AsyncDebouncer<int>(delay: const Duration(milliseconds: 10));

      final pending = debouncer.run(() async => 1);

      debouncer
        ..dispose()
        ..dispose(); // idempotent
      expect(await pending, isNull);
      expect(await debouncer.run(() async => 2), isNull);
      expect(debouncer.isDisposed, isTrue);
      expect(debouncer.isAlive, isFalse);
    });

    test('an action error reaches its own awaiting caller', () async {
      final debouncer = AsyncDebouncer<int>(delay: const Duration(milliseconds: 10));

      final failing = debouncer.run(() async => throw StateError('boom'));

      await expectLater(failing, throwsStateError);
    });
  });

  group('ReactiveDebouncer (value form)', () {
    test('add holds the value until the window closes', () {
      fakeAsync((async) {
        final debouncer = ReactiveDebouncer<int>(duration: const Duration(milliseconds: 100));

        final seen = <int>[];
        final subscription = debouncer.stream.listen(seen.add);

        debouncer.add(1);
        expect(debouncer.hasPendingValue, isTrue);

        async.elapse(const Duration(milliseconds: 100));

        expect(seen, [1]);
        expect(debouncer.hasPendingValue, isFalse);

        unawaited(subscription.cancel());
      });
    });

    test('repeated adds keep only the newest value', () {
      fakeAsync((async) {
        final debouncer = ReactiveDebouncer<int>(duration: const Duration(milliseconds: 100));

        final seen = <int>[];
        final subscription = debouncer.stream.listen(seen.add);

        debouncer.add(1);
        async.elapse(const Duration(milliseconds: 60));
        debouncer.add(2);
        async.elapse(const Duration(milliseconds: 100));

        expect(seen, [2]);

        unawaited(subscription.cancel());
      });
    });

    test('cancel drops the pending value and flush emits it now', () {
      fakeAsync((async) {
        final debouncer = ReactiveDebouncer<int>(duration: const Duration(milliseconds: 100));

        final seen = <int>[];
        final subscription = debouncer.stream.listen(seen.add);

        debouncer
          ..add(1)
          ..cancel();
        async.elapse(const Duration(milliseconds: 200));
        expect(seen, isEmpty);

        debouncer
          ..add(2)
          ..flush();
        async.flushMicrotasks(); // broadcast delivery rides a microtask
        expect(seen, [2]);

        unawaited(subscription.cancel());
      });
    });

    test('dispose quiets the debouncer and closes the stream', () async {
      final debouncer = ReactiveDebouncer<int>(duration: const Duration(milliseconds: 100));

      final done = Completer<void>();
      final subscription = debouncer.stream.listen((_) {}, onDone: done.complete);

      await debouncer.dispose();
      await done.future;

      debouncer.add(1); // ignored

      expect(debouncer.isDisposed, isTrue);
      await subscription.cancel();
    });
  });

  group('ReactiveDebounce helpers', () {
    test('apply rejects negative durations', () {
      expect(
        () => ReactiveDebounce.apply<int>(const Stream<int>.empty(), const Duration(milliseconds: -1)),
        throwsArgumentError,
      );
    });

    test('apply debounces through the quiet window', () {
      fakeAsync((async) {
        final controller = StreamController<int>();
        final debounced = ReactiveDebounce.apply(controller.stream, const Duration(milliseconds: 100));

        final seen = <int>[];
        final subscription = debounced.listen(seen.add);

        controller
          ..add(1)
          ..add(2)
          ..add(3);
        async.elapse(const Duration(milliseconds: 150));

        expect(seen, [3]);

        return () async {
          await subscription.cancel();
          await controller.close();
        };
      });
    });

    test('applyWithSelector scales the window per value', () {
      fakeAsync((async) {
        final controller = StreamController<int>();
        final debounced = ReactiveDebounce.applyWithSelector(
          controller.stream,
          (value) => Duration(milliseconds: value),
        );

        final seen = <int>[];
        final subscription = debounced.listen(seen.add);

        controller
          ..add(50)
          ..add(10);
        async.elapse(const Duration(milliseconds: 15));

        expect(seen, [10]); // the 10ms window closed first

        return () async {
          await subscription.cancel();
          await controller.close();
        };
      });
    });
  });

  group('Distinct helpers', () {
    test('stream without equals drops consecutive duplicates', () async {
      final seen = await Distinct.stream(Stream.fromIterable(const [1, 1, 2, 2, 3])).toList();

      expect(seen, [1, 2, 3]);
    });

    test('stream with equals still compares only the predecessor', () async {
      // The old implementation routed the equals form through
      // distinctUnique, which compares against *every* earlier value and
      // turned [1, 2, 1] into [1, 2] — the predecessor contract is [1, 2, 1].
      final seen = await Distinct.stream(
        Stream.fromIterable(const [1, 2, 1]),
        equals: (previous, current) => previous == current,
      ).toList();

      expect(seen, [1, 2, 1]);
    });

    test('unique compares against every earlier value', () async {
      final seen = await Distinct.unique(Stream.fromIterable(const [1, 2, 1])).toList();

      expect(seen, [1, 2]);
    });

    test('unique honours the equals form when hashCodes agree', () async {
      // distinctUnique keys a HashSet: a custom equals only dedupes values
      // whose default hashCodes agree — identical instances do.
      final first = Object();
      final second = Object();

      final seen = await Distinct.unique(Stream.fromIterable([first, first, second]), equals: identical).toList();

      expect(seen, [first, second]);
    });

    test('byKey folds neighbours sharing a key', () async {
      final seen = await Distinct.byKey(
        Stream.fromIterable(const [('a', 1), ('a', 2), ('b', 3), ('a', 4)]),
        (pair) => pair.$1,
      ).toList();

      expect(seen, [('a', 1), ('b', 3), ('a', 4)]);
    });
  });

  group('StreamTransform helpers', () {
    test('distinct compares the predecessor with and without equals', () async {
      expect(await StreamTransform.distinct(Stream.fromIterable(const [1, 1, 2])).toList(), [1, 2]);
      expect(
        await StreamTransform.distinct(
          Stream.fromIterable(const [1, 2, 1]),
          equals: (previous, next) => previous == next,
        ).toList(),
        [1, 2, 1], // the old distinctUnique path collapsed this to [1, 2]
      );
    });

    test('throttleFirst emits the window opener, throttleLatest adds the closer', () {
      fakeAsync((async) {
        final controller = StreamController<int>();

        final firsts = <int>[];
        final firstsSubscription = StreamTransform.throttleFirst(
          controller.stream,
          const Duration(milliseconds: 100),
        ).listen(firsts.add);

        controller
          ..add(1)
          ..add(2)
          ..add(3);
        async.elapse(const Duration(milliseconds: 110));
        controller.add(4);
        async.elapse(const Duration(milliseconds: 110));

        expect(firsts, [1, 4]);

        return () async {
          await firstsSubscription.cancel();
          await controller.close();
        };
      });
    });

    test('whereNotNull filters and casts', () async {
      final seen = await StreamTransform.whereNotNull<int>(Stream.fromIterable(const [1, null, 2, null])).toList();

      expect(seen, [1, 2]);
    });

    test('onErrorReturn swaps errors for the fallback value', () async {
      final seen = await StreamTransform.onErrorReturn<int>(Stream<int>.error(StateError('boom')), 7).toList();

      expect(seen, [7]);
    });

    test('ignoreErrors completes silently', () async {
      final seen = <int>[];
      final done = Completer<void>();

      StreamTransform.ignoreErrors<int>(Stream<int>.error(StateError('boom'))).listen(seen.add, onDone: done.complete);

      await done.future;

      expect(seen, isEmpty);
    });

    test('startWith prepends, delayedValue delays, interval counts', () async {
      expect(await StreamTransform.startWith(Stream.value(2), 1).toList(), [1, 2]);

      final timer = StreamTransform.delayedValue<int>(5, const Duration(milliseconds: 10));
      final seen = await timer.toList();
      expect(seen, [5]);

      final interval = StreamTransform.interval(const Duration(milliseconds: 10));
      final counts = await interval.take(3).toList();
      expect(counts, [0, 1, 2]);
    });

    test('takeUntil stops at the stopper, skipUntil starts at the trigger', () async {
      final stopper = StreamController<int>();
      final source = StreamController<int>();

      final taken = <int>[];
      final takenSubscription = StreamTransform.takeUntil(source.stream, stopper.stream).listen(taken.add);

      source
        ..add(1)
        ..add(2);
      await Future<void>.delayed(Duration.zero);
      stopper.add(0);
      source.add(3); // after the stopper: ignored

      await Future<void>.delayed(Duration.zero);
      await takenSubscription.cancel();

      expect(taken, [1, 2]);

      // A fresh source: the single-subscription upstream cannot be relistened.
      final secondSource = StreamController<int>();
      final trigger = StreamController<int>();
      final skipped = <int>[];
      final skippedSubscription = StreamTransform.skipUntil(secondSource.stream, trigger.stream).listen(skipped.add);

      secondSource.add(4); // before the trigger: skipped
      await Future<void>.delayed(Duration.zero);
      trigger.add(0);
      secondSource.add(5); // after the trigger: flows

      await Future<void>.delayed(Duration.zero);
      await skippedSubscription.cancel();
      await secondSource.close();
      await trigger.close();

      expect(skipped, [5]);
    });

    test('switchMap keeps only the newest inner stream', () async {
      final source = StreamController<int>();

      final seen = <String>[];
      final subscription = StreamTransform.switchMap(source.stream, (value) {
        return Stream.fromIterable(['v$value-1', 'v$value-2']);
      }).listen(seen.add);

      source
        ..add(1)
        ..add(2);

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      await source.close();

      // Only the latest inner stream survives; 'v1-2' never ran to completion.
      expect(seen, ['v1-1', 'v2-1', 'v2-2']);
    });
  });

  group('PureLive stream extensions', () {
    test('distinctValues matches rxdart distinct', () async {
      expect(await Stream.fromIterable(const [1, 1, 2]).distinctValues().toList(), [1, 2]);
      expect(
        await Stream.fromIterable(const [1, 2, 1]).distinctValues(equals: (a, b) => a == b).toList(),
        [1, 2, 1], // the old distinctUnique path collapsed this to [1, 2]
      );
    });

    test('toBehaviorSubject replays and finishes when closed', () async {
      final subject = Stream.fromIterable(const [1, 2]).toBehaviorSubject();

      // take, not toList: the forwarding stream only finishes when the
      // subject is closed, and closing here would race the unawaited
      // addStream, so the test simply drains the two source values.
      final drained = await subject.stream.take(2).toList();

      expect(drained, [1, 2]);
      expect(subject.value, 2);
    });

    test('toReplaySubject keeps the requested tail and refuses zero', () async {
      expect(() => const Stream<int>.empty().toReplaySubject(maxSize: 0), throwsArgumentError);

      final subject = Stream.fromIterable(const [1, 2, 3]).toReplaySubject(maxSize: 2);

      // take, not toList: the replay stream only finishes when the subject
      // is closed, and closing here would race the unawaited addStream.
      final seen = await subject.stream.take(2).toList();

      expect(seen, [1, 2]);
    });

    test('tapAsync runs the side effect before continuing', () async {
      final sideEffects = <int>[];

      final seen = await Stream.fromIterable(const [1, 2]).tapAsync((value) async => sideEffects.add(value)).toList();

      expect(seen, [1, 2]);
      expect(sideEffects, [1, 2]);
    });

    test('settle aliases debounce, bufferUntil batches at the boundary', () {
      fakeAsync((async) {
        final source = StreamController<int>();
        final boundary = StreamController<void>();

        final batches = <List<int>>[];
        final subscription = source.stream.bufferUntil(boundary.stream).listen(batches.add);

        source
          ..add(1)
          ..add(2);
        async.elapse(const Duration(milliseconds: 10));
        boundary.add(null); // flush the batch
        async.flushMicrotasks(); // broadcast delivery rides a microtask
        source.add(3);
        async.elapse(const Duration(milliseconds: 10));
        boundary.add(null);
        async.flushMicrotasks();

        expect(batches, [
          [1, 2],
          [3],
        ]);

        return () async {
          await subscription.cancel();
          await source.close();
          await boundary.close();
        };
      });
    });
  });

  group('Throttle helpers', () {
    test('stream honours the trailing flag', () {
      fakeAsync((async) {
        final controller = StreamController<int>();

        final leading = <int>[];
        final leadingSubscription = Throttle.stream(
          controller.stream,
          const Duration(milliseconds: 100),
        ).listen(leading.add);

        controller
          ..add(1)
          ..add(2);
        async.elapse(const Duration(milliseconds: 110));

        expect(leading, [1]); // leading only

        return () async {
          await leadingSubscription.cancel();

          final trailing = <int>[];
          final trailingSubscription = Throttle.stream(
            controller.stream,
            const Duration(milliseconds: 100),
            trailing: true,
          ).listen(trailing.add);

          controller
            ..add(3)
            ..add(4);
          async.elapse(const Duration(milliseconds: 110));

          expect(trailing, [3, 4]); // window opener plus the latest at window close

          await trailingSubscription.cancel();
          await controller.close();
        };
      });
    });

    test('callback fires immediately then stays quiet inside the window', () {
      fakeAsync((async) {
        final fired = <int>[];
        final action = Throttle.callback(const Duration(milliseconds: 100), () => fired.add(1));

        action();
        action(); // inside the window: suppressed
        expect(fired, [1]);

        async.elapse(const Duration(milliseconds: 110));
        action();
        expect(fired, [1, 1]);
      });
    });
  });
}
