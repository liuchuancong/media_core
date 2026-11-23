import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/request_id.dart';
import 'package:media_core/src/operation/operation_context.dart';
import 'package:media_core/src/task/definition/player_task.dart';
import 'package:media_core/src/task/definition/task_context.dart';
import 'package:media_core/src/task/definition/task_state.dart';
import 'package:media_core/src/task/descriptor/task_id.dart';
import 'package:media_core/src/task/descriptor/task_priority.dart';
import 'package:media_core/src/task/descriptor/task_type.dart';

void main() {
  group('PlayerTask factories', () {
    test('a created task stamps its birth under the clock', () {
      final moment = DateTime(2026, 3);

      final task = withClock(Clock.fixed(moment), () => PlayerTask.created(id: TaskId('t1'), type: TaskType.open));

      expect(task.state, TaskState.created);
      expect(task.createdAt, moment);
      expect(task.queuedAt, isNull);
      expect(task.startedAt, isNull);
      expect(task.completedAt, isNull);
      expect(task.hasError, isFalse);
      expect(task.hasResult, isFalse);
    });

    test('a queued task stamps the queue entry', () {
      final moment = DateTime(2026, 3);

      final task = withClock(Clock.fixed(moment), () => PlayerTask.queued(id: TaskId('t1'), type: TaskType.open));

      expect(task.isQueued, isTrue);
      expect(task.createdAt, moment);
      expect(task.queuedAt, moment);
    });

    test('a running task stamps the start and may skip the queue history', () {
      final moment = DateTime(2026, 3);

      final task = withClock(Clock.fixed(moment), () => PlayerTask.running(id: TaskId('t1'), type: TaskType.play));

      expect(task.isRunning, isTrue);
      expect(task.startedAt, moment);
      expect(task.queuedAt, isNull); // a task can be born running
    });

    test('terminal factories stamp the end', () {
      final moment = DateTime(2026, 3);

      final completed = withClock(
        Clock.fixed(moment),
        () => PlayerTask.completed(id: TaskId('t1'), type: TaskType.play, result: 'ok'),
      );
      final failed = withClock(
        Clock.fixed(moment),
        () => PlayerTask.failed(id: TaskId('t1'), type: TaskType.play, error: 'boom'),
      );
      final cancelled = withClock(
        Clock.fixed(moment),
        () => PlayerTask.cancelled(id: TaskId('t1'), type: TaskType.play),
      );

      expect(completed.isCompleted, isTrue);
      expect(completed.hasResult, isTrue);
      expect(completed.completedAt, moment);
      expect(failed.isFailed, isTrue);
      expect(failed.hasError, isTrue);
      expect(cancelled.isCancelled, isTrue);
      expect(cancelled.hasError, isFalse); // cancellation needs no reason
    });
  });

  group('PlayerTask transitions', () {
    PlayerTask createdTask() => PlayerTask.created(id: TaskId('t1'), type: TaskType.open, createdAt: DateTime(2026, 3));

    test('the happy walk is created, queued, running, completed', () {
      final queued = createdTask().queue(queuedAt: DateTime(2026, 3, 1, 0, 1));
      final running = queued.start(startedAt: DateTime(2026, 3, 1, 0, 2));
      final done = running.complete(result: 42, completedAt: DateTime(2026, 3, 1, 0, 3));

      expect(queued.isQueued, isTrue);
      expect(queued.queuedAt, DateTime(2026, 3, 1, 0, 1));
      expect(running.isRunning, isTrue);
      expect(done.isCompleted, isTrue);
      expect(done.result, 42);
    });

    test('fail and cancel close the run from running', () {
      final running = createdTask().queue().start();

      final failed = running.fail(error: 'boom', completedAt: DateTime(2026, 3, 2));
      final cancelled = createdTask().queue().start().cancel(completedAt: DateTime(2026, 3, 2));

      expect(failed.isFailed, isTrue);
      expect(failed.error, 'boom');
      expect(cancelled.isCancelled, isTrue);
    });

    test('complete clears a prior error unless it is told not to', () {
      // running → failed keeps the machine honest, so a completed task with a
      // stale error needs the explicit keep switch.
      final task = PlayerTask.created(id: TaskId('t1'), type: TaskType.play, createdAt: DateTime(2026));

      // Walk through fail first to attach an error, then back-completing is
      // illegal; instead attach an error through withError on a running copy.
      final running = task.queue().start().withError('stale');

      expect(running.hasError, isTrue);
      expect(running.isRunning, isTrue); // withError does not move the state

      final cleared = running.complete(result: 'done');
      final kept = task.queue().start().withError('stale').complete(result: 'done', clearError: false);

      expect(cleared.hasError, isFalse);
      expect(kept.hasError, isTrue);
    });

    test('fail and cancel drop a prior result unless told not to', () {
      final running = PlayerTask.created(
        id: TaskId('t1'),
        type: TaskType.play,
        createdAt: DateTime(2026),
      ).queue().start().withResult('partial');

      final failed = running.fail(error: 'boom');
      final kept = running.fail(error: 'boom', clearResult: false);
      final cancelled = running.cancel();

      expect(failed.hasResult, isFalse);
      expect(kept.result, 'partial');
      expect(cancelled.hasResult, isFalse);
    });

    test('illegal transitions refuse loudly', () {
      final task = createdTask();

      expect(task.start, throwsStateError); // created must queue first
      expect(task.complete, throwsStateError);
      expect(task.fail, throwsStateError);

      // created → cancelled is a legal shortcut: an unborn task can be
      // withdrawn without ever queuing.
      expect(task.cancel().isCancelled, isTrue);

      final done = createdTask().queue().start().complete();

      expect(done.queue, throwsStateError); // terminals never move
      expect(done.start, throwsStateError);
      expect(done.cancel, throwsStateError);
    });
  });

  group('PlayerTask timing', () {
    test('queueDuration answers the wait and forgives a backwards stamp', () {
      final task = PlayerTask.created(
        id: TaskId('t1'),
        type: TaskType.play,
        createdAt: DateTime(2026),
      ).queue(queuedAt: DateTime(2026, 3, 1, 10)).start(startedAt: DateTime(2026, 3, 1, 10, 0, 5));

      expect(task.queueDuration, const Duration(seconds: 5));

      // One half missing means no answer, not zero.
      expect(PlayerTask.created(id: TaskId('t1'), type: TaskType.play).queueDuration, isNull);
      expect(
        PlayerTask.created(id: TaskId('t1'), type: TaskType.play).queue(queuedAt: DateTime(2026)).queueDuration,
        isNull,
      );
    });

    test('a backwards queue stamp clamps to zero', () {
      final task = PlayerTask.queued(
        id: TaskId('t1'),
        type: TaskType.play,
        createdAt: DateTime(2026),
        queuedAt: DateTime(2026, 3, 1, 10),
      ).start(startedAt: DateTime(2026, 3, 1, 9));

      expect(task.queueDuration, Duration.zero); // never a negative wait
    });

    test('executionDuration uses the completion stamp or the running clock', () {
      final done = PlayerTask.running(
        id: TaskId('t1'),
        type: TaskType.play,
        startedAt: DateTime(2026, 3),
      ).complete(completedAt: DateTime(2026, 3, 1, 0, 0, 30));

      expect(done.executionDuration, const Duration(seconds: 30));

      final stillRunning = PlayerTask.running(id: TaskId('t1'), type: TaskType.play, startedAt: DateTime(2026, 3));

      final underClock = withClock(Clock.fixed(DateTime(2026, 3, 1, 0, 0, 10)), () => stillRunning.executionDuration);

      expect(underClock, const Duration(seconds: 10));

      expect(PlayerTask.created(id: TaskId('t1'), type: TaskType.play).executionDuration, isNull);
    });

    test('lifetime reads creation to completion, clamped at zero', () {
      // The created factory always stamps a birth time; only the bare
      // constructor can leave one out.
      expect(PlayerTask(id: TaskId('t1'), type: TaskType.play).lifetime, isNull);

      final done = PlayerTask.created(
        id: TaskId('t1'),
        type: TaskType.play,
        createdAt: DateTime(2026, 3),
      ).queue().start().complete(completedAt: DateTime(2026, 3, 1, 0, 1, 30));

      expect(done.lifetime, const Duration(seconds: 90));

      final backwards = PlayerTask.completed(
        id: TaskId('t1'),
        type: TaskType.play,
        createdAt: DateTime(2026, 3, 2),
        completedAt: DateTime(2026, 3),
      );

      expect(backwards.lifetime, Duration.zero);
    });
  });

  group('PlayerTask helpers', () {
    test('identity and context flags read their fields', () {
      final bare = PlayerTask.created(id: TaskId('t1'), type: TaskType.play);

      expect(bare.hasIdentity, isFalse);
      expect(bare.hasContext, isFalse);
      expect(bare.hasOperationContext, isFalse);

      final dressed = bare
          .withPlayerId(PlayerId('p1'))
          .withRequestId(RequestId('r1'))
          .withGenerationId(GenerationId('g1'))
          .withContext(const TaskContext(description: 'why'))
          .withOperationContext(OperationContext());

      expect(dressed.hasPlayerId, isTrue);
      expect(dressed.hasRequestId, isTrue);
      expect(dressed.hasGenerationId, isTrue);
      expect(dressed.hasIdentity, isTrue);
      expect(dressed.hasContext, isTrue);
      expect(dressed.hasOperationContext, isTrue);
    });

    test('without family removes exactly its own field', () {
      final dressed = PlayerTask.created(
        id: TaskId('t1'),
        type: TaskType.play,
      ).withPlayerId(PlayerId('p1')).withRequestId(RequestId('r1')).withGenerationId(GenerationId('g1'));

      expect(dressed.withoutPlayerId().hasPlayerId, isFalse);
      expect(dressed.withoutPlayerId().hasRequestId, isTrue);

      expect(dressed.withoutRequestId().hasRequestId, isFalse);
      expect(dressed.withoutGenerationId().hasGenerationId, isFalse);
    });

    test('clearMetadata strips every optional field at once', () {
      final dressed = PlayerTask.created(id: TaskId('t1'), type: TaskType.play)
          .withPlayerId(PlayerId('p1'))
          .withRequestId(RequestId('r1'))
          .withGenerationId(GenerationId('g1'))
          .withContext(TaskContext.empty)
          .withOperationContext(OperationContext());

      final cleared = dressed.clearMetadata();

      expect(cleared.hasIdentity, isFalse);
      expect(cleared.hasContext, isFalse);
      expect(cleared.hasOperationContext, isFalse);
      expect(cleared.id, dressed.id); // the id survives — it is the task itself
    });

    test('withResult and withError replace each other', () {
      final task = PlayerTask.created(id: TaskId('t1'), type: TaskType.play);

      final withResult = task.withResult('r');

      expect(withResult.hasResult, isTrue);
      expect(withResult.hasError, isFalse);

      final withError = withResult.withError('e');

      expect(withError.hasError, isTrue);
      expect(withError.hasResult, isFalse); // a result and an error do not coexist here

      expect(withError.withoutError().hasError, isFalse);
      expect(withResult.withoutResult().hasResult, isFalse);
    });

    test('tasks with the same rows are one value', () {
      final a = PlayerTask.created(id: TaskId('t1'), type: TaskType.play, createdAt: DateTime(2026));
      final b = PlayerTask.created(id: TaskId('t1'), type: TaskType.play, createdAt: DateTime(2026));

      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(b.withPlayerId(PlayerId('p1'))));
    });

    test('json round-trips a fully dressed task', () {
      final task = PlayerTask(
        id: TaskId('t1'),
        type: TaskType.play,
        state: TaskState.running,
        priority: TaskPriority.high,
        context: const TaskContext(description: 'why', retryCount: 2, maxRetries: 5),
        playerId: PlayerId('p1'),
        requestId: RequestId('r1'),
        generationId: GenerationId('g1'),
        createdAt: DateTime(2026, 3),
        startedAt: DateTime(2026, 3, 1, 0, 1),
        error: 'boom',
      );

      final restored = PlayerTask.fromJson(task.toJson());

      expect(restored, task);
    });

    test('json fills defaults for missing optional rows', () {
      final restored = PlayerTask.fromJson(<String, dynamic>{'id': 't1', 'type': 'play'});

      expect(restored.state, TaskState.created);
      expect(restored.priority, TaskPriority.normal);
      expect(restored.context, isNull);
    });
  });

  group('TaskContext retry math', () {
    test('unlimited retries never exhaust', () {
      const context = TaskContext.empty;

      expect(context.hasRetryLimit, isFalse);
      expect(context.canRetry, isTrue);
      expect(context.hasExhaustedRetries, isFalse);
      expect(context.remainingRetries, isNull);
    });

    test('a limit counts down and clamps at zero', () {
      const context = TaskContext(retryCount: 1, maxRetries: 3);

      expect(context.canRetry, isTrue);
      expect(context.remainingRetries, 2);

      expect(const TaskContext(retryCount: 3, maxRetries: 3).hasExhaustedRetries, isTrue);
      expect(const TaskContext(retryCount: 3, maxRetries: 3).canRetry, isFalse);
      expect(const TaskContext(retryCount: 5, maxRetries: 3).remainingRetries, 0); // never negative
    });

    test('incrementRetry refuses past the limit', () {
      const context = TaskContext(retryCount: 1, maxRetries: 3);

      expect(context.incrementRetry().retryCount, 2);
      expect(() => const TaskContext(retryCount: 3, maxRetries: 3).incrementRetry(), throwsStateError);
    });

    test('resetRetries returns the same instance when already fresh', () {
      const context = TaskContext.empty;

      expect(context.resetRetries(), same(context));
      expect(const TaskContext(retryCount: 2).resetRetries().retryCount, 0);
    });

    test('validate refuses negative retry rows', () {
      TaskContext.empty.validate(); // no throw
      const TaskContext(retryCount: 1, maxRetries: 3).validate();

      expect(() => const TaskContext(retryCount: -1).validate(), throwsArgumentError);
      expect(() => const TaskContext(maxRetries: -1).validate(), throwsArgumentError);
    });
  });

  group('TaskContext metadata surgery', () {
    test('a key accepted with spaces stays readable without them', () {
      // The emptiness check trims the key, so the stored key must be the
      // same trimmed text a reader will naturally use.
      final context = TaskContext.empty.withMetadata('  line  ', 'a');

      expect(context.metadata['line'], 'a');
      expect(context.containsKey('line'), isTrue);
      expect(context.containsKey('  line  '), isFalse); // the raw form is gone
      expect(context.get<String>('line'), 'a');
    });

    test('blank keys are refused in single and batch writes', () {
      expect(() => TaskContext.empty.withMetadata('   ', 1), throwsArgumentError);
      expect(() => TaskContext.empty.withMetadataValues({'  ': 1}), throwsArgumentError);
    });

    test('batch writes trim every key and merge over existing rows', () {
      final context = TaskContext.empty.withMetadataValues({'  a ': 1, 'b': 2});

      expect(context.metadata, {'a': 1, 'b': 2});

      final merged = context.withMetadataValues({'a': 3});

      expect(merged.metadata, {'a': 3, 'b': 2});
    });

    test('an empty batch write is the same instance', () {
      const context = TaskContext.empty;

      expect(context.withMetadataValues(const {}), same(context));
    });

    test('withoutMetadata forgives spaces and missing keys', () {
      final context = TaskContext.empty.withMetadata('a', 1);

      final removed = context.withoutMetadata('  a  ');

      expect(removed.metadata, isEmpty);
      expect(context.withoutMetadata('missing'), same(context));
    });

    test('typed get answers null for wrong shapes without throwing', () {
      final context = TaskContext.empty.withMetadata('n', 7);

      expect(context.get<int>('n'), 7);
      expect(context.get<String>('n'), isNull);
      expect(context.get<int>('missing'), isNull);
    });

    test('availability flags read trimmed text', () {
      const context = TaskContext(description: ' x ', source: '  ', reason: 'why');

      expect(context.hasDescription, isTrue);
      expect(context.hasSource, isFalse); // whitespace is no source
      expect(context.hasReason, isTrue);
      expect(context.hasMetadata, isFalse);
      expect(context.hasLineId, isFalse);
      expect(context.hasQuality, isFalse);
    });

    test('contexts with equal metadata are one value', () {
      final a = TaskContext.empty.withMetadata('k', 'v');
      final b = TaskContext.empty.withMetadata('k', 'v');

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('json round-trips a full context', () {
      const context = TaskContext(
        metadata: {'k': 'v'},
        description: 'd',
        source: 's',
        reason: 'r',
        lineId: 'l1',
        quality: 'q1',
        retryCount: 2,
        maxRetries: 5,
      );

      final restored = TaskContext.fromJson(context.toJson());

      expect(restored, context);
    });

    test('json defaults an absent metadata map to empty', () {
      final restored = TaskContext.fromJson(<String, dynamic>{});

      expect(restored.metadata, isEmpty);
      expect(restored.retryCount, 0);
    });
  });
}
