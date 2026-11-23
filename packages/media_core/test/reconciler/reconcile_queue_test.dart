import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/core/state/player_status.dart';
import 'package:media_core/src/models/reconciler/library.dart';
import 'package:media_core/src/reconciler/reconcile_queue.dart';

/// The reconcile queue: a FIFO of plans that quietly drops empty ones.
/// The pins cover the order, the drop and the poll contract — the plan
/// model itself has its own suite.
void main() {
  // Distinguishable plans: each carries a different transition.
  ReconcilePlan plan(PlayerStatus from, PlayerStatus to) => ReconcilePlan.of(
    actions: <ReconcileAction>[ReconcileAction.changeState(from: from, to: to)],
  );

  group('ReconcileQueue', () {
    test('a fresh queue answers empty and polls nothing', () {
      final queue = ReconcileQueue();

      expect(queue.isEmpty, isTrue);
      expect(queue.isNotEmpty, isFalse);
      expect(queue.length, 0);
      expect(queue.poll(), isNull);
    });

    test('adding an empty plan changes nothing', () {
      final queue = ReconcileQueue()..add(ReconcilePlan.empty());

      expect(queue.isEmpty, isTrue, reason: 'an empty plan is not worth queueing');
      expect(queue.length, 0);
    });

    test('plans come out in the order they went in', () {
      final first = plan(PlayerStatus.idle, PlayerStatus.playing);
      final second = plan(PlayerStatus.playing, PlayerStatus.paused);
      final queue = ReconcileQueue()
        ..add(first)
        ..add(second);

      expect(queue.length, 2);
      expect(queue.poll(), first, reason: 'oldest first');
      expect(queue.poll(), second);
      expect(queue.isEmpty, isTrue);
    });

    test('clear empties the queue without ceremony', () {
      final queue = ReconcileQueue()
        ..add(plan(PlayerStatus.idle, PlayerStatus.ready))
        ..clear();

      expect(queue.isEmpty, isTrue);
      expect(queue.poll(), isNull);
    });
  });
}
