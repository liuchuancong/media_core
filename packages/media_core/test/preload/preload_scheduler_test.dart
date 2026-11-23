import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/preload/preload_priority.dart';
import 'package:media_core/src/preload/preload_scheduler.dart';
import 'package:media_core/src/preload/preload_task.dart';

void main() {
  group('PreloadScheduler', () {
    test('the sharpest priority is handed out first, whatever the queueing order', () {
      final scheduler = PreloadScheduler()
        ..add(PreloadTask(sourceId: SourceId('low'), priority: PreloadPriority.low))
        ..add(PreloadTask(sourceId: SourceId('critical'), priority: PreloadPriority.critical))
        ..add(PreloadTask(sourceId: SourceId('normal')))
        ..add(PreloadTask(sourceId: SourceId('high'), priority: PreloadPriority.high));

      expect(scheduler.hasTasks, isTrue);
      expect(scheduler.next()!.sourceId, SourceId('critical'));
      expect(scheduler.next()!.sourceId, SourceId('high'));
      expect(scheduler.next()!.sourceId, SourceId('normal'));
      expect(scheduler.next()!.sourceId, SourceId('low'));
      expect(scheduler.next(), isNull);
      expect(scheduler.hasTasks, isFalse);
    });

    test('a queued task joins as pending and the queue view shows it', () {
      final task = PreloadTask(sourceId: SourceId('a'));
      expect(task.state.isIdle, isTrue); // nobody queued it yet

      final scheduler = PreloadScheduler()..add(task);

      expect(task.state.pending, isTrue); // queueing stamped it
      expect(scheduler.tasks, [task]);
    });

    test('a handed-out task stays pending until the host starts it', () {
      final scheduler = PreloadScheduler()..add(PreloadTask(sourceId: SourceId('a')));

      final task = scheduler.next()!;
      expect(task.state.pending, isTrue); // handing out is not starting
      expect(task.state.isRunning, isFalse);

      task.start();
      expect(task.state.isRunning, isTrue);
    });

    test('remove answers whether the task was still waiting', () {
      final scheduler = PreloadScheduler();
      final task = PreloadTask(sourceId: SourceId('a'));

      expect(scheduler.remove(task), isFalse); // nothing queued

      scheduler.add(task);
      expect(scheduler.remove(task), isTrue);
      expect(scheduler.remove(task), isFalse);
      expect(scheduler.hasTasks, isFalse);
    });

    test('clear empties the queue', () {
      final scheduler = PreloadScheduler()
        ..add(PreloadTask(sourceId: SourceId('a')))
        ..add(PreloadTask(sourceId: SourceId('b')))
        ..clear();

      expect(scheduler.hasTasks, isFalse);
      expect(scheduler.next(), isNull);
    });
  });

  group('PreloadTask phases', () {
    test('the lifecycle walks pending to loading to a terminal state', () {
      final task = PreloadTask(sourceId: SourceId('a'), priority: PreloadPriority.high);
      expect(task.priority, PreloadPriority.high);

      task.queue();
      expect(task.state.pending, isTrue);

      task.start();
      expect(task.state.loading, isTrue);

      task.complete();
      expect(task.state.completed, isTrue);
      expect(task.state.isFinished, isTrue);
    });

    test('a failure lands finished as well', () {
      final task = PreloadTask(sourceId: SourceId('a'))
        ..queue()
        ..start()
        ..fail();

      expect(task.state.failed, isTrue);
      expect(task.state.isFinished, isTrue);
    });

    test('a cancel from pending lands finished too', () {
      final task = PreloadTask(sourceId: SourceId('a'))
        ..queue()
        ..cancel();

      expect(task.state.cancelled, isTrue);
      expect(task.state.isFinished, isTrue);
    });
  });
}
