import 'dart:async';
import 'package:media_core/src/models/reconciler/library.dart';
import 'package:media_core/src/reconciler/reconcile_queue.dart';
import 'package:rxdart/rxdart.dart';

/// Schedules reconciliation plans.
///
/// [ReconcileScheduler] only manages execution order.
/// It does not execute reconciliation actions.
///
/// Responsibilities:
///
/// - queue reconciliation plans
/// - provide plans in execution order
/// - track scheduler state
/// - track pending plan count
/// - report reconciliation progress
///
/// It does not:
///
/// - execute reconciliation actions
/// - modify player state
/// - manage sessions
/// - coordinate platform resources
///
/// Those responsibilities belong to:
///
/// - Coordinator
/// - Controller
/// - SessionManager
final class ReconcileScheduler {
  /// Creates a reconcile scheduler.
  ReconcileScheduler();

  final ReconcileQueue _queue = ReconcileQueue();

  final BehaviorSubject<ReconcileState> _stateSubject = BehaviorSubject<ReconcileState>.seeded(ReconcileState.of());

  /// Current scheduler state stream.
  ///
  /// This is a hot, replaying stream whose latest value is available to
  /// subscribers.
  Stream<ReconcileState> get state {
    return _stateSubject.stream;
  }

  /// Current scheduler state.
  ReconcileState get currentState {
    return _stateSubject.value;
  }

  /// Number of queued reconciliation plans.
  int get length {
    return _queue.length;
  }

  /// Whether the scheduler has pending plans.
  bool get hasPending {
    return _queue.isNotEmpty;
  }

  /// Adds a reconciliation plan to the queue.
  ///
  /// Empty plans are ignored because they contain no work to schedule.
  void schedule(ReconcilePlan plan) {
    if (plan.isEmpty) {
      return;
    }

    _queue.add(plan);

    _syncPending();
  }

  /// Takes the next reconciliation plan from the queue.
  ///
  /// Returns `null` when there are no pending plans.
  ReconcilePlan? next() {
    final plan = _queue.poll();

    _syncPending();

    return plan;
  }

  /// Marks reconciliation as started.
  ///
  /// The published pending count stays the queue's length: the plan now
  /// running has already left the queue, and its length must not overwrite
  /// the number of plans still waiting.
  void start() {
    _update(currentState.rebuild((builder) => builder..running = true));
  }

  /// Marks the current reconciliation as completed.
  ///
  /// The queue keeps its voice: plans still waiting stay counted, instead
  /// of the stream declaring an empty ledger while work sits queued.
  void complete() {
    _update(
      currentState.rebuild(
        (builder) => builder
          ..running = false
          ..completed = true,
      ),
    );
  }

  /// Marks the current reconciliation as failed.
  ///
  /// Pending counts survive a failure, for the same reason as [complete].
  void fail() {
    _update(
      currentState.rebuild(
        (builder) => builder
          ..running = false
          ..failed = true,
      ),
    );
  }

  /// Clears all pending reconciliation plans.
  void clear() {
    _queue.clear();

    _update(ReconcileState.of());
  }

  /// Republishes the queue's length as the pending count.
  void _syncPending() {
    _update(currentState.rebuild((builder) => builder..pendingActions = _queue.length));
  }

  /// Updates the scheduler state.
  void _update(ReconcileState value) {
    if (_stateSubject.isClosed) {
      return;
    }

    _stateSubject.add(value);
  }

  /// Releases scheduler resources.
  ///
  /// The scheduler owns the reconciliation queue and its state stream, so
  /// those resources are released during disposal.
  Future<void> dispose() async {
    _queue.clear();

    await _stateSubject.close();
  }
}
