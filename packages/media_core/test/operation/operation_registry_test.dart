import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/identity/operation_id.dart';
import 'package:media_core/src/operation/operation.dart';
import 'package:media_core/src/operation/operation_registry.dart';
import 'package:media_core/src/operation/operation_state.dart';
import 'package:media_core/src/operation/operation_tracker.dart';
import 'package:media_core/src/operation/operation_type.dart';

void main() {
  OperationId id(String value) => OperationId(value);

  Operation op(String value, {OperationState state = OperationState.created}) =>
      Operation(id: id(value), type: OperationType.play, state: state);

  group('isPending', () {
    test('only a created operation is pending; a running or terminal one is not', () {
      expect(op('created').isPending, isTrue);
      expect(op('running', state: OperationState.running).isPending, isFalse);
      expect(op('completed', state: OperationState.completed).isPending, isFalse);
      expect(op('failed', state: OperationState.failed).isPending, isFalse);
      expect(op('cancelled', state: OperationState.cancelled).isPending, isFalse);
    });

    test("the registry's active and pending buckets stay disjoint", () {
      final registry = OperationRegistry()
        ..register(op('created'))
        ..register(op('running', state: OperationState.running))
        ..register(op('done', state: OperationState.completed));

      expect(registry.pending.map((operation) => operation.id.value), ['created']);
      expect(registry.active.map((operation) => operation.id.value), ['running']);
      expect(registry.terminal.map((operation) => operation.id.value), ['done']);
      expect(registry.pendingCount, 1);
      expect(registry.activeCount, 1);
      expect(registry.hasPendingOperations, isTrue);
      expect(registry.firstPending?.id.value, 'created');
    });

    test("the tracker's buckets agree with the registry's", () {
      final tracker = OperationTracker();
      addTearDown(tracker.dispose);

      tracker
        ..track(op('created'))
        ..track(op('running', state: OperationState.running))
        ..track(op('done', state: OperationState.completed));

      expect(tracker.pending, hasLength(1));
      expect(tracker.running, hasLength(1));
      expect(tracker.terminal, hasLength(1));
      expect(tracker.pendingCount + tracker.runningCount + tracker.terminalCount, 3);
      expect(tracker.firstPending?.id.value, 'created');
    });
  });

  group('registration', () {
    test('a duplicate id is refused, and a batch is all or nothing', () {
      final registry = OperationRegistry()..register(op('a'));

      expect(() => registry.register(op('a')), throwsStateError);

      expect(() => registry.registerAll([op('b'), op('c'), op('b')]), throwsStateError);
      expect(registry.contains(id('b')), isFalse); // nothing of the batch landed
      expect(registry.contains(id('c')), isFalse);

      registry.registerOrReplace(op('a', state: OperationState.running));
      expect(registry.require(id('a')).state, OperationState.running);
    });

    test('updates keep the id and refuse strangers', () {
      final registry = OperationRegistry()..register(op('a'));

      expect(() => registry.update(op('ghost')), throwsStateError);
      expect(() => registry.updateWith(id('a'), (operation) => op('b')), throwsStateError);
      expect(registry.contains(id('b')), isFalse); // the id change left the original in place
      expect(registry.require(id('a')).id, id('a'));

      final updated = registry.updateWith(id('a'), (operation) => operation.start());
      expect(updated.state, OperationState.running);
      expect(registry.require(id('a')).state, OperationState.running);
    });
  });

  group('removal', () {
    test('only a terminal operation leaves through removeTerminal', () {
      final registry = OperationRegistry()
        ..register(op('running', state: OperationState.running))
        ..register(op('failed', state: OperationState.failed));

      expect(registry.removeTerminal(id('running')), isFalse);
      expect(registry.contains(id('running')), isTrue);

      expect(registry.removeTerminal(id('failed')), isTrue);
      expect(registry.contains(id('failed')), isFalse);
    });

    test('a sweep takes every terminal operation and counts them', () {
      final registry = OperationRegistry()
        ..register(op('created'))
        ..register(op('running', state: OperationState.running))
        ..register(op('done', state: OperationState.completed))
        ..register(op('failed', state: OperationState.failed))
        ..register(op('cancelled', state: OperationState.cancelled));

      expect(registry.removeTerminalOperations(), 3);
      expect(registry.ids.map((operation) => operation.value), unorderedEquals(['created', 'running']));
    });
  });

  group('lifecycle', () {
    test('a disposed registry refuses writes and ignores reads', () {
      final registry = OperationRegistry()
        ..register(op('a'))
        ..dispose()
        ..dispose(); // idempotent

      expect(() => registry.register(op('b')), throwsStateError);
      expect(registry.remove(id('a')), isNull);
      expect(registry.clear, returnsNormally);
      expect(registry.reset, returnsNormally);
      expect(registry.isActive, isFalse);
    });
  });
}
