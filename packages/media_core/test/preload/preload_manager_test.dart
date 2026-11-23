import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/preload/preload_metrics.dart';
import 'package:media_core/src/preload/preload_manager.dart';
import 'package:media_core/src/preload/preload_priority.dart';
import 'package:media_core/src/preload/preload_request.dart';
import 'package:media_core/src/preload/preload_task.dart';

void main() {
  group('PreloadManager ledger', () {
    test('a completed preload stops counting as held memory', () {
      final manager = PreloadManager()
        ..add(PreloadRequest(sourceId: SourceId('a')))
        ..add(PreloadRequest(sourceId: SourceId('b')));

      expect(manager.count, 2);

      manager.complete(manager.next()!);

      // The ledger feeds a shared memory account that other modules read when
      // deciding what to shed, so a finished task left behind reports a
      // stream nobody is holding.
      expect(manager.count, 1);
      expect(manager.currentMetrics.completed, 1);
      expect(manager.currentMetrics.total, 2);
    });

    test('a failed preload stops counting as held memory', () {
      final manager = PreloadManager()
        ..add(PreloadRequest(sourceId: SourceId('a')))
        ..add(PreloadRequest(sourceId: SourceId('b')));

      manager.fail(manager.next()!);

      expect(manager.count, 1);
      expect(manager.currentMetrics.failed, 1);
    });

    test('a cancelled preload stops counting as held memory', () {
      final manager = PreloadManager()
        ..add(PreloadRequest(sourceId: SourceId('a')))
        ..add(PreloadRequest(sourceId: SourceId('b')));

      manager.cancel(manager.next()!);

      expect(manager.count, 1);
      expect(manager.currentMetrics.cancelled, 1);
    });

    test('adding the same source twice keeps one entry', () {
      final manager = PreloadManager()
        ..add(PreloadRequest(sourceId: SourceId('a')))
        ..add(PreloadRequest(sourceId: SourceId('a')));

      expect(manager.count, 1);
    });

    test('a superseded task is stamped cancelled and never counted', () {
      final manager = PreloadManager()
        ..add(PreloadRequest(sourceId: SourceId('a'), priority: PreloadPriority.high))
        ..add(PreloadRequest(sourceId: SourceId('b')));

      final first = manager.next()!; // 'a', now in the host's hands
      manager.add(PreloadRequest(sourceId: SourceId('a'))); // the re-add supersedes it

      expect(first.state.isFinished, isTrue); // the orphan is not left pending
      expect(first.state.cancelled, isTrue);

      manager.complete(first); // the host finishes the task it still holds

      expect(manager.currentMetrics.completed, 0); // the orphan never counted
      expect(manager.currentMetrics.total, 2);
      // The orphan left nothing behind; what remains open is b and the
      // replacement for a.
      expect(manager.count, 2);

      manager.complete(manager.next()!); // one of the open pair lands

      expect(manager.currentMetrics.completed, 1);
      expect(manager.count, 1);
      expect(manager.currentMetrics.successRate, 0.5); // 1 of 2, never past 1
    });

    test('a task counted once stays counted once', () {
      final manager = PreloadManager()..add(PreloadRequest(sourceId: SourceId('a')));
      final task = manager.next()!;

      manager
        ..complete(task)
        ..complete(task); // the host double-fires

      expect(manager.currentMetrics.completed, 1);
      expect(manager.currentMetrics.total, 1);
    });

    test('a task this manager never knew leaves the counters alone', () {
      final manager = PreloadManager()
        ..add(PreloadRequest(sourceId: SourceId('a')))
        ..cancel(PreloadTask(sourceId: SourceId('ghost')));

      expect(manager.currentMetrics.cancelled, 0);
      expect(manager.currentMetrics.total, 1);
      expect(manager.count, 1);
    });

    test('the success rate reads the mix and stays honest at zero', () {
      expect(PreloadMetrics.of().successRate, 0); // nothing ran yet

      final manager = PreloadManager()
        ..add(PreloadRequest(sourceId: SourceId('a')))
        ..add(PreloadRequest(sourceId: SourceId('b')));

      manager.complete(manager.next()!);
      manager.fail(manager.next()!);

      expect(manager.currentMetrics.total, 2);
      expect(manager.currentMetrics.successRate, 0.5);
    });

    test('metrics are published as the ledger changes', () async {
      final manager = PreloadManager()..add(PreloadRequest(sourceId: SourceId('a')));
      final published = <int>[];
      final subscription = manager.metrics.listen((m) => published.add(m.total));

      manager.complete(manager.next()!);
      await Future<void>.delayed(Duration.zero);

      expect(published, isNotEmpty);
      expect(manager.count, 0);

      await subscription.cancel();
    });
  });
}
