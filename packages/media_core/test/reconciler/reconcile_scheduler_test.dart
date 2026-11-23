import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/core/state/player_status.dart';
import 'package:media_core/src/models/reconciler/library.dart';
import 'package:media_core/src/reconciler/reconcile_scheduler.dart';

void main() {
  ReconcilePlan planOf(int size) => ReconcilePlan.of(
    actions: List.generate(size, (i) => ReconcileAction.changeState(from: PlayerStatus.idle, to: PlayerStatus.ready)),
  );

  group('ReconcileScheduler queue', () {
    test('an empty plan is never queued', () {
      final scheduler = ReconcileScheduler()
        ..schedule(ReconcilePlan.empty())
        ..schedule(planOf(1));

      expect(scheduler.length, 1);
      expect(scheduler.hasPending, isTrue);
    });

    test('plans come out in the order they went in', () {
      final scheduler = ReconcileScheduler()
        ..schedule(planOf(1))
        ..schedule(planOf(2));

      expect(scheduler.next(), hasLength(1));
      expect(scheduler.next(), hasLength(2));
      expect(scheduler.next(), isNull);
      expect(scheduler.hasPending, isFalse);
    });

    test('clear empties the queue and the published count', () async {
      final scheduler = ReconcileScheduler()
        ..schedule(planOf(1))
        ..schedule(planOf(2))
        ..clear();

      expect(scheduler.hasPending, isFalse);
      expect(scheduler.currentState.isIdle, isTrue);

      final published = await scheduler.state.first;
      expect(published.pendingActions, 0);
    });

    test('dispose closes the state stream, and a late schedule stays quiet', () async {
      final scheduler = ReconcileScheduler()..schedule(planOf(1));

      await scheduler.dispose();

      await expectLater(scheduler.state, emitsInOrder([isA<ReconcileState>(), emitsDone]));
      expect(() => scheduler.schedule(planOf(1)), returnsNormally); // no throw past a closed stream
    });
  });

  group('ReconcileScheduler bookkeeping', () {
    test('the pending count is the queue, and no phase rewrites it', () async {
      final scheduler = ReconcileScheduler();
      final states = <ReconcileState>[];
      final subscription = scheduler.state.listen(states.add);

      scheduler
        ..schedule(planOf(2)) // one plan of two actions: pending counts PLANS, so 1
        ..schedule(planOf(1)); // a second plan: 2

      expect(scheduler.currentState.pendingActions, 2);

      scheduler.next(); // the first plan leaves the queue
      expect(scheduler.currentState.pendingActions, 1);

      scheduler.start(); // running it must not overwrite the queue's count
      expect(scheduler.currentState.running, isTrue);
      expect(scheduler.currentState.pendingActions, 1); // the second plan still waits

      scheduler.complete();
      expect(scheduler.currentState.completed, isTrue);
      expect(scheduler.currentState.pendingActions, 1); // and a finish does not blank the ledger

      await Future<void>.delayed(Duration.zero);
      final pendingCounts = states.map((s) => s.pendingActions).toList();
      expect(pendingCounts, [0, 1, 2, 1, 1, 1]); // the seed, then the queue's truth throughout

      await subscription.cancel();
    });

    test('a failure keeps the queue visible too', () {
      final scheduler = ReconcileScheduler()
        ..schedule(planOf(1))
        ..schedule(planOf(1))
        ..next()
        ..start()
        ..fail();

      expect(scheduler.currentState.failed, isTrue);
      expect(scheduler.currentState.running, isFalse);
      expect(scheduler.currentState.pendingActions, 1);
    });
  });
}
