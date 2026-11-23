import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/slot_id.dart';
import 'package:media_core/src/models/slot/library.dart';
import 'package:media_core/src/slot/player_slot.dart';
import 'package:media_core/src/slot/player_slot_manager.dart';

void main() {
  group('PlayerSlotManager', () {
    test('a created slot is reachable and published', () async {
      final manager = PlayerSlotManager()..create(SlotId('main'));

      expect(manager.count, 1);
      expect(manager.get(SlotId('main')), isNotNull);
      expect(manager.slots.single.id, SlotId('main'));

      final published = await manager.states.first;
      expect(published.single.status, PlayerSlotStatus.empty);
    });

    test('creating over a live id hands back the same slot, assignment intact', () {
      final manager = PlayerSlotManager()..create(SlotId('main'));
      final first = manager.get(SlotId('main'))!;
      manager.assign(slotId: SlotId('main'), playerId: PlayerId('p1'), sessionId: SessionId('s1'));

      final second = manager.create(SlotId('main'));

      expect(identical(first, second), isTrue); // no orphan behind the manager's back
      expect(manager.count, 1);
      expect(second.isAssigned, isTrue); // the assignment survived the re-create
      expect(second.playerId, PlayerId('p1'));
    });

    test('the lifecycle publishes empty, assigned, active, releasing in order', () async {
      final manager = PlayerSlotManager();
      final snapshots = <List<PlayerSlotStatus>>[];
      final subscription = manager.states.listen((states) => snapshots.add(states.map((s) => s.status).toList()));

      manager
        ..create(SlotId('main'))
        ..assign(slotId: SlotId('main'), playerId: PlayerId('p1'), sessionId: SessionId('s1'))
        ..activate(SlotId('main'))
        ..release(SlotId('main'));

      await Future<void>.delayed(Duration.zero);

      expect(snapshots, [
        <PlayerSlotStatus>[], // the seed
        [PlayerSlotStatus.empty],
        [PlayerSlotStatus.assigned],
        [PlayerSlotStatus.active],
        [PlayerSlotStatus.releasing],
      ]);

      await subscription.cancel();
    });

    test('clearSlot returns an assigned slot to empty and forgets its ids', () {
      final manager = PlayerSlotManager()
        ..create(SlotId('main'))
        ..assign(slotId: SlotId('main'), playerId: PlayerId('p1'), sessionId: SessionId('s1'));

      final cleared = manager.clearSlot(SlotId('main'))!;

      expect(cleared.isEmpty, isTrue);
      expect(cleared.playerId, isNull);
      expect(cleared.sessionId, isNull);
      expect(manager.count, 1); // the slot stays, only the assignment went
    });

    test('a command for an unknown slot answers null and publishes nothing', () async {
      final manager = PlayerSlotManager()..create(SlotId('main'));
      final states = <List<PlayerSlotState>>[];
      final subscription = manager.states.listen(states.add);

      expect(manager.assign(slotId: SlotId('ghost'), playerId: PlayerId('p'), sessionId: SessionId('s')), isNull);
      expect(manager.activate(SlotId('ghost')), isNull);
      expect(manager.release(SlotId('ghost')), isNull);
      expect(manager.clearSlot(SlotId('ghost')), isNull);
      expect(manager.remove(SlotId('ghost')), isFalse);
      expect(manager.get(SlotId('ghost')), isNull);

      await Future<void>.delayed(Duration.zero);

      // The ghost commands published nothing: the listener holds only the
      // latest value (the one create publication), nothing after it.
      expect(states, hasLength(1));

      await subscription.cancel();
    });

    test('a removed slot leaves the ledger and reads empty to whoever held it', () async {
      final manager = PlayerSlotManager()
        ..create(SlotId('main'))
        ..assign(slotId: SlotId('main'), playerId: PlayerId('p1'), sessionId: SessionId('s1'))
        ..activate(SlotId('main'));
      final held = manager.get(SlotId('main'))!;

      expect(manager.remove(SlotId('main')), isTrue);
      expect(manager.remove(SlotId('main')), isFalse); // already gone

      expect(manager.count, 0);
      expect(held.isActive, isFalse); // the stamp: no session on a forgotten slot
      expect(held.isEmpty, isTrue);
      expect(held.playerId, isNull);

      final published = await manager.states.first;
      expect(published, isEmpty);
    });

    test('clear lets every slot go, and the held references read empty', () async {
      final manager = PlayerSlotManager()
        ..create(SlotId('main'))
        ..create(SlotId('pip'))
        ..assign(slotId: SlotId('pip'), playerId: PlayerId('p2'), sessionId: SessionId('s2'));
      final pip = manager.get(SlotId('pip'))!;

      manager.clear();

      expect(manager.count, 0);
      expect(pip.playerId, isNull); // the stamp reached the held reference
      expect(pip.isEmpty, isTrue);

      final published = await manager.states.first;
      expect(published, isEmpty);
    });

    test('dispose closes the states stream and stamps the slots it lets go', () async {
      final manager = PlayerSlotManager()
        ..create(SlotId('main'))
        ..assign(slotId: SlotId('main'), playerId: PlayerId('p1'), sessionId: SessionId('s1'));
      final held = manager.get(SlotId('main'))!;

      await manager.dispose();

      expect(held.isAssigned, isFalse); // the stamp, same as remove
      expect(held.isEmpty, isTrue);
      expect(manager.count, 0);

      // A late listener gets the last snapshot, then the end of the stream.
      await expectLater(manager.states, emitsInOrder([isA<List<PlayerSlotState>>(), emitsDone]));
    });
  });

  group('PlayerSlot', () {
    test('the lifecycle walks empty to assigned to active to releasing to empty', () {
      final slot = PlayerSlot(id: SlotId('main'));
      expect(slot.isEmpty, isTrue);

      slot.assign(playerId: PlayerId('p1'), sessionId: SessionId('s1'));
      expect(slot.isAssigned, isTrue);
      expect(slot.playerId, PlayerId('p1'));
      expect(slot.sessionId, SessionId('s1'));

      slot.activate();
      expect(slot.isActive, isTrue);

      slot.release();
      expect(slot.isReleasing, isTrue);

      slot.clear();
      expect(slot.isEmpty, isTrue);
      expect(slot.playerId, isNull);
      expect(slot.sessionId, isNull);
    });

    test('a state snapshot carries the ids and status it was given', () {
      final slot = PlayerSlot(id: SlotId('main'))
        ..assign(playerId: PlayerId('p1'), sessionId: SessionId('s1'))
        ..activate();

      final state = slot.toState();

      expect(state.slotId, SlotId('main'));
      expect(state.status, PlayerSlotStatus.active);
      expect(state.matchesPlayer(PlayerId('p1')), isTrue);
      expect(state.matchesSession(SessionId('s1')), isTrue);
      expect(state.matchesSlot(SlotId('other')), isFalse);
    });
  });
}
