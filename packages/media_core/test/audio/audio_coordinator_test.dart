import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/audio/audio_coordinator.dart';
import 'package:media_core/src/audio/audio_focus.dart';
import 'package:media_core/src/audio/audio_session.dart';
import 'package:media_core/src/models/audio/library.dart';

/// A focus seam that records its calls and can be told to fail.
class _FakeFocus implements AudioFocus {
  final calls = <String>[];

  bool failRequest = false;
  bool failAbandon = false;

  @override
  Future<void> request() {
    calls.add('focus.request');

    if (failRequest) {
      return Future<void>.error(StateError('focus refused'));
    }

    return Future<void>.value();
  }

  @override
  Future<void> abandon() {
    calls.add('focus.abandon');

    if (failAbandon) {
      return Future<void>.error(StateError('abandon refused'));
    }

    return Future<void>.value();
  }
}

/// A session seam that records its calls and can be told to fail.
class _FakeSession implements AudioSession {
  final calls = <String>[];

  bool failActivate = false;
  bool failDeactivate = false;

  @override
  Future<void> activate() {
    calls.add('session.activate');

    if (failActivate) {
      return Future<void>.error(StateError('activate refused'));
    }

    return Future<void>.value();
  }

  @override
  Future<void> deactivate() {
    calls.add('session.deactivate');

    if (failDeactivate) {
      return Future<void>.error(StateError('deactivate refused'));
    }

    return Future<void>.value();
  }
}

void main() {
  group('AudioCoordinator activate', () {
    test('a fresh coordinator reads idle and inactive at generation zero', () {
      final coordinator = AudioCoordinator(focus: _FakeFocus(), session: _FakeSession());

      expect(coordinator.hasFocus, isFalse);
      expect(coordinator.isSessionActive, isFalse);
      expect(coordinator.generation, 0);
      expect(coordinator.isDisposed, isFalse);
      expect(coordinator.focusState.value.status, AudioFocusStatus.idle);
      expect(coordinator.sessionState.value.status, AudioSessionStatus.inactive);
    });

    test('activate walks the session then the focus under one generation', () async {
      final coordinator = AudioCoordinator(focus: _FakeFocus(), session: _FakeSession());

      await coordinator.activate();

      expect(coordinator.isSessionActive, isTrue);
      expect(coordinator.hasFocus, isTrue);
      expect(coordinator.generation, 1);
      expect(coordinator.sessionState.value.status, AudioSessionStatus.active);
      expect(coordinator.sessionState.value.generation, 1);
      expect(coordinator.focusState.value.status, AudioFocusStatus.focused);
      expect(coordinator.focusState.value.generation, 1);
    });

    test('activate is idempotent once seated and focused', () async {
      final focus = _FakeFocus();
      final coordinator = AudioCoordinator(focus: focus, session: _FakeSession());

      await coordinator.activate();
      await coordinator.activate();

      expect(focus.calls, hasLength(1));
      expect(coordinator.generation, 1); // no extra lifecycle bump
    });

    test('a failed session request emits the error state and never asks for focus', () async {
      final focus = _FakeFocus()..failRequest = false;
      final session = _FakeSession()..failActivate = true;
      final coordinator = AudioCoordinator(focus: focus, session: session);

      await expectLater(coordinator.activate(), throwsStateError);

      expect(focus.calls, isEmpty);
      expect(coordinator.sessionState.value.status, AudioSessionStatus.error);
      expect(coordinator.isSessionActive, isFalse);
    });

    test('a failed focus request rolls the session back to inactive', () async {
      final focus = _FakeFocus()..failRequest = true;
      final session = _FakeSession();
      final coordinator = AudioCoordinator(focus: focus, session: session);

      await expectLater(coordinator.activate(), throwsStateError);

      expect(session.calls, ['session.activate', 'session.deactivate']);
      expect(coordinator.sessionState.value.status, AudioSessionStatus.inactive);
      expect(coordinator.focusState.value.status, AudioFocusStatus.error);
      expect(coordinator.isSessionActive, isFalse);
    });
  });

  group('AudioCoordinator deactivate and abandon', () {
    test('deactivate walks focus first, then the session', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final coordinator = AudioCoordinator(focus: focus, session: session);

      await coordinator.activate();
      focus.calls.clear();
      session.calls.clear();

      await coordinator.deactivate();

      expect(focus.calls, ['focus.abandon']);
      expect(session.calls, ['session.deactivate']);
      expect(coordinator.focusState.value.status, AudioFocusStatus.abandoned);
      expect(coordinator.sessionState.value.status, AudioSessionStatus.inactive);
      expect(coordinator.generation, 2);
    });

    test('deactivate still bumps the generation when nothing is seated', () async {
      final coordinator = AudioCoordinator(focus: _FakeFocus(), session: _FakeSession());

      await coordinator.deactivate();

      // Declaration shape: the walk owns one generation per run whether or
      // not anything was seated.
      expect(coordinator.generation, 1);
    });

    test('abandonFocus keeps the session and stamps its own generation', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final coordinator = AudioCoordinator(focus: focus, session: session);

      await coordinator.activate();
      await coordinator.abandonFocus();

      expect(focus.calls, ['focus.request', 'focus.abandon']);
      expect(session.calls, ['session.activate']); // session untouched
      expect(coordinator.hasFocus, isFalse);
      expect(coordinator.isSessionActive, isTrue);
      expect(coordinator.focusState.value.status, AudioFocusStatus.abandoned);
      expect(coordinator.focusState.value.generation, 2);

      await coordinator.abandonFocus(); // nothing to drop

      expect(focus.calls, hasLength(2));
      expect(coordinator.generation, 2); // no-op does not bump
    });

    test('a failing abandon emits the error state and keeps the flag', () async {
      final focus = _FakeFocus()..failAbandon = true;
      final coordinator = AudioCoordinator(focus: focus, session: _FakeSession());

      await coordinator.activate();
      focus.failAbandon = true;

      await expectLater(coordinator.deactivate(), throwsStateError);

      // Unlike the manager, the coordinator keeps its books when the
      // platform refuses — the error state tells the story instead.
      expect(coordinator.hasFocus, isTrue);
      expect(coordinator.focusState.value.status, AudioFocusStatus.error);
    });
  });

  group('AudioCoordinator requestFocus', () {
    test('a standing session survives a failed focus request', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final coordinator = AudioCoordinator(focus: focus, session: session);

      await coordinator.activate();
      await coordinator.abandonFocus();
      focus.failRequest = true;
      session.calls.clear();

      await expectLater(coordinator.requestFocus(), throwsStateError);

      // The session was seated before this call — requestFocus preserves it.
      expect(session.calls, isEmpty);
      expect(coordinator.isSessionActive, isTrue);
      expect(coordinator.focusState.value.status, AudioFocusStatus.error);
    });

    test('a session this call bootstraps rolls back when focus fails', () async {
      final focus = _FakeFocus()..failRequest = true;
      final session = _FakeSession();
      final coordinator = AudioCoordinator(focus: focus, session: session);

      await expectLater(coordinator.requestFocus(), throwsStateError);

      // The doc promises the [activate] lifecycle when the call bootstraps
      // the session — and activate rolls the session back on focus failure.
      // The old implementation skipped that rollback and left an active
      // session nobody held focus for.
      expect(session.calls, ['session.activate', 'session.deactivate']);
      expect(coordinator.isSessionActive, isFalse);
      expect(coordinator.sessionState.value.status, AudioSessionStatus.inactive);
      expect(coordinator.focusState.value.status, AudioFocusStatus.error);
    });

    test('requestFocus completes the bootstrap when focus succeeds', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final coordinator = AudioCoordinator(focus: focus, session: session);

      await coordinator.requestFocus();

      expect(session.calls, ['session.activate']);
      expect(focus.calls, ['focus.request']);
      expect(coordinator.isSessionActive, isTrue);
      expect(coordinator.hasFocus, isTrue);
    });
  });

  group('AudioCoordinator external reconciliation', () {
    test('updateFocusState adopts the reported focus flag', () {
      final coordinator = AudioCoordinator(focus: _FakeFocus(), session: _FakeSession())
        ..updateFocusState(AudioFocusState.focused(generation: 1));

      expect(coordinator.hasFocus, isTrue);
      expect(coordinator.focusState.value.status, AudioFocusStatus.focused);
      expect(coordinator.generation, 1);

      coordinator.updateFocusState(AudioFocusState.transientLoss(generation: 1));

      expect(coordinator.hasFocus, isFalse);
    });

    test('updateSessionState adopts the reported active flag', () {
      final coordinator = AudioCoordinator(focus: _FakeFocus(), session: _FakeSession())
        ..updateSessionState(AudioSessionState.active(generation: 1));

      expect(coordinator.isSessionActive, isTrue);
      expect(coordinator.sessionState.value.status, AudioSessionStatus.active);
    });

    test('stale generations are ignored', () {
      final coordinator = AudioCoordinator(focus: _FakeFocus(), session: _FakeSession())
        ..updateFocusState(AudioFocusState.focused(generation: 5))
        ..updateFocusState(AudioFocusState.lost(generation: 3)); // stale

      expect(coordinator.hasFocus, isTrue); // the stale report never landed
      expect(coordinator.generation, 5);

      coordinator.updateSessionState(AudioSessionState.active(generation: 2)); // stale

      expect(coordinator.isSessionActive, isFalse);
    });

    test('a future generation fast-forwards the gate', () {
      final coordinator = AudioCoordinator(focus: _FakeFocus(), session: _FakeSession())
        ..updateFocusState(AudioFocusState.focused(generation: 7));

      expect(coordinator.generation, 7); // the gate moved forward

      coordinator.updateFocusState(AudioFocusState.lost(generation: 6)); // now stale

      expect(coordinator.hasFocus, isTrue);
    });

    test('a disposed coordinator refuses reconciliation', () async {
      final coordinator = AudioCoordinator(focus: _FakeFocus(), session: _FakeSession());

      await coordinator.dispose();

      expect(() => coordinator.updateFocusState(AudioFocusState.focused(generation: 1)), throwsStateError);
      expect(() => coordinator.updateSessionState(AudioSessionState.active(generation: 1)), throwsStateError);
    });
  });

  group('AudioCoordinator disposal', () {
    test('dispose tears down, stamps disposed states and closes the streams', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final coordinator = AudioCoordinator(focus: focus, session: session);

      await coordinator.activate();

      await coordinator.dispose();

      expect(focus.calls, contains('focus.abandon'));
      expect(session.calls, contains('session.deactivate'));
      expect(coordinator.isDisposed, isTrue);

      final lateFocus = <AudioFocusState>[];
      final lateFocusSubscription = coordinator.focusState.listen(lateFocus.add);
      await Future<void>.delayed(Duration.zero);
      await lateFocusSubscription.cancel();

      expect(lateFocus.first.status, AudioFocusStatus.disposed); // last value before close
      expect(lateFocus.last.status, AudioFocusStatus.disposed);
    });

    test('a disposed coordinator refuses lifecycle operations', () async {
      final coordinator = AudioCoordinator(focus: _FakeFocus(), session: _FakeSession());

      await coordinator.dispose();

      await expectLater(coordinator.activate(), throwsStateError);
      await expectLater(coordinator.deactivate(), throwsStateError);
      await expectLater(coordinator.requestFocus(), throwsStateError);
      await expectLater(coordinator.abandonFocus(), throwsStateError);
    });

    test('dispose is idempotent', () async {
      final focus = _FakeFocus();
      final coordinator = AudioCoordinator(focus: focus, session: _FakeSession());

      await coordinator.activate();
      await coordinator.dispose();
      await coordinator.dispose();

      expect(focus.calls, hasLength(2)); // one request, one abandon
    });
  });
}
