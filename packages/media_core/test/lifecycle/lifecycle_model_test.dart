import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/lifecycle/lifecycle_snapshot.dart';
import 'package:media_core/src/models/lifecycle/library.dart';

void main() {
  group('LifecycleState flags', () {
    test('a default state has no phase at all', () {
      final state = LifecycleState.of();

      expect(state.created, isFalse);
      expect(state.initialized, isFalse);
      expect(state.active, isFalse);
      expect(state.paused, isFalse);
      expect(state.inactive, isFalse);
      expect(state.detached, isFalse);
      expect(state.disposing, isFalse);
      expect(state.disposed, isFalse);
    });

    test('the of() factory carries every flag it is given', () {
      final state = LifecycleState.of(created: true, initialized: true);

      expect(state.created, isTrue);
      expect(state.initialized, isTrue);
      expect(state.active, isFalse);
    });

    test('markCreated and markInitialized layer on without touching others', () {
      final state = LifecycleState.of().markCreated();

      expect(state.created, isTrue);
      expect(state.initialized, isFalse);

      final initialized = state.markInitialized();

      expect(initialized.created, isTrue); // layered, not replaced
      expect(initialized.initialized, isTrue);
    });

    test('markActive clears the surface-flags rivals but keeps the identity ones', () {
      final state = LifecycleState.of(created: true, initialized: true, paused: true, inactive: true, detached: true);

      final active = state.markActive();

      expect(active.active, isTrue);
      expect(active.paused, isFalse);
      expect(active.inactive, isFalse);
      expect(active.detached, isFalse);
      expect(active.created, isTrue); // identity history survives surface moves
      expect(active.initialized, isTrue);
    });

    test('markPaused keeps the player active', () {
      final state = LifecycleState.of(created: true, initialized: true, active: true).markPaused();

      expect(state.paused, isTrue);
      expect(state.active, isTrue); // "a pause that keeps the player active"
      expect(state.inactive, isFalse);
    });

    test('markInactive releases the surface', () {
      final state = LifecycleState.of(active: true, paused: true).markInactive();

      expect(state.inactive, isTrue);
      expect(state.active, isFalse);
      expect(state.paused, isFalse);
    });

    test('markDetached claims detached and drops the surface flags', () {
      final state = LifecycleState.of(active: true, paused: true, inactive: true).markDetached();

      expect(state.detached, isTrue);
      expect(state.active, isFalse);
      expect(state.paused, isFalse);
      expect(state.inactive, isFalse);
    });

    test('markDisposing starts the wind-down but leaves detached standing', () {
      final state = LifecycleState.of(active: true, detached: true).markDisposing();

      expect(state.disposing, isTrue);
      expect(state.active, isFalse);
      expect(state.detached, isTrue); // detached ahead of disposal: kept
    });

    test('markDisposed lands terminal and clears the wind-down flag', () {
      final state = LifecycleState.of(detached: true, disposing: true, created: true).markDisposed();

      expect(state.disposed, isTrue);
      expect(state.disposing, isFalse);
      expect(state.active, isFalse);
      expect(state.inactive, isFalse);
      expect(state.detached, isTrue); // detached survives into the terminal state
      expect(state.created, isTrue); // history flags survive too
    });

    test('the derived rows read their flags', () {
      expect(LifecycleState.of().isAlive, isTrue);
      expect(LifecycleState.of(disposed: true).isAlive, isFalse);
      expect(LifecycleState.of(disposed: true).isTerminal, isTrue);

      expect(LifecycleState.of(initialized: true).isReady, isTrue);
      expect(LifecycleState.of(initialized: true, disposing: true).isReady, isFalse);
      expect(LifecycleState.of().isReady, isFalse);
    });

    test('two states with equal flags are one value', () {
      expect(LifecycleState.of(created: true), LifecycleState.of(created: true));
      expect(LifecycleState.of(created: true).hashCode, LifecycleState.of(created: true).hashCode);
      expect(LifecycleState.of(created: true), isNot(LifecycleState.of(initialized: true)));
    });
  });

  group('LifecycleEventType', () {
    test('the enum covers the nine transitions', () {
      expect(LifecycleEventType.values, hasLength(9));
      expect(LifecycleEventType.values.first, LifecycleEventType.created);
      expect(LifecycleEventType.values.last, LifecycleEventType.disposed);
    });
  });

  group('LifecycleEvent', () {
    test('of carries the type and the caller stamp', () {
      final moment = DateTime(2026, 6);

      final event = LifecycleEvent.of(type: LifecycleEventType.activated, timestamp: moment);

      expect(event.type, LifecycleEventType.activated);
      expect(event.timestamp, moment);
    });

    test('of leaves the timestamp open when the caller does not care', () {
      final event = LifecycleEvent.of(type: LifecycleEventType.paused);

      expect(event.timestamp, isNull);
    });

    test('now stamps the clock time', () {
      final moment = DateTime(2026, 6);

      final event = withClock(Clock.fixed(moment), () => LifecycleEvent.now(LifecycleEventType.resumed));

      expect(event.type, LifecycleEventType.resumed);
      expect(event.timestamp, moment);
    });

    test('events with the same rows are one value', () {
      final moment = DateTime(2026, 6);

      expect(
        LifecycleEvent.of(type: LifecycleEventType.created, timestamp: moment),
        LifecycleEvent.of(type: LifecycleEventType.created, timestamp: moment),
      );
      expect(
        LifecycleEvent.of(type: LifecycleEventType.created),
        isNot(LifecycleEvent.of(type: LifecycleEventType.disposed)),
      );
    });
  });

  group('LifecycleSnapshot', () {
    test('initial reports the not-yet-created phase without a stamp', () {
      final snapshot = LifecycleSnapshot.initial();

      expect(snapshot.state.created, isFalse);
      expect(snapshot.updatedAt, isNull);
      expect(snapshot.isDisposed, isFalse);
      expect(snapshot.isActive, isFalse);
    });

    test('the delegates read their state', () {
      final snapshot = LifecycleSnapshot(state: LifecycleState.of(disposed: true));

      expect(snapshot.isDisposed, isTrue);
      expect(snapshot.isActive, isFalse);

      final active = LifecycleSnapshot(state: LifecycleState.of(active: true));

      expect(active.isActive, isTrue);
    });

    test('copyWith replaces the rows it names and cannot clear them', () {
      final moment = DateTime(2026, 6);
      final snapshot = LifecycleSnapshot(state: LifecycleState.of(active: true), updatedAt: moment);

      final moved = snapshot.copyWith(state: LifecycleState.of(inactive: true));

      expect(moved.state.inactive, isTrue);
      expect(moved.updatedAt, moment); // kept

      final stamped = snapshot.copyWith(updatedAt: DateTime(2027));

      expect(stamped.updatedAt, DateTime(2027));
      expect(stamped.state, snapshot.state);
    });

    test('snapshots with the same rows are one value', () {
      final moment = DateTime(2026, 6);

      expect(
        LifecycleSnapshot(state: LifecycleState.of(active: true), updatedAt: moment),
        LifecycleSnapshot(state: LifecycleState.of(active: true), updatedAt: moment),
      );
      expect(
        LifecycleSnapshot(state: LifecycleState.of(active: true)),
        isNot(LifecycleSnapshot(state: LifecycleState.of(active: true), updatedAt: moment)),
      );
    });

    test('toMap spells the state dump and the iso stamp', () {
      final moment = DateTime(2026, 6);

      final stamped = LifecycleSnapshot(state: LifecycleState.of(active: true), updatedAt: moment);

      final map = stamped.toMap();

      expect(map['state'], contains('LifecycleState')); // built_value dump: lossy but readable
      expect(map['state'], contains('active'));
      expect(map['state'], contains('true'));
      expect(map['updatedAt'], moment.toIso8601String());

      final unstamped = LifecycleSnapshot.initial().toMap();

      expect(unstamped['updatedAt'], isNull);
    });
  });
}
