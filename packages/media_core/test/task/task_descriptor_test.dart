import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/task/definition/task_state.dart';
import 'package:media_core/src/task/descriptor/task_id.dart';
import 'package:media_core/src/task/descriptor/task_priority.dart';
import 'package:media_core/src/task/descriptor/task_type.dart';

void main() {
  group('TaskId', () {
    test('an id is the trimmed text it was given', () {
      final id = TaskId('  open-1  ');

      expect(id.value, 'open-1');
      expect(id.isEmpty, isFalse);
      expect(id.isNotEmpty, isTrue);
    });

    test('a blank id is no id at all', () {
      expect(() => TaskId('   '), throwsArgumentError);
      expect(TaskId.isValid('  '), isFalse);
      expect(TaskId.isValid(' x '), isTrue);
    });

    test('generated ids never collide', () {
      final seen = <TaskId>{};

      for (var i = 0; i < 32; i++) {
        seen.add(TaskId.generate());
      }

      expect(seen, hasLength(32)); // counter breaks timestamp ties
      expect(seen.first.value, startsWith('task_'));
    });

    test('parse is the constructor under another name', () {
      expect(TaskId.parse('same'), TaskId('same'));
    });

    test('json refuses non-strings and round-trips strings', () {
      expect(() => TaskId.fromJson(7), throwsFormatException);
      expect(() => TaskId.fromJson(null), throwsFormatException);

      expect(TaskId.fromJson('json-id'), TaskId('json-id'));
      expect(TaskId('json-id').toJson(), 'json-id');
    });

    test('ids order themselves lexicographically', () {
      expect(TaskId('a').compareTo(TaskId('b')), isNegative);
      expect(TaskId('b').compareTo(TaskId('a')), isPositive);
      expect(TaskId('a'), TaskId(' a ')); // equality reads the trimmed value
      expect(TaskId('a').toString(), 'a');
    });
  });

  group('TaskPriority', () {
    test('the built-in ladder reads from lowest to highest', () {
      expect(TaskPriority.builtIns.map((p) => p.value), [-100, -10, 0, 10, 100]);
      expect(TaskPriority.builtIns.map((p) => p.name), ['lowest', 'low', 'normal', 'high', 'highest']);
    });

    test('fromValue answers the canonical instance for built-in numbers', () {
      expect(TaskPriority.fromValue(-100), same(TaskPriority.lowest));
      expect(TaskPriority.fromValue(100), same(TaskPriority.highest));
      expect(TaskPriority.fromValue(0), same(TaskPriority.normal));
    });

    test('unknown values become named customs', () {
      final custom = TaskPriority.fromValue(50);

      expect(custom.value, 50);
      expect(custom.name, 'custom:50');
      expect(custom.isCustom, isTrue);
      expect(custom.isBuiltIn, isFalse);
    });

    test('custom keeps its given name', () {
      expect(TaskPriority.custom(42, name: 'urgent').name, 'urgent');
      expect(TaskPriority.custom(42, name: '  ').name, 'custom:42');
    });

    test('a custom instance with a built-in value answers the built-in flag honestly', () {
      // isBuiltIn reads the numeric value, and equality reads it too: a
      // custom(0) simply is the normal priority by value.
      final custom = TaskPriority.custom(0);

      expect(custom.isBuiltIn, isTrue);
      expect(custom.isCustom, isFalse);
      expect(custom, TaskPriority.normal);
    });

    test('json accepts integers, integral nums and numeric strings only', () {
      expect(TaskPriority.fromJson(10), TaskPriority.high);
      expect(TaskPriority.fromJson(10.0), TaskPriority.high);
      expect(TaskPriority.fromJson(' -10 '), TaskPriority.low);

      expect(() => TaskPriority.fromJson(10.5), throwsArgumentError);
      expect(() => TaskPriority.fromJson(double.nan), throwsArgumentError);
      expect(() => TaskPriority.fromJson('fast'), throwsArgumentError);
      expect(() => TaskPriority.fromJson(true), throwsArgumentError);
    });

    test('toJson serializes the number alone', () {
      expect(TaskPriority.high.toJson(), 10);
      expect(TaskPriority.custom(7, name: 'x').toJson(), 7);
    });

    test('flags read the numeric value', () {
      expect(TaskPriority.highest.isHighest, isTrue);
      expect(TaskPriority.low.isLow, isTrue);
      expect(TaskPriority.lowest.isLowest, isTrue);
      expect(TaskPriority.normal.isNormal, isTrue);
      expect(TaskPriority.high.isHigh, isTrue);

      expect(TaskPriority.high.isPositive, isTrue);
      expect(TaskPriority.low.isNegative, isTrue);
      expect(TaskPriority.normal.isNeutral, isTrue);
    });

    test('comparisons follow the number', () {
      expect(TaskPriority.high.isHigherThan(TaskPriority.normal), isTrue);
      expect(TaskPriority.low.isLowerThan(TaskPriority.normal), isTrue);
      expect(TaskPriority.high.isHigherOrEqual(TaskPriority.high), isTrue);
      expect(TaskPriority.low.isLowerOrEqual(TaskPriority.high), isTrue);
      expect(TaskPriority.high.isSameAs(TaskPriority.custom(10, name: 'alias')), isTrue);

      expect(TaskPriority.low < TaskPriority.high, isTrue);
      expect(TaskPriority.low <= TaskPriority.low, isTrue);
      expect(TaskPriority.high > TaskPriority.low, isTrue);
      expect(TaskPriority.high >= TaskPriority.high, isTrue);
    });

    test('copyWith resolves built-in values to their canonical instances', () {
      final custom = TaskPriority.custom(42, name: 'spicy');

      expect(custom.copyWith(100), same(TaskPriority.highest)); // canonical wins
      expect(custom.copyWith(43).value, 43);
      expect(custom.copyWith(42), same(custom)); // unchanged and unnamed stays
    });

    test('distance, max and min answer their arithmetic', () {
      expect(TaskPriority.low.distanceTo(TaskPriority.high), 20);
      expect(TaskPriority.low.max(TaskPriority.highest), same(TaskPriority.highest));
      expect(TaskPriority.high.min(TaskPriority.lowest), same(TaskPriority.lowest));
    });

    test('toString reads the name', () {
      expect(TaskPriority.normal.toString(), 'normal');
    });
  });

  group('TaskType', () {
    test('the built-in table carries twenty-three rows', () {
      expect(TaskType.builtIns, hasLength(23));
      expect(TaskType.builtIns.first, TaskType.initialize);
      expect(TaskType.builtIns.last, TaskType.retry);
    });

    test('fromString answers the canonical instance for built-in words', () {
      expect(TaskType('play'), same(TaskType.play));
      expect(TaskType.fromString('  seek  '), same(TaskType.seek));
      expect(TaskType.fromValue('set_volume'), same(TaskType.setVolume));
      expect(TaskType.custom('open'), same(TaskType.open)); // built-ins collapse
    });

    test('unknown words become custom types', () {
      final custom = TaskType('transcode');

      expect(custom.value, 'transcode');
      expect(custom.isBuiltIn, isFalse);
      expect(custom.isCustom, isTrue);
    });

    test('a blank word is no type at all', () {
      expect(() => TaskType('  '), throwsArgumentError);
      expect(() => TaskType.fromString(''), throwsArgumentError);
    });

    test('json refuses non-strings and round-trips strings', () {
      expect(() => TaskType.fromJson(3), throwsArgumentError);

      expect(TaskType.fromJson('pause'), same(TaskType.pause));
      expect(TaskType.play.toJson(), 'play');
    });

    test('the per-row flags name their own rows', () {
      expect(TaskType.play.isPlay, isTrue);
      expect(TaskType.play.isPause, isFalse);
      expect(TaskType.enterPip.isEnterPip, isTrue);
      expect(TaskType.startRecording.isStartRecording, isTrue);
      expect(TaskType.recover.isRecover, isTrue);
      expect(TaskType.fallback.isFallback, isTrue);
      expect(TaskType.retry.isRetry, isTrue);
      expect(TaskType.initialize.isInitialize, isTrue);
      expect(TaskType.dispose.isDispose, isTrue);
      expect(TaskType.open.isOpen, isTrue);
      expect(TaskType.prepare.isPrepare, isTrue);
      expect(TaskType.load.isLoad, isTrue);
      expect(TaskType.reload.isReload, isTrue);
      expect(TaskType.stop.isStop, isTrue);
      expect(TaskType.close.isClose, isTrue);
      expect(TaskType.setPlaybackRate.isSetPlaybackRate, isTrue);
      expect(TaskType.setMute.isSetMute, isTrue);
      expect(TaskType.exitFullscreen.isExitFullscreen, isTrue);
      expect(TaskType.exitPip.isExitPip, isTrue);
      expect(TaskType.stopRecording.isStopRecording, isTrue);
    });

    test('copyWith routes built-in words back to canonical instances', () {
      expect(TaskType('x').copyWith('stop'), same(TaskType.stop));
      expect(TaskType('x').copyWith('y'), TaskType('y'));
    });

    test('equality and the static table agree', () {
      expect(TaskType('play'), TaskType.play);
      expect(TaskType('nope') == TaskType.play, isFalse);
      expect(TaskType.isBuiltInValue(' play '), isTrue);
      expect(TaskType.isBuiltInValue('nope'), isFalse);
      expect(TaskType('play').toString(), 'play');
    });
  });

  group('TaskState', () {
    test('the six built-in states cover the lifecycle', () {
      expect(TaskState.builtIns, hasLength(6));
      expect(TaskState.builtIns.map((s) => s.value), [
        'created',
        'queued',
        'running',
        'completed',
        'failed',
        'cancelled',
      ]);
    });

    test('fromString answers canonical instances for built-in words', () {
      expect(TaskState('queued'), same(TaskState.queued));
      expect(TaskState.fromString('  running '), same(TaskState.running));
      expect(TaskState.fromValue('failed'), same(TaskState.failed));
    });

    test('unknown words become custom states that never move', () {
      final custom = TaskState('archived');

      expect(custom.isCustom, isTrue);
      expect(custom.isBuiltIn, isFalse);
      expect(custom.isTerminal, isFalse);
      expect(custom.nextStates, isEmpty);
      expect(custom.canTransitionTo(TaskState.queued), isFalse); // a sink nobody reads
    });

    test('a blank word is no state at all', () {
      expect(() => TaskState(' '), throwsArgumentError);
    });

    test('json refuses non-strings and round-trips strings', () {
      expect(() => TaskState.fromJson(1), throwsArgumentError);

      expect(TaskState.fromJson('completed'), same(TaskState.completed));
      expect(TaskState.failed.toJson(), 'failed');
    });

    test('pending, active and terminal split the lifecycle', () {
      expect(TaskState.created.isPending, isTrue);
      expect(TaskState.queued.isPending, isTrue);
      expect(TaskState.queued.isActive, isTrue);
      expect(TaskState.running.isActive, isTrue);
      expect(TaskState.running.isPending, isFalse);

      expect(TaskState.completed.isTerminal, isTrue);
      expect(TaskState.failed.isTerminal, isTrue);
      expect(TaskState.cancelled.isTerminal, isTrue);
      expect(TaskState.running.isTerminal, isFalse);

      expect(TaskState.completed.isSuccess, isTrue);
      expect(TaskState.failed.isFailure, isTrue);
      expect(TaskState.cancelled.isFailure, isTrue); // cancellation is a failure by terminal result
      expect(TaskState.cancelled.isSuccess, isFalse);
    });

    test('admission guards read their own rows', () {
      expect(TaskState.created.canEnqueue, isTrue);
      expect(TaskState.queued.canEnqueue, isFalse);

      expect(TaskState.queued.canStart, isTrue);
      expect(TaskState.created.canStart, isFalse);

      expect(TaskState.created.canCancel, isTrue);
      expect(TaskState.queued.canCancel, isTrue);
      expect(TaskState.running.canCancel, isTrue);
      expect(TaskState.completed.canCancel, isFalse);
    });

    test('transitions follow the documented graph and refuse self and terminal moves', () {
      expect(TaskState.created.canTransitionTo(TaskState.queued), isTrue);
      expect(TaskState.created.canTransitionTo(TaskState.cancelled), isTrue);
      expect(TaskState.created.canTransitionTo(TaskState.running), isFalse); // must queue first

      expect(TaskState.queued.canTransitionTo(TaskState.running), isTrue);
      expect(TaskState.queued.canTransitionTo(TaskState.completed), isFalse);

      expect(TaskState.running.canTransitionTo(TaskState.completed), isTrue);
      expect(TaskState.running.canTransitionTo(TaskState.failed), isTrue);
      expect(TaskState.running.canTransitionTo(TaskState.cancelled), isTrue);
      expect(TaskState.running.canTransitionTo(TaskState.queued), isFalse);

      expect(TaskState.queued.canTransitionTo(TaskState.queued), isFalse); // no self-moves
      expect(TaskState.completed.canTransitionTo(TaskState.failed), isFalse); // terminals never move
    });

    test('nextStates and validateTransitionTo agree with canTransitionTo', () {
      expect(TaskState.created.nextStates, [TaskState.queued, TaskState.cancelled]);
      expect(TaskState.queued.nextStates, [TaskState.running, TaskState.cancelled]);
      expect(TaskState.running.nextStates, [TaskState.completed, TaskState.failed, TaskState.cancelled]);
      expect(TaskState.completed.nextStates, isEmpty);
      expect(TaskState.completed.hasNextState, isFalse);
      expect(TaskState.completed.isValidTerminalState, isTrue);

      TaskState.created.validateTransitionTo(TaskState.queued); // no throw

      expect(() => TaskState.running.validateTransitionTo(TaskState.created), throwsStateError);
      expect(
        () => TaskState.running.validateTransitionTo(TaskState.created),
        throwsA(predicate((e) => e.toString().contains('running -> created'))),
      );
    });

    test('copyWith is a fresh parse', () {
      expect(TaskState.running.copyWith('done'), TaskState('done'));
      expect(TaskState.isBuiltInValue(' cancelled '), isTrue);
      expect(TaskState.running.toString(), 'running');
    });
  });
}
