import 'dart:async';

import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/slot_id.dart';
import 'package:media_core/src/models/slot/library.dart';
import 'package:media_core/src/slot/player_slot.dart';
import 'package:rxdart/rxdart.dart';

/// Manages player slots.
///
/// A [PlayerSlotManager] owns slot lifecycle.
///
/// Responsibilities:
///
/// - create slots
/// - assign players
/// - activate slots
/// - release slots
/// - expose slot states
///
/// It does not:
///
/// - create players
/// - create sessions
/// - control playback
///
/// Those belong to:
///
/// - PlayerFactory
/// - SessionManager
/// - SessionController
final class PlayerSlotManager {
  /// Creates slot manager.
  PlayerSlotManager();

  final Map<SlotId, PlayerSlot> _slots = {};

  final BehaviorSubject<List<PlayerSlotState>> _stateSubject = BehaviorSubject.seeded(const []);

  /// Stream of slot states.
  Stream<List<PlayerSlotState>> get states {
    return _stateSubject.stream;
  }

  /// Current slots.
  List<PlayerSlot> get slots {
    return _slots.values.toList(growable: false);
  }

  /// Number of slots.
  int get count {
    return _slots.length;
  }

  /// Creates a new slot, or returns the existing one unchanged.
  ///
  /// Creating over a live id must not clobber it: the manager hands slot
  /// objects out, so a host may still hold the previous one — replacing it
  /// would leave the manager and the host disagreeing about a slot that
  /// claims an assigned player. A create carries no new data, so the honest
  /// move is to hand back what is already there.
  PlayerSlot create(SlotId id) {
    final existing = _slots[id];
    if (existing != null) {
      return existing;
    }

    final slot = PlayerSlot(id: id);

    _slots[id] = slot;

    _publish();

    return slot;
  }

  /// Gets slot by id.
  PlayerSlot? get(SlotId id) {
    return _slots[id];
  }

  /// Assigns player and session.
  PlayerSlot? assign({required SlotId slotId, required PlayerId playerId, required SessionId sessionId}) {
    final slot = _slots[slotId];

    if (slot == null) {
      return null;
    }

    slot.assign(playerId: playerId, sessionId: sessionId);

    _publish();

    return slot;
  }

  /// Marks slot active.
  PlayerSlot? activate(SlotId slotId) {
    final slot = _slots[slotId];

    if (slot == null) {
      return null;
    }

    slot.activate();

    _publish();

    return slot;
  }

  /// Releases slot.
  PlayerSlot? release(SlotId slotId) {
    final slot = _slots[slotId];

    if (slot == null) {
      return null;
    }

    slot.release();

    _publish();

    return slot;
  }

  /// Clears slot assignment.
  PlayerSlot? clearSlot(SlotId slotId) {
    final slot = _slots[slotId];

    if (slot == null) {
      return null;
    }

    slot.clear();

    _publish();

    return slot;
  }

  /// Removes slot.
  ///
  /// The slot object leaves the manager here, but a host may still hold it;
  /// stamping it empty keeps that reference from reporting a session on a
  /// slot the manager no longer knows.
  bool remove(SlotId slotId) {
    final slot = _slots.remove(slotId);

    if (slot == null) {
      return false;
    }

    slot.clear();

    _publish();

    return true;
  }

  /// Clears all slots.
  ///
  /// Every outgoing slot is stamped empty first: a held reference must not
  /// keep claiming a session after the manager has let the slot go.
  void clear() {
    for (final slot in _slots.values) {
      slot.clear();
    }

    _slots.clear();

    _publish();
  }

  /// Publishes current states.
  void _publish() {
    _stateSubject.add(_slots.values.map((slot) => slot.toState()).toList(growable: false));
  }

  /// Disposes resources.
  ///
  /// The slots it lets go are stamped empty first, for the same reason as
  /// [remove]: a held reference must not outlive the manager still claiming
  /// a session.
  Future<void> dispose() async {
    for (final slot in _slots.values) {
      slot.clear();
    }

    await _stateSubject.close();

    _slots.clear();
  }
}
