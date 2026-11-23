import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/task/definition/player_task.dart';
import 'package:media_core/src/task/definition/task_state.dart';
import 'package:media_core/src/task/descriptor/task_id.dart';
import 'package:media_core/src/task/descriptor/task_priority.dart';
import 'package:media_core/src/task/descriptor/task_type.dart';
import 'package:media_core/src/task/manager/task_queue.dart';
import 'package:media_core/src/task/manager/task_scheduler.dart';

PlayerTask queuedTask(
  String id, {
  TaskPriority priority = TaskPriority.normal,
  DateTime? queuedAt,
  DateTime? createdAt,
}) {
  return PlayerTask.queued(
    id: TaskId(id),
    type: TaskType.play,
    priority: priority,
    queuedAt: queuedAt,
    createdAt: createdAt,
  );
}

void main() {
  group('TaskQueue ordering', () {
    test('a fresh queue only holds queued tasks', () {
      final queue = TaskQueue(
        tasks: [
          queuedTask('a'),
          PlayerTask.created(id: TaskId('created'), type: TaskType.play), // wrong state
          PlayerTask.completed(id: TaskId('done'), type: TaskType.play), // wrong state
        ],
      );

      expect(queue.length, 1);
      expect(queue.first!.id, TaskId('a'));
    });

    test('higher priority cuts in line', () {
      final queue = TaskQueue(
        tasks: [
          queuedTask('normal'),
          queuedTask('urgent', priority: TaskPriority.highest),
          queuedTask('mild', priority: TaskPriority.high),
        ],
      );

      expect(queue.tasks.map((task) => task.id.value), ['urgent', 'mild', 'normal']);
    });

    test('same priority honors first queued', () {
      final queue = TaskQueue(
        tasks: [
          queuedTask('late', queuedAt: DateTime(2026, 3, 1, 10, 5)),
          queuedTask('early', queuedAt: DateTime(2026, 3, 1, 10)),
        ],
      );

      expect(queue.tasks.map((task) => task.id.value), ['early', 'late']);
    });

    test('same priority and queue time honors creation time', () {
      final queue = TaskQueue(
        tasks: [
          queuedTask('reborn', queuedAt: DateTime(2026), createdAt: DateTime(2026, 3, 2)),
          queuedTask('original', queuedAt: DateTime(2026), createdAt: DateTime(2026, 3)),
        ],
      );

      expect(queue.tasks.map((task) => task.id.value), ['original', 'reborn']);
    });

    test('a task without a queue stamp waits behind stamped ones', () {
      final queue = TaskQueue(
        tasks: [
          queuedTask('unstamped'),
          queuedTask('stamped', queuedAt: DateTime(2026)),
        ],
      );

      expect(queue.tasks.map((task) => task.id.value), ['stamped', 'unstamped']);
    });

    test('equal rows settle on the smaller id', () {
      final queue = TaskQueue(tasks: [queuedTask('b'), queuedTask('a')]);

      expect(queue.tasks.map((task) => task.id.value), ['a', 'b']);
    });
  });

  group('TaskQueue membership', () {
    test('add replaces the stale copy of the same id', () {
      final queue = TaskQueue().add(queuedTask('a', priority: TaskPriority.low));

      final replaced = queue.add(queuedTask('a', priority: TaskPriority.highest));

      expect(replaced.length, 1);
      expect(replaced.first!.priority, TaskPriority.highest);
    });

    test('add refuses non-queued tasks', () {
      final created = PlayerTask.created(id: TaskId('a'), type: TaskType.play);

      expect(() => TaskQueue().add(created), throwsStateError);
    });

    test('addAll folds every task in', () {
      final queue = TaskQueue().addAll([queuedTask('a'), queuedTask('b')]);

      expect(queue.length, 2);
    });

    test('take removes the head and reports it', () {
      final queue = TaskQueue(tasks: [queuedTask('first'), queuedTask('second')]);

      final result = queue.take();

      expect(result.hasTask, isTrue);
      expect(result.task!.id, TaskId('first'));
      expect(result.queue.tasks.map((task) => task.id.value), ['second']);
    });

    test('take on an empty queue answers an empty result', () {
      final result = TaskQueue().take();

      expect(result.isEmpty, isTrue);
      expect(result.task, isNull);
    });

    test('remove answers the removed task or the original queue', () {
      final queue = TaskQueue(tasks: [queuedTask('a'), queuedTask('b')]);

      final removed = queue.remove(TaskId('a'));

      expect(removed.task!.id, TaskId('a'));
      expect(removed.queue.length, 1);

      final missing = queue.remove(TaskId('nope'));

      expect(missing.isEmpty, isTrue);
      expect(missing.queue, same(queue)); // untouched is identical
    });

    test('without, removeWhere and clear shrink the queue', () {
      final queue = TaskQueue(tasks: [queuedTask('a'), queuedTask('b'), queuedTask('c')]);

      expect(queue.without(TaskId('b')).tasks.map((task) => task.id.value), ['a', 'c']);

      final filtered = queue.removeWhere((task) => task.priority == TaskPriority.normal);

      expect(filtered, isEmpty);

      final untouched = queue.removeWhere((task) => false);

      expect(untouched, same(queue)); // nothing matched, nothing rebuilt

      final cleared = queue.clear();

      expect(cleared, isEmpty);

      final empty = TaskQueue();

      expect(empty.clear(), same(empty)); // an empty queue clears to itself
    });

    test('queries read the queue', () {
      final queue = TaskQueue(
        tasks: [
          queuedTask('a', priority: TaskPriority.high),
          queuedTask('b'),
          queuedTask('c', priority: TaskPriority.high),
        ],
      );

      expect(queue.contains(TaskId('b')), isTrue);
      expect(queue.contains(TaskId('z')), isFalse);
      expect(queue.find(TaskId('c'))!.id, TaskId('c'));
      // Order after sorting: a and c share high priority and settle by id,
      // leaving normal-priority b at the back.
      expect(queue.tasks.map((task) => task.id.value), ['a', 'c', 'b']);
      expect(queue.indexOf(TaskId('b')), 2);
      expect(queue.indexOf(TaskId('z')), -1);
      expect(queue.any((task) => task.priority == TaskPriority.high), isTrue);
      expect(queue.every((task) => task.isQueued), isTrue);
      expect(queue.byPriority(TaskPriority.high), hasLength(2));
      expect(queue.byMinimumPriority(TaskPriority.high), hasLength(2));
      expect(queue.byState(TaskState.queued), hasLength(3));
      expect(queue.hasPriority(TaskPriority.normal), isTrue);
      expect(queue.countPriority(TaskPriority.high), 2);
      expect(queue.countWhere((task) => task.id == TaskId('a')), 1);
      expect(queue.withMinimumPriority(TaskPriority.high), hasLength(2));
      expect(queue.hasMinimumPriority(TaskPriority.highest), isFalse);
      expect(queue.where((task) => task.priority == TaskPriority.high), hasLength(2));
      expect(queue[0].id, TaskId('a'));
      expect(queue.first!.id, TaskId('a'));
      expect(queue.last!.id, TaskId('b'));
    });

    test('reorder keeps a small queue and re-sorts a bigger one', () {
      final single = TaskQueue(tasks: [queuedTask('a')]);

      expect(single.reorder(), same(single));

      // Priority changed on a copy inside a bigger queue: rebuild restores
      // the canonical order.
      final stale = TaskQueue(
        tasks: [
          queuedTask('a', priority: TaskPriority.high),
          queuedTask('b'),
        ],
      );
      final demoted = stale.replace(
        PlayerTask.queued(
          id: TaskId('a'),
          type: TaskType.play,
          priority: TaskPriority.lowest,
          queuedAt: DateTime(2026),
        ),
      );

      expect(demoted.tasks.map((task) => task.id.value), ['b', 'a']);
    });

    test('queues with the same rows are one value', () {
      final a = TaskQueue(tasks: [queuedTask('a'), queuedTask('b')]);
      final b = TaskQueue(tasks: [queuedTask('a'), queuedTask('b')]);

      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a.toList(), same(a.tasks)); // the immutable list is the queue's own
      expect(a.isSingle, isFalse);
      expect(TaskQueue(tasks: [queuedTask('a')]).isSingle, isTrue);
    });
  });

  group('TaskQueueResult', () {
    test('the result names its queue and task', () {
      final queue = TaskQueue();
      final empty = TaskQueueResult.empty(queue);

      expect(empty.queue, same(queue));
      expect(empty.hasTask, isFalse);
      expect(empty.toString(), contains('hasTask: false'));
    });
  });

  group('TaskScheduler scheduling', () {
    test('the concurrency limit must be positive', () {
      expect(() => TaskScheduler(maxConcurrentTasks: 0), throwsArgumentError);
      expect(() => TaskScheduler(maxConcurrentTasks: -1), throwsArgumentError);
    });

    test('schedule accepts queued tasks only and refuses duplicates', () {
      final scheduler = TaskScheduler();
      final created = PlayerTask.created(id: TaskId('a'), type: TaskType.play);

      expect(() => scheduler.schedule(created), throwsStateError); // wrong state

      expect(scheduler.schedule(queuedTask('a')), isTrue);
      expect(scheduler.schedule(queuedTask('a', priority: TaskPriority.high)), isFalse); // same id queued
    });

    test('scheduleOrReplace swaps the queued copy but never a running one', () {
      final scheduler = TaskScheduler(maxConcurrentTasks: 2)..schedule(queuedTask('a', priority: TaskPriority.low));

      expect(scheduler.scheduleOrReplace(queuedTask('a', priority: TaskPriority.highest)), isTrue);
      expect(scheduler.find(TaskId('a'))!.priority, TaskPriority.highest);

      final running = scheduler.takeNext()!;

      expect(running.isRunning, isTrue);
      expect(scheduler.scheduleOrReplace(queuedTask('a')), isFalse); // running is untouchable
    });

    test('scheduleAll counts only the accepted rows', () {
      final scheduler = TaskScheduler();

      final count = scheduler.scheduleAll([queuedTask('a'), queuedTask('a'), queuedTask('b')]);

      expect(count, 2);
      expect(scheduler.queuedCount, 2);
    });

    test('takeNext respects the queue order and the capacity', () {
      final scheduler = TaskScheduler()
        ..scheduleAll([
          queuedTask('low', priority: TaskPriority.low),
          queuedTask('top', priority: TaskPriority.highest),
        ]);

      final first = scheduler.takeNext();

      expect(first!.id, TaskId('top'));
      expect(first.startedAt, isNotNull);
      expect(scheduler.isRunning(TaskId('top')), isTrue);
      expect(scheduler.runningCount, 1);
      expect(scheduler.hasCapacity, isFalse);

      expect(scheduler.takeNext(), isNull); // no slot left, queue still holds one
      expect(scheduler.queuedCount, 1);

      scheduler.release(first.id);

      final second = scheduler.takeNext();

      expect(second!.id, TaskId('low'));
    });

    test('takeNext on an empty queue is a quiet null', () {
      expect(TaskScheduler().takeNext(), isNull);
    });

    test('release answers whether a slot was actually held', () {
      final scheduler = TaskScheduler()..schedule(queuedTask('a'));

      expect(scheduler.release(TaskId('a')), isFalse); // queued, not running

      scheduler.takeNext();

      expect(scheduler.release(TaskId('a')), isTrue);
      expect(scheduler.release(TaskId('a')), isFalse);
    });

    test('queue management answers its bookkeeping', () {
      final scheduler = TaskScheduler()..scheduleAll([queuedTask('a'), queuedTask('b')]);

      expect(scheduler.unschedule(TaskId('a'))!.id, TaskId('a'));
      expect(scheduler.unschedule(TaskId('a')), isNull);

      scheduler.schedule(queuedTask('c'));
      expect(scheduler.removeWhere((task) => task.id == TaskId('c')), 1);
      expect(scheduler.removeWhere((task) => false), 0);

      scheduler
        ..scheduleAll([queuedTask('x'), queuedTask('y')])
        ..clearQueue();

      expect(scheduler.hasQueuedTasks, isFalse);
    });

    test('lookup reads queue and running set', () {
      final scheduler = TaskScheduler(maxConcurrentTasks: 2)
        ..scheduleAll([queuedTask('a'), queuedTask('b')])
        ..takeNext();

      expect(scheduler.find(TaskId('b'))!.id, TaskId('b'));
      expect(scheduler.findRunning(TaskId('a'))!.id, TaskId('a'));
      expect(scheduler.findAny(TaskId('a'))!.isRunning, isTrue);
      expect(scheduler.findAny(TaskId('b'))!.isQueued, isTrue);
      expect(scheduler.findAny(TaskId('z')), isNull);
      expect(scheduler.isQueued(TaskId('b')), isTrue);
      expect(scheduler.isRunning(TaskId('b')), isFalse);
      expect(scheduler.runningTaskIds, [TaskId('a')]);

      final all = scheduler.allTasks;

      // Queued tasks lead the list; running tasks follow.
      expect(all.first.isQueued, isTrue);
      expect(all.last.isRunning, isTrue);
    });

    test('dispose clears the books and guards, but release stays safe', () {
      final scheduler = TaskScheduler(maxConcurrentTasks: 2)..schedule(queuedTask('a'));
      final running = scheduler.takeNext()!;

      scheduler
        ..dispose()
        ..dispose(); // idempotent

      expect(scheduler.isDisposed, isTrue);
      expect(scheduler.canSchedule, isFalse);
      expect(scheduler.queuedCount, 0);
      expect(scheduler.runningCount, 0);

      expect(scheduler.release(running.id), isFalse); // books cleared; safe after dispose

      expect(() => scheduler.schedule(queuedTask('b')), throwsStateError);
      expect(scheduler.takeNext, throwsStateError);
      expect(() => scheduler.find(TaskId('a')), throwsStateError);
      expect(() => scheduler.queuedTasks, throwsStateError);
    });

    test('reset clears the queue but honors running slots', () {
      final scheduler = TaskScheduler(maxConcurrentTasks: 2)..scheduleAll([queuedTask('a'), queuedTask('b')]);
      final running = scheduler.takeNext()!;

      scheduler.reset();

      expect(scheduler.queuedCount, 0);
      expect(scheduler.runningCount, 1); // the slot outlives the reset
      expect(scheduler.findRunning(running.id), isNotNull);
    });
  });
}
