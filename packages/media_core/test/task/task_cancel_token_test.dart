import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/task/task_cancel_token.dart';

void main() {
  group('TaskCancelToken state', () {
    test('a fresh token is alive and cancelable', () {
      final token = TaskCancelToken();

      expect(token.isCancelled, isFalse);
      expect(token.isNotCancelled, isTrue);
      expect(token.isDisposed, isFalse);
      expect(token.canCancel, isTrue);
      expect(token.hasReason, isFalse);
      expect(token.reason, isNull);
    });

    test('cancel answers true only for the first request', () {
      final token = TaskCancelToken();

      expect(token.cancel('why'), isTrue);
      expect(token.cancel('again'), isFalse); // the door closes once

      expect(token.isCancelled, isTrue);
      expect(token.reason, 'why'); // the first reason sticks
      expect(token.canCancel, isFalse);
    });

    test('a cancelled factory starts at the end of its story', () {
      final token = TaskCancelToken.cancelled('early');

      expect(token.isCancelled, isTrue);
      expect(token.reason, 'early');
    });

    test('disposal is not cancellation', () {
      final token = TaskCancelToken()..dispose();

      expect(token.isDisposed, isTrue);
      expect(token.isCancelled, isFalse); // disposal alone cancels nothing
      expect(token.canCancel, isFalse);

      token.dispose(); // idempotent: no throw
    });
  });

  group('TaskCancelToken observers', () {
    test('onCancel answers a broadcast to early subscribers', () async {
      final token = TaskCancelToken();

      final received = <Object?>[];
      final subscription = token.onCancel.listen(received.add);

      token.cancel('stop');

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(received, ['stop']);
    });

    test('a late onCancel subscriber reads the reason right away', () async {
      final token = TaskCancelToken()..cancel('late');

      final received = <Object?>[];
      final subscription = token.onCancel.listen(received.add);

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(received, ['late']);
    });

    test('the cancelled future completes with the reason', () async {
      final token = TaskCancelToken();

      final first = token.cancelled;
      final second = token.waitForCancellation();

      token.cancel('done');

      expect(await first, 'done');
      expect(await second, 'done'); // both waiters ride one future
    });

    test('a cancelled token answers its future immediately', () async {
      final token = TaskCancelToken.cancelled('set');

      expect(await token.cancelled, 'set');
    });

    test('disposing before cancelling leaves waiters waiting by contract', () async {
      final token = TaskCancelToken();

      final future = token.cancelled;

      token
        ..dispose()
        ..cancel('ignored'); // after disposal, cancellation is refused

      expect(token.isCancelled, isFalse);

      // Disposal is intentionally different from cancellation: the waiter is
      // not released with a fake answer.
      var completed = false;
      unawaited(future.then((_) => completed = true));

      await Future<void>.delayed(Duration.zero);

      expect(completed, isFalse);
    });

    test('a reason of another shape falls back', () {
      final token = TaskCancelToken.cancelled('text');

      expect(token.reasonOr<String>('fallback'), 'text');
      expect(token.reasonOr<int>(-1), -1); // a string is not an int
      expect(token.hasReason, isTrue);
    });
  });

  group('TaskCancelToken guards', () {
    test('throwIfCancelled speaks the cancellation exception', () {
      final token = TaskCancelToken()
        ..throwIfCancelled() // alive: no throw
        ..cancel('because');

      expect(
        token.throwIfCancelled,
        throwsA(isA<TaskCancelledException>().having((e) => e.reason, 'reason', 'because')),
      );
      expect(token.checkCancelled, throwsA(isA<TaskCancelledException>()));
    });

    test('the exception reads its reason', () {
      expect(const TaskCancelledException().toString(), 'TaskCancelledException');
      expect(const TaskCancelledException('stop').toString(), 'TaskCancelledException: stop');
      expect(const TaskCancelledException('stop').hasReason, isTrue);
    });

    test('run refuses to start cancelled work', () async {
      final token = TaskCancelToken.cancelled('upfront');

      var ran = false;

      await expectLater(
        token.run(() async {
          ran = true;
          return 1;
        }),
        throwsA(isA<TaskCancelledException>()),
      );

      expect(ran, isFalse);
    });

    test('run discards the result when cancellation lands mid-flight', () async {
      final token = TaskCancelToken();

      final gate = Completer<void>();

      final future = token.run(() async {
        await gate.future;
        return 'wasted';
      });

      token.cancel('while running');
      gate.complete();

      await expectLater(future, throwsA(isA<TaskCancelledException>()));
    });

    test('run returns the result when no cancellation interrupts', () async {
      final token = TaskCancelToken();

      final result = await token.run(() async => 'kept');

      expect(result, 'kept');
    });
  });

  group('TaskCancelToken children', () {
    test('a parent cancellation cancels the child with the same reason', () async {
      final parent = TaskCancelToken();
      final child = parent.child();

      expect(child.isCancelled, isFalse);

      parent.cancel('cascade');

      await Future<void>.delayed(Duration.zero);

      expect(child.isCancelled, isTrue);
      expect(child.reason, 'cascade');
    });

    test('a cancelled parent mints an already-cancelled child', () {
      final parent = TaskCancelToken.cancelled('past');
      final child = parent.child();

      expect(child.isCancelled, isTrue);
      expect(child.reason, 'past');
    });

    test('cancelling the child leaves the parent alive', () async {
      final parent = TaskCancelToken();
      final child = parent.child()..cancel('local');

      expect(child.isCancelled, isTrue);
      expect(parent.isCancelled, isFalse); // the arrow points one way only
    });

    test('disposing the child detaches it from the parent', () async {
      final parent = TaskCancelToken();
      final child = parent.child()..dispose();

      parent.cancel('after detach');

      await Future<void>.delayed(Duration.zero);

      // The subscription is gone: the disposed child stays uncancelled.
      expect(child.isCancelled, isFalse);
    });

    test('a child refuses to be born from a disposed parent', () {
      final parent = TaskCancelToken()..dispose();

      expect(parent.child, throwsStateError);
    });

    test('toString reports the flags', () {
      final token = TaskCancelToken();

      expect(token.toString(), contains('isCancelled: false'));
      expect(token.toString(), contains('isDisposed: false'));
    });
  });
}
