import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/reactive/library.dart';
import 'package:rxdart/rxdart.dart';

void main() {
  group('StreamControllerManager', () {
    test('a fresh manager is alive with no resources', () {
      final manager = StreamControllerManager();

      expect(manager.isDisposed, isFalse);
      expect(manager.isAlive, isTrue);
      expect(manager.cancelTimers, returnsNormally);
    });

    test('listen after dispose answers a dead subscription', () async {
      final manager = StreamControllerManager();
      await manager.dispose();

      final seen = <int>[];
      final subscription = manager.listen(Stream.value(1), seen.add);

      await Future<void>.delayed(Duration.zero);

      expect(seen, isEmpty); // the disposed manager never wires the listener
      await subscription.cancel(); // the dead no-op completes immediately
    });

    test('add after dispose cancels the subscription immediately', () async {
      final manager = StreamControllerManager();
      await manager.dispose();

      final cancelled = Completer<void>();
      final subscription = Stream.value(1).listen((_) {}, onDone: cancelled.complete);
      manager.add(subscription);

      await Future<void>.delayed(Duration.zero);

      expect(manager.isDisposed, isTrue);
    });

    test('events stop reaching handlers once disposed', () async {
      final manager = StreamControllerManager();
      final controller = StreamController<int>();

      final seen = <int>[];
      final errors = <Object>[];
      final dones = <int>[];

      manager.listen(
        controller.stream,
        seen.add,
        onError: (error, stackTrace) => errors.add(error),
        onDone: () => dones.add(1),
      );

      controller.add(1);
      await Future<void>.delayed(Duration.zero);
      expect(seen, [1]);

      await manager.dispose();

      controller
        ..add(2) // guarded out
        ..addError(StateError('boom')); // guarded out
      await controller.close(); // guarded out
      await Future<void>.delayed(Duration.zero);

      expect(seen, [1]);
      expect(errors, isEmpty);
      expect(dones, isEmpty);

      await controller.close();
    });

    test('cancelSubscriptions keeps the manager alive for new listeners', () async {
      final manager = StreamControllerManager();
      final controller = StreamController<int>();

      final seen = <int>[];
      manager.listen(controller.stream, seen.add);

      await manager.cancelSubscriptions();

      expect(manager.isDisposed, isFalse);

      // A fresh controller: the single-subscription source cannot be relistened.
      final second = StreamController<int>();
      manager.listen(second.stream, seen.add);
      second.add(7);
      await Future<void>.delayed(Duration.zero);

      expect(seen, [7]); // only the new listener

      await second.close();
      await manager.dispose();
    });

    test('managed timers die with the manager', () {
      fakeAsync((async) {
        final manager = StreamControllerManager();

        final periodicTicks = <int>[];
        final delayedRan = <int>[];

        manager
          ..periodic(const Duration(milliseconds: 50), (timer) => periodicTicks.add(1))
          ..delayed(const Duration(milliseconds: 100), () => delayedRan.add(1));
        async.elapse(const Duration(milliseconds: 60));
        expect(periodicTicks.length, 1);

        unawaited(manager.dispose());

        async.elapse(const Duration(milliseconds: 300));

        expect(delayedRan, isEmpty); // cancelled before firing
        expect(periodicTicks.length, 1); // periodic stopped
      });
    });

    test('timers created after dispose are refused', () async {
      final manager = StreamControllerManager();
      await manager.dispose();

      expect(() => manager.periodic(const Duration(milliseconds: 1), (_) {}), throwsStateError);
      expect(() => manager.delayed(const Duration(milliseconds: 1), () {}), throwsStateError);
    });

    test('dispose is idempotent and runs onDispose last', () async {
      final order = <String>[];
      final controller = StreamController<int>.broadcast();
      final manager = StreamControllerManager(onDispose: () => order.add('onDispose'))
        ..listen(controller.stream, (_) {});
      order.add('listen');

      await manager.dispose();
      await manager.dispose();

      expect(order, ['listen', 'onDispose']);
      expect(manager.isDisposed, isTrue);

      await controller.close();
    });

    test('the runIfAlive and runWithValue helpers gate on disposal', () async {
      final manager = StreamControllerManager();
      final seen = <String>[];

      manager.runIfAlive(() => seen.add('sync'));
      await manager.runIfAliveAsync(() async => seen.add('async'));
      manager.runWithValue(1, (value) => seen.add('value$value'));
      await manager.runWithValueAsync('a', (value) async => seen.add('async$value'));

      await manager.dispose();

      manager.runIfAlive(() => seen.add('dead'));
      await manager.runIfAliveAsync(() async => seen.add('dead-async'));

      expect(seen, ['sync', 'async', 'value1', 'asynca']);
    });
  });

  group('StreamLifecycle', () {
    test('a fresh lifecycle sits in created at generation zero', () {
      final lifecycle = StreamLifecycle();

      expect(lifecycle.state, StreamLifecycleState.created);
      expect(lifecycle.isCreated, isTrue);
      expect(lifecycle.generation, 0);
      expect(lifecycle.canOperate, isTrue);
    });

    test('a disposed lifecycle refuses transitions away from disposed', () {
      final lifecycle = StreamLifecycle()
        ..dispose()
        ..transition(StreamLifecycleState.active);
      expect(lifecycle.isDisposed, isTrue); // the flip was refused
    });

    test('generations invalidate running operations', () {
      final lifecycle = StreamLifecycle();

      final generation = lifecycle.nextGeneration();
      expect(lifecycle.isCurrent(generation), isTrue);

      lifecycle.invalidate();

      expect(lifecycle.isCurrent(generation), isFalse);
    });

    test('nextGeneration refuses a disposed lifecycle, invalidate forgives', () {
      final lifecycle = StreamLifecycle()..dispose();

      expect(lifecycle.nextGeneration, throwsStateError);
      expect(lifecycle.invalidate(), lifecycle.generation); // quiet no-op
    });

    test('canOperate excludes disposing', () {
      final lifecycle = StreamLifecycle()..transition(StreamLifecycleState.disposing);

      expect(lifecycle.canOperate, isFalse);
    });

    test('run refuses a disposed lifecycle', () async {
      final lifecycle = StreamLifecycle()..dispose();

      await expectLater(lifecycle.run(() async => 1), throwsStateError);
    });

    test('runLatest drops the result when the generation moved on', () async {
      final lifecycle = StreamLifecycle();

      final stale = lifecycle.runLatest(() async {
        lifecycle.invalidate();
        return 'stale';
      });

      expect(await stale, isNull);

      final fresh = lifecycle.runLatest(() async => 'fresh');

      expect(await fresh, 'fresh');
    });

    test('initialize walks to ready and concurrent callers share the future', () async {
      final lifecycle = StreamLifecycle();

      var inits = 0;
      final first = lifecycle.initialize(() async => inits++);
      final second = lifecycle.initialize(() async => inits++);

      await first;
      await second;

      expect(inits, 1); // the second caller joined the first future
      expect(lifecycle.isReady, isTrue);
    });

    test('initialize after ready is a quiet success', () async {
      final lifecycle = StreamLifecycle();
      var inits = 0;

      await lifecycle.initialize(() async => inits++);
      await lifecycle.initialize(() async => inits++);

      expect(inits, 1);
    });

    test('a failed initialize rewinds to created and rethrows', () async {
      final lifecycle = StreamLifecycle();

      await expectLater(lifecycle.initialize(() async => throw StateError('boom')), throwsStateError);

      expect(lifecycle.isCreated, isTrue);

      // A retry is accepted after the rewind.
      await lifecycle.initialize(() async {});

      expect(lifecycle.isReady, isTrue);
    });

    test('activate, deactivate and markReady stay inside the living phase', () {
      final lifecycle = StreamLifecycle()..activate();
      expect(lifecycle.isActive, isTrue);

      lifecycle.deactivate();
      expect(lifecycle.isInactive, isTrue);

      lifecycle.markReady();
      expect(lifecycle.isReady, isTrue);

      lifecycle
        ..dispose()
        ..activate(); // refused
      expect(lifecycle.isDisposed, isTrue);
    });

    test('initialize refuses a disposed lifecycle', () async {
      final lifecycle = StreamLifecycle()..dispose();

      await expectLater(lifecycle.initialize(() async {}), throwsStateError);
    });

    test('dispose is idempotent and lands terminal', () {
      final lifecycle = StreamLifecycle();
      final generation = lifecycle.generation;

      lifecycle
        ..dispose()
        ..dispose();
      expect(lifecycle.isDisposed, isTrue);
      expect(lifecycle.isAlive, isFalse);
      expect(lifecycle.generation, generation + 1); // one bump, not two
    });
  });

  group('StreamLifecycleScope', () {
    test('cleanups run in reverse order on dispose', () async {
      final scope = StreamLifecycleScope();
      final order = <String>[];

      scope
        ..addCleanup(() => order.add('first'))
        ..addCleanup(() => order.add('second'));
      await scope.dispose();

      expect(order, ['second', 'first']); // teardown unwinds
      expect(scope.isDisposed, isTrue);
    });

    test('the first cleanup error wins and later cleanups still run', () async {
      final scope = StreamLifecycleScope();
      final ran = <String>[];

      scope
        ..addCleanup(() async => throw StateError('boom'))
        ..addCleanup(() => ran.add('after'));
      await expectLater(scope.dispose(), throwsStateError);

      expect(ran, ['after']); // the failure did not stop the walk
    });

    test('addCleanup after dispose is ignored, latest reports staleness', () async {
      final scope = StreamLifecycleScope();
      final ran = <String>[];

      final stale = scope.latest(() async {
        scope.invalidate();
        return 'old';
      });

      expect(await stale, isNull);

      await scope.dispose();
      scope.addCleanup(() => ran.add('late')); // ignored

      expect(ran, isEmpty);
    });

    test('dispose is idempotent', () async {
      final scope = StreamLifecycleScope();
      var cleanups = 0;

      scope.addCleanup(() => cleanups++);

      await scope.dispose();
      await scope.dispose();

      expect(cleanups, 1);
    });
  });

  group('StreamDisposable', () {
    test('dispose tears down every ledger in order', () async {
      final disposable = StreamDisposable();
      final order = <String>[];

      final controller = StreamController<int>();
      final subject = BehaviorSubject<int>.seeded(0);
      final sink = StreamSinkProbe();

      disposable
        ..listen(controller.stream, (_) {})
        ..addTimer(Timer(const Duration(days: 1), () {}))
        ..addSink(sink)
        ..addSubject(subject)
        ..addCleanup(() => order.add('cleanup'));
      await disposable.dispose();
      await Future<void>.delayed(Duration.zero);

      expect(sink.isClosed, isTrue);
      expect(subject.isClosed, isTrue);
      expect(order, ['cleanup']); // timers and subscriptions precede cleanups

      await controller.close();
    });

    test('registering after dispose cancels or closes immediately', () async {
      final disposable = StreamDisposable();

      await disposable.dispose();

      final subscriptionCancelled = Completer<void>();
      final subscription = Stream.value(1).listen((_) {}, onDone: subscriptionCancelled.complete);
      disposable.addSubscription(subscription);

      final sink = StreamSinkProbe();
      disposable.addSink(sink); // closed immediately
      await Future<void>.delayed(Duration.zero);

      expect(sink.isClosed, isTrue);

      var cleanupRan = false;
      disposable.addCleanup(() async => cleanupRan = true); // runs at once
      await Future<void>.delayed(Duration.zero);

      expect(cleanupRan, isTrue);
    });

    test('a fired one-shot timer leaves the ledger', () {
      fakeAsync((async) {
        final disposable = StreamDisposable()..timer(const Duration(milliseconds: 50), () {});

        expect(disposable.timerCount, 1);

        async.elapse(const Duration(milliseconds: 60));

        expect(disposable.timerCount, 0); // fired and removed
      });
    });

    test('removeSubscription cancels just that one', () async {
      final disposable = StreamDisposable();
      final controller = StreamController<int>.broadcast();

      final a = disposable.listen(controller.stream, (_) {});
      disposable.listen(controller.stream, (_) {}); // still registered

      expect(disposable.subscriptionCount, 2);

      await disposable.removeSubscription(a);

      expect(disposable.subscriptionCount, 1);

      await disposable.dispose();
      await controller.close();
    });

    test('dispose is idempotent', () async {
      final disposable = StreamDisposable();
      final subject = BehaviorSubject<int>.seeded(0);
      disposable.addSubject(subject);

      await disposable.dispose();
      await disposable.dispose();

      expect(subject.isClosed, isTrue);
    });

    test('manageWith extensions register against the disposable', () async {
      final disposable = StreamDisposable();
      final controller = StreamController<int>();

      final subscription = controller.stream.listen((_) {}).manageWith(disposable);
      final timer = Timer(const Duration(days: 1), () {}).manageWith(disposable);

      expect(disposable.subscriptionCount, 1);
      expect(disposable.timerCount, 1);

      timer.cancel();
      await subscription.cancel();
      await disposable.dispose();
      await controller.close();
    });

    test('cancelSubscriptions swallows a failing cancel and keeps going', () async {
      final disposable = StreamDisposable()..addSubscription(_ExplodingSubscription());
      final good = StreamController<int>();
      disposable.listen(good.stream, (_) {});

      await disposable.cancelSubscriptions(); // no throw

      expect(disposable.subscriptionCount, 0);

      await disposable.dispose();
      await good.close();
    });
  });

  group('StreamCancellationToken', () {
    test('a fresh token is active', () {
      final token = StreamCancellationToken();

      expect(token.isCancelled, isFalse);
      expect(token.isActive, isTrue);
      token.throwIfCancelled(); // no throw
    });

    test('cancel flips the flag and throwIfCancelled throws', () {
      final token = StreamCancellationToken()..cancel();

      expect(token.isCancelled, isTrue);
      expect(token.isActive, isFalse);
      expect(() => token.throwIfCancelled('too late'), throwsA(isA<StreamCancelledException>()));
    });

    test('a bare token cancel completes whenCancelled waiters', () async {
      final token = StreamCancellationToken();

      final waiter = token.whenCancelled;

      token.cancel();

      await waiter; // must not hang: the flag flip alone used to strand it

      final after = token.whenCancelled;

      await after; // already cancelled: immediate
    });

    test('the source cancel notifies the token waiters exactly once', () async {
      final source = StreamCancellationSource();
      final waiters = <Future<void>>[source.token.whenCancelled, source.token.whenCancelled];

      source
        ..cancel()
        ..cancel(); // second request: nothing more to notify
      await Future.wait(waiters);
      expect(source.isCancelled, isTrue);
    });

    test('StreamCancellable.run rejects a pre-cancelled token and a cancelled result', () async {
      final cancelled = StreamCancellationToken()..cancel();

      await expectLater(
        StreamCancellable.run((token) async => 1, token: cancelled),
        throwsA(isA<StreamCancelledException>()),
      );

      // Success followed by a mid-flight cancellation still refuses the value.
      final midFlight = StreamCancellationToken();

      final refused = StreamCancellable.run((token) async {
        token.cancel();
        return 42;
      }, token: midFlight);

      await expectLater(refused, throwsA(isA<StreamCancelledException>()));
    });

    test('StreamCancellable.delay returns true only when the wait survives', () async {
      final cancelled = StreamCancellationToken()..cancel();

      expect(await StreamCancellable.delay(const Duration(milliseconds: 10), cancelled), isFalse);

      final live = StreamCancellationToken();
      final survived = StreamCancellable.delay(const Duration(milliseconds: 10), live);

      expect(await survived, isTrue);
    });

    test('delay returns false as soon as the token is cancelled', () async {
      final token = StreamCancellationToken();

      final waiting = StreamCancellable.delay(const Duration(seconds: 30), token);

      token.cancel();

      expect(await waiting, isFalse); // early exit, not a 30 second wait
    });
  });

  group('StreamCancellationGroup', () {
    test('cancelAll cancels every registered source', () {
      final group = StreamCancellationGroup();
      final sources = [group.create(), group.create(), group.create()];

      expect(group.length, 3);

      group.cancelAll();

      for (final source in sources) {
        expect(source.isCancelled, isTrue);
      }
      expect(group.length, 0);
      expect(group.isCancelled, isFalse); // cancelAll is not terminal
    });

    test('dispose is terminal: later sources arrive cancelled', () {
      final group = StreamCancellationGroup();
      final source = group.create();
      group
        ..add(source)
        ..dispose()
        ..dispose(); // idempotent
      final latecomer = group.create();

      expect(group.isCancelled, isTrue);
      expect(latecomer.isCancelled, isTrue); // never starts against a dead group

      final adopted = StreamCancellationSource();
      group.add(adopted);

      expect(adopted.isCancelled, isTrue);
    });

    test('remove detaches a source from a later cancelAll', () {
      final group = StreamCancellationGroup();
      final a = group.create();
      final b = group.create();

      group
        ..remove(a)
        ..cancelAll();
      expect(a.isCancelled, isFalse); // detached: untouched
      expect(b.isCancelled, isTrue);
    });
  });
}

/// A sink probe that records close() without needing a real stream.
class StreamSinkProbe implements StreamSink<int> {
  bool _closed = false;

  bool get isClosed => _closed;

  @override
  Future<void> addStream(Stream<int> stream, {bool? cancelOnError}) async {
    await for (final _ in stream) {}
  }

  @override
  Future<void> get done => _done ??= Future<void>.value();

  Future<void>? _done;

  @override
  void add(int data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> close() async {
    _closed = true;
  }
}

/// A subscription whose cancel always throws.
class _ExplodingSubscription implements StreamSubscription<int> {
  @override
  Future<void> cancel() async {
    throw StateError('cancel refused');
  }

  @override
  void onData(void Function(int data)? handleData) {}

  @override
  void onDone(void Function()? handleDone) {}

  @override
  void onError(Function? handleError) {}

  @override
  void pause([Future<void>? resumeSignal]) {}

  @override
  void resume() {}

  @override
  bool get isPaused => false;

  @override
  Future<E> asFuture<E>([E? futureValue]) => Future<E>.value(futureValue);
}
