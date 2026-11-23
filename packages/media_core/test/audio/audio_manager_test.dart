import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/audio/audio_focus.dart';
import 'package:media_core/src/audio/audio_manager.dart';
import 'package:media_core/src/audio/audio_session.dart';

/// A focus seam that records its calls and can be told to fail.
class _FakeFocus implements AudioFocus {
  final calls = <String>[];

  bool failRequest = false;
  bool failAbandon = false;

  Completer<void>? gate;

  @override
  Future<void> request() {
    calls.add('focus.request');

    if (gate != null) {
      return gate!.future.then((_) {
        if (failRequest) {
          throw StateError('focus refused');
        }
      });
    }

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
  group('AudioManager lifecycle', () {
    test('a fresh manager reads enabled, inactive and unfocused', () {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      expect(manager.isEnabled, isTrue);
      expect(manager.isActive, isFalse);
      expect(manager.hasFocus, isFalse);
      expect(manager.isDisposed, isFalse);
      expect(manager.enabled.value, isTrue);
      expect(manager.active.value, isFalse);
      expect(manager.focused.value, isFalse);
      expect(focus.calls, isEmpty);
      expect(session.calls, isEmpty);
    });

    test('activate seats the session before it asks for focus', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.activate();

      expect(session.calls, ['session.activate']);
      expect(focus.calls, ['focus.request']);
      expect(manager.isActive, isTrue);
      expect(manager.hasFocus, isTrue);
      expect(manager.active.value, isTrue);
      expect(manager.focused.value, isTrue);
    });

    test('activate is idempotent once active and focused', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.activate();
      await manager.activate();

      expect(focus.calls, hasLength(1));
      expect(session.calls, hasLength(1));
    });

    test('a disabled manager turns activate into a quiet no-op', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.setEnabled(value: false);
      await manager.activate();

      expect(focus.calls, isEmpty);
      expect(session.calls, isEmpty);
      expect(manager.isActive, isFalse);
    });

    test('setEnabled(false) releases focus before it leaves the session', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.activate();
      focus.calls.clear();
      session.calls.clear();

      await manager.setEnabled(value: false);

      expect(focus.calls, ['focus.abandon']); // focus first
      expect(session.calls, ['session.deactivate']);
      expect(manager.isEnabled, isFalse);
      expect(manager.isActive, isFalse);
      expect(manager.hasFocus, isFalse);
    });

    test('setEnabled to the current value is a no-op', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.setEnabled(value: true);

      expect(focus.calls, isEmpty);
      expect(session.calls, isEmpty);
    });

    test('re-enabling does not silently reactivate the subsystem', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.setEnabled(value: false);
      await manager.setEnabled(value: true);

      expect(manager.isEnabled, isTrue);
      expect(manager.isActive, isFalse);
      expect(focus.calls, isEmpty);
    });

    test('abandonFocus keeps the session while dropping focus', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.activate();
      focus.calls.clear();
      session.calls.clear();

      await manager.abandonFocus();

      expect(focus.calls, ['focus.abandon']);
      expect(session.calls, isEmpty); // session untouched
      expect(manager.hasFocus, isFalse);
      expect(manager.isActive, isTrue);

      await manager.abandonFocus(); // second abandon: nothing to drop

      expect(focus.calls, hasLength(1));
    });

    test('activate after abandonFocus reuses the standing session', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.activate();
      await manager.abandonFocus();
      focus.calls.clear();
      session.calls.clear();

      await manager.activate();

      expect(session.calls, isEmpty); // the session was never left
      expect(focus.calls, ['focus.request']);
      expect(manager.hasFocus, isTrue);
    });

    test('a failed focus request rolls back the session it activated', () async {
      final focus = _FakeFocus()..failRequest = true;
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await expectLater(manager.activate(), throwsStateError);

      expect(session.calls, ['session.activate', 'session.deactivate']);
      expect(manager.isActive, isFalse);
      expect(manager.hasFocus, isFalse);
    });

    test('requestFocus bootstraps an inactive subsystem and rolls back on failure', () async {
      final focusOk = _FakeFocus();
      final session = _FakeSession();
      final okManager = AudioManager(focus: focusOk, session: session);

      await okManager.requestFocus();

      expect(okManager.isActive, isTrue);
      expect(okManager.hasFocus, isTrue);

      final focusBad = _FakeFocus()..failRequest = true;
      final badSession = _FakeSession();
      final badManager = AudioManager(focus: focusBad, session: badSession);

      await expectLater(badManager.requestFocus(), throwsStateError);

      expect(badSession.calls, ['session.activate', 'session.deactivate']);
      expect(badManager.isActive, isFalse);
    });

    test('deactivate walks focus then session and is idempotent', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.activate();
      focus.calls.clear();
      session.calls.clear();

      await manager.deactivate();
      await manager.deactivate();

      expect(focus.calls, ['focus.abandon']);
      expect(session.calls, ['session.deactivate']);
      expect(manager.isActive, isFalse);
      expect(manager.hasFocus, isFalse);
    });

    test('a failing abandon does not stop the session teardown', () async {
      final focus = _FakeFocus()..failAbandon = true;
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.activate();
      session.calls.clear();

      await expectLater(manager.deactivate(), throwsStateError);

      // The books were cleared even though the platform refused: the
      // teardown is best-effort and the first error is rethrown, never
      // swallowed at the cost of leaving the session seated.
      expect(session.calls, ['session.deactivate']);
      expect(manager.hasFocus, isFalse);
      expect(manager.isActive, isFalse);
    });

    test('queued lifecycle operations run one after another', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      final holdActivate = Completer<void>();
      focus.gate = holdActivate;

      final first = manager.activate();
      final second = manager.deactivate();

      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(session.calls, ['session.activate']); // deactivate still queued
      expect(focus.calls, ['focus.request']);

      holdActivate.complete();
      await first;
      await second;

      expect(focus.calls, ['focus.request', 'focus.abandon']);
      expect(session.calls, ['session.activate', 'session.deactivate']);
      expect(manager.isActive, isFalse);
    });

    test('a failed operation does not wedge the queue for later ones', () async {
      final focus = _FakeFocus()..failRequest = true;
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await expectLater(manager.activate(), throwsStateError);

      focus.failRequest = false;

      await manager.deactivate(); // runs although the previous op failed

      expect(session.calls, ['session.activate', 'session.deactivate']);
    });
  });

  group('AudioManager streams and disposal', () {
    test('late subscribers get the latest value on every stream', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.activate();

      expect(manager.enabled.value, isTrue);
      expect(manager.active.value, isTrue);
      expect(manager.focused.value, isTrue);

      await manager.dispose();
    });

    test('dispose tears the subsystem down and closes the streams', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.activate();

      final seen = <bool>[];
      final subscription = manager.focused.listen(seen.add);

      await manager.dispose();
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(focus.calls, contains('focus.abandon'));
      expect(session.calls, contains('session.deactivate'));
      expect(manager.isDisposed, isTrue);
      expect(seen, [true, false]); // the replayed focus, then the teardown release

      final lateValues = <bool>[];
      final lateSubscription = manager.active.listen(lateValues.add);
      await Future<void>.delayed(Duration.zero);
      await lateSubscription.cancel();

      // The teardown released the session, so the last seated value is
      // false — the latecomer replays it, then the stream is done.
      expect(lateValues, [false]);
    });

    test('dispose is idempotent', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      // Nothing was ever seated: disposal makes no platform calls.
      await manager.dispose();
      await manager.dispose();

      expect(focus.calls, isEmpty);
      expect(session.calls, isEmpty);
      expect(manager.isDisposed, isTrue);
    });

    test('a disposed manager refuses lifecycle operations', () async {
      final focus = _FakeFocus();
      final session = _FakeSession();
      final manager = AudioManager(focus: focus, session: session);

      await manager.dispose();

      await expectLater(manager.activate(), throwsStateError);
      await expectLater(manager.deactivate(), throwsStateError);
      await expectLater(manager.requestFocus(), throwsStateError);
      await expectLater(manager.abandonFocus(), throwsStateError);
      await expectLater(manager.setEnabled(value: false), throwsStateError);
    });
  });
}
