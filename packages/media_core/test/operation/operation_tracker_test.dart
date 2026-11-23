import 'dart:async' show unawaited;

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/identity/operation_id.dart';
import 'package:media_core/src/operation/operation.dart';
import 'package:media_core/src/operation/operation_state.dart';
import 'package:media_core/src/operation/operation_tracker.dart';
import 'package:media_core/src/operation/operation_type.dart';

void main() {
  Operation op(String value, {OperationState state = OperationState.created}) =>
      Operation(id: OperationId(value), type: OperationType.play, state: state);

  group('lifecycle marks', () {
    test('a mark advances the snapshot and records its step', () {
      final tracker = OperationTracker();
      addTearDown(tracker.dispose);

      final created = op('a');
      tracker.track(created);

      final started = tracker.markStarted(created);
      expect(started.state, OperationState.running);
      expect(started.startedAt, isNotNull);

      final completed = tracker.markCompleted(started, completedAt: DateTime.utc(2026, 1, 1, 12));
      expect(completed.state, OperationState.completed);
      expect(completed.hasCompleted, isTrue);
      expect(tracker.find(OperationId('a')), same(completed)); // the latest wins
      expect(tracker.historyFor(OperationId('a')), hasLength(3)); // every step kept

      // an illegal step is refused and records nothing
      expect(() => tracker.markStarted(completed), throwsStateError);
      expect(tracker.historyFor(OperationId('a')), hasLength(3));
    });

    test('a failure and a cancellation are terminal, with their timestamps', () {
      final tracker = OperationTracker();
      addTearDown(tracker.dispose);

      final stamp = DateTime.utc(2026, 3, 4);
      final started = tracker.markStarted(op('a')); // a failure needs a running step first
      final failed = tracker.markFailed(started, completedAt: stamp);
      expect(failed.completedAt, stamp);
      expect(failed.isTerminal, isTrue);

      final cancelled = tracker.markCancelled(op('b'), completedAt: stamp); // created may cancel
      expect(cancelled.state, OperationState.cancelled);
      expect(tracker.terminalCount, 2);
    });
  });

  group('streams', () {
    test('every record emits, and the latest replays', () async {
      final tracker = OperationTracker();
      addTearDown(tracker.dispose);

      final seen = <Operation>[];
      final subscription = tracker.operations.listen(seen.add);

      tracker
        ..track(op('a'))
        ..track(op('b', state: OperationState.running));

      await Future<void>.delayed(Duration.zero); // the subject delivers in a microtask
      expect(seen, hasLength(2));
      expect(tracker.currentOperation?.id.value, 'b'); // the latest replayed

      unawaited(subscription.cancel());
    });

    test('untracking everything hands the current seat back', () {
      final tracker = OperationTracker();
      addTearDown(tracker.dispose);

      tracker.track(op('a'));
      expect(tracker.currentOperation, isNotNull);

      tracker.untrack(OperationId('a'));
      expect(tracker.currentOperation, isNull);
      expect(tracker.isEmpty, isTrue);
      expect(tracker.historyFor(OperationId('a')), hasLength(1)); // history preserved
    });
  });

  group('update discipline', () {
    test('an update of a stranger is refused, and a batch is all or nothing', () {
      final tracker = OperationTracker();
      addTearDown(tracker.dispose);

      tracker.track(op('a'));

      expect(() => tracker.update(op('ghost')), throwsStateError);
      expect(() => tracker.updateAll([op('a', state: OperationState.running), op('ghost')]), throwsStateError);
      expect(tracker.history, hasLength(1)); // nothing of the batch landed
      expect(tracker.find(OperationId('a'))!.state, OperationState.created);
    });
  });

  group('history cap', () {
    test('the oldest snapshot falls off the head of the history', () {
      final tracker = OperationTracker(maxHistory: 3);
      addTearDown(tracker.dispose);

      tracker
        ..track(op('one'))
        ..track(op('two'))
        ..track(op('three'))
        ..track(op('four'))
        ..track(op('five'));

      expect(tracker.historyCount, 3); // the cap holds
      expect(tracker.firstHistoryFor(OperationId('one')), isNull); // the head fell off
      expect(tracker.latestHistoryFor(OperationId('five'))?.id.value, 'five');
      expect(tracker.trackedCount, 5); // the cap trims history, not the tracking
    });

    test('clearing history keeps the tracked operations', () {
      final tracker = OperationTracker(maxHistory: 3);
      addTearDown(tracker.dispose);

      tracker
        ..track(op('one'))
        ..track(op('two'))
        ..track(op('three'))
        ..track(op('four'))
        ..clearHistoryFor(OperationId('one'));

      expect(tracker.historyFor(OperationId('one')), isEmpty);
      expect(tracker.find(OperationId('one')), isNotNull); // the tracked row stays

      tracker.clearHistory();
      expect(tracker.history, isEmpty);
      expect(tracker.trackedCount, 4); // the tracking is not the history
    });
  });

  group('untracking', () {
    test('only a terminal operation leaves through untrackTerminal', () {
      final tracker = OperationTracker();
      addTearDown(tracker.dispose);

      tracker
        ..track(op('created'))
        ..track(op('running', state: OperationState.running))
        ..track(op('done', state: OperationState.completed));

      expect(tracker.untrackTerminal(), 1);
      expect(tracker.contains(OperationId('done')), isFalse);
      expect(tracker.contains(OperationId('created')), isTrue);
      expect(tracker.contains(OperationId('running')), isTrue);
    });

    test('untracking one of several keeps the current seat', () {
      final tracker = OperationTracker();
      addTearDown(tracker.dispose);

      tracker
        ..track(op('a'))
        ..track(op('b'));

      final removed = tracker.untrack(OperationId('a'));
      expect(removed?.id.value, 'a');
      expect(tracker.contains(OperationId('b')), isTrue);
      expect(tracker.currentOperation?.id.value, 'b'); // the last recorded still sits
    });

    test('untrackWhere takes its matches and counts them', () {
      final tracker = OperationTracker();
      addTearDown(tracker.dispose);

      tracker
        ..track(op('one'))
        ..track(op('two'))
        ..track(op('three'));

      expect(tracker.untrackWhere((operation) => operation.id.value.endsWith('e')), 2); // one, three
      expect(tracker.trackedIds.map((id) => id.value), ['two']);
    });

    test('reset clears both ledgers, and dispose silences the tracker', () {
      final tracker = OperationTracker()
        ..track(op('a'))
        ..track(op('b'))
        ..reset();

      expect(tracker.isEmpty, isTrue);
      expect(tracker.history, isEmpty);

      tracker.dispose();
      expect(tracker.isDisposed, isTrue);
      expect(() => tracker.track(op('c')), throwsStateError);
      expect(tracker.clear, returnsNormally);
      expect(tracker.reset, returnsNormally);
      expect(() => tracker.untrack(OperationId('a')), returnsNormally);
    });
  });
}
