import 'dart:async';

import 'package:media_core/src/models/preload/library.dart';
import 'package:media_core/src/preload/preload_request.dart';
import 'package:media_core/src/preload/preload_scheduler.dart';
import 'package:media_core/src/preload/preload_task.dart';
import 'package:media_core_memory/media_core_memory.dart';
import 'package:rxdart/rxdart.dart';

/// Manages preload lifecycle.
final class PreloadManager {
  /// Creates an empty preload manager.
  PreloadManager();

  final PreloadScheduler _scheduler = PreloadScheduler();

  final Map<String, PreloadTask> _tasks = {};

  final BehaviorSubject<PreloadMetrics> _metricsSubject = BehaviorSubject.seeded(PreloadMetrics.of());

  /// A stream of preload statistics, emitting whenever a task changes state.
  Stream<PreloadMetrics> get metrics => _metricsSubject.stream;

  /// The most recent preload statistics.
  PreloadMetrics get currentMetrics => _metricsSubject.value;

  /// The number of tasks currently tracked.
  int get count => _tasks.length;

  /// Ledger of the sources being preloaded.
  ///
  /// A preload is an open stream the viewer has not asked for yet: it is the
  /// first thing that should give up under memory pressure, and this is how a
  /// report shows it exists.
  /// This instance's key in the shared account.
  late final String _memoryKey = memoryContributorKey(this);

  final MemoryAccount _memory = MediaCoreMemory.of(MemoryModule.preload);

  /// Registers [request] as a new preload task and schedules it.
  void add(PreloadRequest request) {
    final task = PreloadTask(sourceId: request.sourceId, priority: request.priority);

    // Re-adding a source replaces its task rather than queueing a second one:
    // both would run, double the memory estimate, and the orphan could not be
    // forgotten (removal is identity-based).
    final existing = _tasks[request.sourceId.value];
    var total = currentMetrics.total + 1;

    if (existing != null) {
      _scheduler.remove(existing);
      // The superseded task leaves the ledger here; stamp it cancelled so a
      // host still holding it sees a finished request instead of one stuck
      // in pending forever.
      existing.cancel();
      total = currentMetrics.total;
    }

    _tasks[request.sourceId.value] = task;

    _scheduler.add(task);

    _updateMetrics(total: total);

    _reportMemory();
  }

  /// Takes the next scheduled task to run, or `null` when none is queued.
  PreloadTask? next() {
    return _scheduler.next();
  }

  /// Marks [task] as successfully completed and drops it from the ledger.
  ///
  /// Only a task the ledger still tracks moves the counters: a task that was
  /// superseded by a re-add, or one this manager never knew, gets its
  /// terminal stamp but no count — otherwise completed, failed and cancelled
  /// could outgrow [PreloadMetrics.total] and push the success rate past 1.
  void complete(PreloadTask task) {
    task.complete();

    if (!_forget(task)) {
      return;
    }

    _updateMetrics(completed: currentMetrics.completed + 1);

    _reportMemory();
  }

  /// Marks [task] as failed and drops it from the ledger.
  ///
  /// Counting follows the same tracked-only rule as [complete].
  void fail(PreloadTask task) {
    task.fail();

    if (!_forget(task)) {
      return;
    }

    _updateMetrics(failed: currentMetrics.failed + 1);

    _reportMemory();
  }

  /// Marks [task] as cancelled and drops it from the ledger.
  ///
  /// Counting follows the same tracked-only rule as [complete].
  void cancel(PreloadTask task) {
    task.cancel();

    if (!_forget(task)) {
      return;
    }

    _updateMetrics(cancelled: currentMetrics.cancelled + 1);

    _reportMemory();
  }

  /// Drops a finished task from the open-preload ledger.
  ///
  /// Returns whether the task was actually tracked: an untracked task (never
  /// added, or already superseded by a re-add) leaves the counters alone.
  ///
  /// [_reportMemory] multiplies the open count by a per-stream estimate, so a
  /// task left behind after it completed, failed or was cancelled keeps
  /// claiming memory nobody holds — and the shared account is what other
  /// modules read when they decide whether to shed work.
  bool _forget(PreloadTask task) {
    final before = _tasks.length;
    _tasks.removeWhere((_, candidate) => identical(candidate, task));
    return _tasks.length != before;
  }

  /// Reports the preloads still open.
  void _reportMemory() {
    _memory.report(
      _memoryKey,
      items: _tasks.length,
      bytes: _tasks.length * MemoryEstimates.videoStream720p,
      note: '${_tasks.length} preloading source(s)',
    );
  }

  void _updateMetrics({int? total, int? completed, int? failed, int? cancelled}) {
    // A null argument here means "this counter did not move", so it has
    // to read the current value; assigning null to the builder would
    // clear a count nobody asked to clear.
    _metricsSubject.add(
      PreloadMetrics.of(
        total: total ?? currentMetrics.total,
        completed: completed ?? currentMetrics.completed,
        failed: failed ?? currentMetrics.failed,
        cancelled: cancelled ?? currentMetrics.cancelled,
      ),
    );
  }

  /// Releases the scheduler, ledger, memory claim and metrics stream.
  Future<void> dispose() async {
    _scheduler.clear();

    _tasks.clear();

    _memory.withdraw(_memoryKey);

    await _metricsSubject.close();
  }
}
