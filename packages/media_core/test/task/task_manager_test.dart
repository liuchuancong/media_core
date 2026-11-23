import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/task/definition/player_task.dart';
import 'package:media_core/src/task/definition/task_state.dart';
import 'package:media_core/src/task/descriptor/task_id.dart';
import 'package:media_core/src/task/descriptor/task_priority.dart';
import 'package:media_core/src/task/descriptor/task_type.dart';
import 'package:media_core/src/task/manager/task_manager.dart';
import 'package:media_core/src/task/manager/task_scheduler.dart';
import 'package:media_core/src/task/task_errors.dart';

PlayerTask queuedTask(String id, {TaskPriority priority = TaskPriority.normal}) {
  return PlayerTask.queued(id: TaskId(id), type: TaskType.play, priority: priority);
}

void main() {
  group('TaskManager construction', () {
    test('the concurrency limit must be positive', () {
      expect(() => TaskManager(maxConcurrentTasks: 0), throwsArgumentError);
    });

    test('an injected scheduler must agree on the limit', () {
      expect(() => TaskManager(scheduler: TaskScheduler(maxConcurrentTasks: 2)), throwsArgumentError);

      final manager = TaskManager(scheduler: TaskScheduler(maxConcurrentTasks: 2), maxConcurrentTasks: 2);

      expect(manager.maxConcurrentTasks, 2);
    });
  });

  group('TaskManager registry', () {
    test('create registers a fresh task and refuses duplicates', () {
      final manager = TaskManager();

      final task = manager.create(id: TaskId('a'), type: TaskType.open);

      expect(task.isCreated, isTrue);
      expect(manager.contains(TaskId('a')), isTrue);
      expect(manager.get(TaskId('a')), same(task));
      expect(manager.length, 1);

      expect(() => manager.create(id: TaskId('a'), type: TaskType.open), throwsStateError);
    });

    test('createAndQueue walks created to queued in one step', () {
      final manager = TaskManager();

      final task = manager.createAndQueue(id: TaskId('a'), type: TaskType.open);

      expect(task.isQueued, isTrue);
      expect(manager.queuedCount, 1);
      expect(manager.hasQueuedTasks, isTrue);
    });

    test('register files created and queued tasks, refusing duplicates and running ones', () {
      final manager = TaskManager();

      expect(manager.register(PlayerTask.created(id: TaskId('a'), type: TaskType.play)), isTrue);
      expect(manager.register(PlayerTask.created(id: TaskId('a'), type: TaskType.play)), isFalse); // duplicate

      expect(manager.register(queuedTask('b')), isTrue);
      expect(manager.queuedCount, 1);

      expect(
        () => manager.register(PlayerTask.running(id: TaskId('r'), type: TaskType.play)),
        throwsStateError, // a running task must earn its slot through the scheduler
      );
    });

    test('registerOrReplace answers the previous task and unschedules stale copies', () {
      final manager = TaskManager()..register(queuedTask('a', priority: TaskPriority.low));

      final previous = manager.registerOrReplace(queuedTask('a', priority: TaskPriority.highest));

      expect(previous!.id, TaskId('a'));
      expect(manager.get(TaskId('a'))!.priority, TaskPriority.highest);
      expect(manager.queuedCount, 1); // one entry, refreshed

      // A non-queued replacement drops the stale queued copy.
      manager.registerOrReplace(manager.get(TaskId('a'))!.cancel());

      expect(manager.queuedCount, 0);
      expect(manager.get(TaskId('a'))!.isCancelled, isTrue);
    });

    test('registerOrReplace refuses to touch a running slot', () {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);
      unawaited(manager.execute((task) => 'done'));

      expect(() => manager.registerOrReplace(queuedTask('a')), throwsStateError);
    });

    test('queries slice the registry', () {
      final manager = TaskManager()
        ..createAndQueue(id: TaskId('a'), type: TaskType.play)
        ..create(id: TaskId('b'), type: TaskType.pause, priority: TaskPriority.high);

      expect(manager.byType(TaskType.play), hasLength(1));
      expect(manager.byState(TaskState.created), hasLength(1));
      expect(manager.byPriority(TaskPriority.high), hasLength(1));
      expect(manager.where((task) => task.isQueued), hasLength(1));
      expect(manager.activeTasks, hasLength(1));
      expect(manager.pendingTasks, hasLength(2));
      expect(manager.terminalTasks, isEmpty);
      expect(manager.snapshot, hasLength(2));
      expect(manager.isEmpty, isFalse);
    });

    test('queue() moves created tasks and refuses terminal or running ones', () {
      final manager = TaskManager()..create(id: TaskId('a'), type: TaskType.play);

      expect(manager.queue(TaskId('a')), isTrue);
      expect(manager.queue(TaskId('a')), isTrue); // already queued: refreshed, still true

      final done = manager.get(TaskId('a'))!.start().complete();

      manager.update(done);
      expect(manager.queue(TaskId('a')), isFalse); // terminal tasks never queue
      expect(() => manager.queue(TaskId('ghost')), throwsStateError); // unregistered ids are not a queue question
    });
  });

  group('TaskManager update', () {
    test('update replaces a registered non-running task', () {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      final demoted = queuedTask('a', priority: TaskPriority.lowest);

      expect(manager.update(demoted), isTrue);
      expect(manager.get(TaskId('a'))!.priority, TaskPriority.lowest);
    });

    test('update refuses unregistered and running tasks', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      expect(manager.update(queuedTask('ghost')), isFalse);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'done';
      });

      expect(manager.update(queuedTask('a')), isFalse); // running slots are final

      gate.complete();
      await execution;
    });
  });

  group('TaskManager execute', () {
    test('a completed run lands in the registry and frees the slot', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'payload';
      });

      // The synchronous head of execute has already claimed the slot.
      expect(manager.runningCount, 1);
      expect(manager.get(TaskId('a'))!.isRunning, isTrue);

      gate.complete();

      final done = await execution;

      expect(done!.isCompleted, isTrue);
      expect(done.result, 'payload');
      expect(manager.get(TaskId('a')), same(done));
      expect(manager.runningCount, 0);
      expect(manager.completedCount, 1);
    });

    test('a thrown handler becomes a TaskExecutionFailure with the failed task', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      final execution = manager.execute((task) async => throw StateError('boom'));

      await expectLater(execution, throwsA(isA<TaskExecutionFailure>()));

      final failed = manager.get(TaskId('a'))!;

      expect(failed.isFailed, isTrue);
      expect(failed.hasError, isTrue);
      expect(manager.runningCount, 0);
      expect(manager.failedCount, 1);
    });

    test('a cancellation requested before the run still lands the slot honestly', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      // The token is cancelled behind the manager's back, while the task is
      // still queued — the defensive pre-run branch must catch it.
      manager.createCancelToken(TaskId('a')).cancel('early');

      final result = await manager.execute((task) => 'ignored');

      expect(result!.isCancelled, isTrue);
      expect(result.error, 'early');
      expect(manager.get(TaskId('a'))!.isCancelled, isTrue);
      expect(manager.runningCount, 0);
    });

    test('a cancellation mid-run discards the handler result', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'wasted';
      });

      manager.cancel(TaskId('a'), 'mid-run');

      expect(manager.get(TaskId('a'))!.isCancelled, isTrue); // registry flips at once
      expect(manager.runningCount, 1); // but the slot stays until the handler quits

      gate.complete();

      final result = await execution;

      expect(result!.isCancelled, isTrue);
      expect(result.error, 'mid-run');
      expect(manager.runningCount, 0);
      expect(manager.cancelledCount, 1);
    });

    test('a handler that throws after cancellation reports the cancellation, not the failure', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        throw StateError('late boom');
      });

      manager.cancel(TaskId('a'), 'won the race');
      gate.complete();

      final result = await execution;

      expect(result!.isCancelled, isTrue);
      expect(result.error, 'won the race');
      expect(manager.failedCount, 0);
    });

    test('a disposal mid-run cancels the work and leaves the registry cleared', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'too late';
      });

      manager.dispose();
      gate.complete();

      final result = await execution;

      expect(result!.isCancelled, isTrue);
      expect(result.error, isA<TaskManagerDisposedError>());
      expect(manager.length, 0); // dispose emptied the registry; the late finish writes nothing back
    });

    test('an empty manager executes nothing', () async {
      final manager = TaskManager();

      expect(await manager.execute((task) => 'never'), isNull);
    });

    test('executeAvailable fills the slots and returns start-order results', () async {
      final manager = TaskManager(maxConcurrentTasks: 2)
        ..createAndQueue(id: TaskId('a'), type: TaskType.play)
        ..createAndQueue(id: TaskId('b'), type: TaskType.play)
        ..createAndQueue(id: TaskId('c'), type: TaskType.play); // third waits: no slot

      final gate = Completer<void>();
      final executions = manager.executeAvailable((task) async {
        await gate.future;
        return task.id.value;
      });

      // The synchronous heads have claimed exactly the available slots.
      expect(manager.runningCount, 2);
      expect(manager.queuedCount, 1);

      gate.complete();

      final results = await executions;

      expect(results.map((task) => task.id.value), ['a', 'b']);
      expect(manager.get(TaskId('c'))!.isQueued, isTrue); // never started
    });

    test('executeAvailable with nothing queued returns an empty list', () async {
      final manager = TaskManager();

      expect(await manager.executeAvailable((task) => 'x'), isEmpty);
    });
  });

  group('TaskManager external coordination', () {
    test('complete() finishes a running task and frees the slot', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'ignored'; // the external caller owns the outcome
      });

      final done = manager.complete(TaskId('a'), 'payload');

      expect(done!.isCompleted, isTrue);
      expect(done.result, 'payload');
      expect(manager.runningCount, 0);
      expect(manager.get(TaskId('a')), same(done));

      gate.complete();
      await execution;
    });

    test('fail() finishes a running task with an error', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'ignored';
      });

      final failed = manager.fail(TaskId('a'), 'external boom');

      expect(failed!.isFailed, isTrue);
      expect(manager.get(TaskId('a'))!.isFailed, isTrue);

      gate.complete();
      await execution;
    });

    test('complete and fail answer null for unknown or unstarted tasks', () {
      final manager = TaskManager();

      expect(manager.complete(TaskId('ghost')), isNull);
      expect(manager.fail(TaskId('ghost')), isNull);

      manager.createAndQueue(id: TaskId('a'), type: TaskType.play);

      expect(manager.complete(TaskId('a')), isNull); // queued, not running yet
    });
  });

  group('TaskManager cancellation', () {
    test('cancel walks created and queued tasks straight to terminal', () {
      final manager = TaskManager()
        ..createAndQueue(id: TaskId('a'), type: TaskType.play)
        ..create(id: TaskId('b'), type: TaskType.play);

      final queuedCancelled = manager.cancel(TaskId('a'), 'why not');

      expect(queuedCancelled!.isCancelled, isTrue);
      expect(queuedCancelled.error, 'why not');
      expect(manager.queuedCount, 0); // dropped from the scheduler too

      expect(manager.cancel(TaskId('b'))!.isCancelled, isTrue);
    });

    test('cancelling a running task requests cooperation and holds the slot', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'x';
      });

      final cancelled = manager.cancel(TaskId('a'));

      expect(cancelled!.isCancelled, isTrue);
      expect(manager.runningCount, 1); // the slot belongs to the handler, not the state

      gate.complete();
      await execution;

      expect(manager.runningCount, 0);
    });

    test('cancelling a terminal task changes nothing', () {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);
      final done = manager.get(TaskId('a'))!.start().complete();
      manager.update(done);

      final finalRow = manager.cancel(TaskId('a'));

      expect(finalRow, same(done)); // terminal rows are already final
      expect(manager.cancelledCount, 0);
    });

    test('cancel answers null for unknown ids', () {
      expect(TaskManager().cancel(TaskId('ghost')), isNull);
    });

    test('cancelAll counts every non-terminal task', () async {
      final manager = TaskManager()
        ..createAndQueue(id: TaskId('a'), type: TaskType.play)
        ..create(id: TaskId('b'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'x';
      });
      manager.createAndQueue(id: TaskId('c'), type: TaskType.play); // queued behind the running one

      expect(manager.cancelAll('purge'), 3); // running a + created b + queued c
      expect(manager.get(TaskId('b'))!.isCancelled, isTrue);
      expect(manager.get(TaskId('c'))!.isCancelled, isTrue);

      gate.complete();
      await execution;

      expect(manager.cancelAll('purge'), 0); // everyone is terminal now
    });

    test('cancelQueuedTasks empties the line without touching runners', () async {
      final manager = TaskManager()
        ..createAndQueue(id: TaskId('a'), type: TaskType.play)
        ..createAndQueue(id: TaskId('b'), type: TaskType.play)
        ..createAndQueue(id: TaskId('c'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'x';
      });

      final cancelled = manager.cancelQueuedTasks('line closed');

      expect(cancelled.map((task) => task.id.value), ['b', 'c']);
      expect(manager.get(TaskId('a'))!.isRunning, isTrue); // the runner is untouched
      expect(manager.queuedCount, 0);

      gate.complete();
      await execution;
    });

    test('cancel tokens are shared bookkeeping', () {
      final manager = TaskManager()..create(id: TaskId('a'), type: TaskType.play);

      final token = manager.createCancelToken(TaskId('a'));

      expect(manager.cancelToken(TaskId('a')), same(token));
      expect(manager.createCancelToken(TaskId('a')), same(token)); // minted once
      expect(manager.cancelToken(TaskId('ghost')), isNull);
      expect(() => manager.createCancelToken(TaskId('ghost')), throwsStateError);
    });

    test('a token cancellation is observable by handlers', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      final token = manager.createCancelToken(TaskId('a'));

      final gate = Completer<void>();
      Object? observed;
      final execution = manager.execute((task) async {
        await token.cancelled;
        observed = token.reason;
        await gate.future;
        return 'x';
      });

      manager.cancel(TaskId('a'), 'token speaks');

      // Give the handler's continuation a beat to record the reason.
      await Future<void>.delayed(Duration.zero);

      expect(observed, 'token speaks');

      gate.complete();
      await execution;
    });
  });

  group('TaskManager removal and reset', () {
    test('remove takes terminal and idle tasks, and only cancels runners', () async {
      final manager = TaskManager()
        ..createAndQueue(id: TaskId('a'), type: TaskType.play)
        ..createAndQueue(id: TaskId('b'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'x';
      });

      final removed = manager.remove(TaskId('b'));

      expect(removed!.isCancelled, isTrue); // queued tasks leave as cancelled
      expect(manager.contains(TaskId('b')), isFalse);

      final runningHandled = manager.remove(TaskId('a'));

      expect(runningHandled!.isCancelled, isTrue);
      expect(manager.contains(TaskId('a')), isTrue); // a runner stays until its handler quits

      gate.complete();
      await execution;
    });

    test('removeTerminal keeps terminal tasks that still occupy a slot', () async {
      final manager = TaskManager()
        ..createAndQueue(id: TaskId('a'), type: TaskType.play)
        ..createAndQueue(id: TaskId('b'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'x';
      });

      manager.cancel(TaskId('a'), 'stop'); // cancelled but still executing
      final done = manager.get(TaskId('b'))!.start().complete();
      manager.update(done); // completed and idle

      expect(manager.removeTerminal(), 1); // only the idle completed one leaves
      expect(manager.contains(TaskId('a')), isTrue);
      expect(manager.contains(TaskId('b')), isFalse);

      gate.complete();
      await execution;
    });

    test('clear keeps executing tasks registered and sweeps the rest', () async {
      final manager = TaskManager()
        ..createAndQueue(id: TaskId('a'), type: TaskType.play)
        ..createAndQueue(id: TaskId('b'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'x';
      });

      manager.clear();

      expect(manager.get(TaskId('a'))!.isCancelled, isTrue);
      expect(manager.contains(TaskId('a')), isTrue); // executing: stays for its final state
      expect(manager.contains(TaskId('b')), isFalse);
      expect(manager.queuedCount, 0);

      gate.complete();
      await execution;
    });

    test('reset lets a cancelled runner register its final state', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      final gate = Completer<void>();
      final execution = manager.execute((task) async {
        await gate.future;
        return 'x';
      });

      manager.reset();

      expect(manager.queuedCount, 0);
      expect(manager.get(TaskId('a')), isNotNull); // the slot owns the survival

      gate.complete();

      final result = await execution;

      expect(result!.isCancelled, isTrue);
      expect(manager.get(TaskId('a'))!.isCancelled, isTrue); // the late finish rewrote the row
    });

    test('dispose refuses every mutation and is idempotent', () async {
      final manager = TaskManager()
        ..createAndQueue(id: TaskId('a'), type: TaskType.play)
        ..createCancelToken(TaskId('a'))
        ..dispose()
        ..dispose(); // idempotent

      expect(manager.isDisposed, isTrue);
      expect(manager.canSchedule, isFalse);
      expect(manager.length, 0);
      expect(manager.cancelToken(TaskId('a')), isNull); // tokens are cancelled then forgotten

      expect(() => manager.create(id: TaskId('b'), type: TaskType.play), throwsStateError);
      expect(() => manager.register(queuedTask('b')), throwsStateError);
      expect(() => manager.queue(TaskId('a')), throwsStateError);
      expect(() => manager.execute((task) => 'x'), throwsStateError);
      expect(() => manager.cancel(TaskId('a')), throwsStateError);
      expect(manager.clear, throwsStateError);
      expect(manager.reset, throwsStateError);
      expect(() => manager.findQueued(TaskId('a')), throwsStateError);
    });

    test('get, contains, update and queries stay readable after disposal', () {
      final manager = TaskManager()..create(id: TaskId('a'), type: TaskType.play);
      final task = manager.get(TaskId('a'))!;

      manager.dispose();

      expect(manager.get(TaskId('a')), isNull); // the registry is gone, not frozen
      expect(manager.contains(TaskId('a')), isFalse);
      expect(() => manager.update(task), throwsStateError); // update guards
    });
  });

  group('TaskManager concurrency', () {
    test('the limit is enforced across concurrent runs', () async {
      final manager = TaskManager(maxConcurrentTasks: 2)
        ..createAndQueue(id: TaskId('a'), type: TaskType.play)
        ..createAndQueue(id: TaskId('b'), type: TaskType.play)
        ..createAndQueue(id: TaskId('c'), type: TaskType.play);

      final gate = Completer<void>();
      final first = manager.execute((task) async {
        await gate.future;
        return 'a';
      });
      final second = manager.execute((task) async {
        await gate.future;
        return 'b';
      });

      final blocked = manager.execute((task) async => 'c');

      expect(manager.runningCount, 2);
      expect(await blocked, isNull); // no slot: the third run never starts

      gate.complete();

      expect((await first)!.result, 'a');
      expect((await second)!.result, 'b');
    });
  });

  group('TaskManager errors', () {
    test('the failure wrapper names its task and cause', () async {
      final manager = TaskManager()..createAndQueue(id: TaskId('a'), type: TaskType.play);

      Object? captured;
      await manager
          .execute((task) async => throw StateError('boom'))
          .then(
            (_) {},
            onError: (Object e) {
              captured = e;
            },
          );

      final failure = captured! as TaskExecutionFailure;

      expect(failure.task.id, TaskId('a'));
      expect(failure.error, isA<StateError>());
      expect(failure.stackTrace, isNotNull);
      expect(failure.toString(), contains('TaskExecutionFailure'));
      expect(failure.toString(), contains('boom'));
    });

    test('the disposed error prints its own line', () {
      expect(const TaskManagerDisposedError().toString(), contains('disposed'));
    });
  });
}
