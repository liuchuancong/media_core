import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/audio/audio_coordinator.dart';
import 'package:media_core/src/audio/audio_focus.dart';
import 'package:media_core/src/audio/audio_session.dart';
import 'package:media_core/src/audio/global_audio_coordinator.dart';

/// A focus seam that records its calls and can be told to fail.
class _FakeFocus implements AudioFocus {
  final calls = <String>[];

  bool failRequest = false;

  @override
  Future<void> request() {
    calls.add('focus.request');

    if (failRequest) {
      return Future<void>.error(StateError('focus refused'));
    }

    return Future<void>.value();
  }

  @override
  Future<void> abandon() async {
    calls.add('focus.abandon');
  }
}

/// A session seam that records its calls.
class _FakeSession implements AudioSession {
  final calls = <String>[];

  @override
  Future<void> activate() async {
    calls.add('session.activate');
  }

  @override
  Future<void> deactivate() async {
    calls.add('session.deactivate');
  }
}

_AudioCoordinatorHarness _makeCoordinator(String name) => _AudioCoordinatorHarness(name);

class _AudioCoordinatorHarness {
  _AudioCoordinatorHarness(this.name);

  final String name;
  final focus = _FakeFocus();
  final session = _FakeSession();
  late final coordinator = AudioCoordinator(focus: focus, session: session);
}

void main() {
  group('GlobalAudioCoordinator ownership', () {
    test('a fresh arbiter has no owner', () {
      final arbiter = GlobalAudioCoordinator();

      expect(arbiter.owner.value, isNull);
    });

    test('the first claim grants ownership', () async {
      final arbiter = GlobalAudioCoordinator();
      final a = _makeCoordinator('a');
      arbiter.register(a.coordinator);

      await arbiter.claimOwnership(a.coordinator);

      expect(arbiter.owner.value, same(a.coordinator));
      expect(a.coordinator.hasFocus, isTrue);
    });

    test('claiming the current owner is a no-op', () async {
      final arbiter = GlobalAudioCoordinator();
      final a = _makeCoordinator('a');
      arbiter.register(a.coordinator);

      await arbiter.claimOwnership(a.coordinator);
      a.focus.calls.clear();

      await arbiter.claimOwnership(a.coordinator);

      expect(a.focus.calls, isEmpty); // no revoke, no re-grant
      expect(arbiter.owner.value, same(a.coordinator));
    });

    test('a second claim revokes the old owner then grants the new one', () async {
      final arbiter = GlobalAudioCoordinator();
      final a = _makeCoordinator('a');
      final b = _makeCoordinator('b');
      arbiter
        ..register(a.coordinator)
        ..register(b.coordinator);

      await arbiter.claimOwnership(a.coordinator);
      await arbiter.claimOwnership(b.coordinator);

      // Last-win: a lost focus before b got asked.
      expect(a.focus.calls, ['focus.request', 'focus.abandon']);
      expect(b.focus.calls, ['focus.request']);
      expect(a.coordinator.hasFocus, isFalse);
      expect(b.coordinator.hasFocus, isTrue);
      expect(arbiter.owner.value, same(b.coordinator));
    });

    test('a failed claim clears ownership and restores the previous holder', () async {
      final arbiter = GlobalAudioCoordinator();
      final a = _makeCoordinator('a');
      final b = _makeCoordinator('b');
      arbiter
        ..register(a.coordinator)
        ..register(b.coordinator);

      await arbiter.claimOwnership(a.coordinator);

      b.focus.failRequest = true;

      await expectLater(arbiter.claimOwnership(b.coordinator), throwsStateError);

      // The interrupted holder got the channel back, so nothing sits muted.
      expect(a.focus.calls, ['focus.request', 'focus.abandon', 'focus.request']);
      expect(a.coordinator.hasFocus, isTrue);
      expect(arbiter.owner.value, same(a.coordinator));
    });

    test('concurrent claims are serialized in call order', () async {
      final arbiter = GlobalAudioCoordinator();
      final a = _makeCoordinator('a');
      final b = _makeCoordinator('b');

      final first = arbiter.claimOwnership(a.coordinator);
      final second = arbiter.claimOwnership(b.coordinator);

      await first;
      await second;

      expect(arbiter.owner.value, same(b.coordinator));
      expect(a.coordinator.hasFocus, isFalse);
      expect(b.coordinator.hasFocus, isTrue);
    });

    test('releaseOwnership abandons the channel and clears the book', () async {
      final arbiter = GlobalAudioCoordinator();
      final a = _makeCoordinator('a');
      arbiter.register(a.coordinator);

      await arbiter.claimOwnership(a.coordinator);
      await arbiter.releaseOwnership();

      expect(a.focus.calls, ['focus.request', 'focus.abandon']);
      expect(arbiter.owner.value, isNull);
      expect(a.coordinator.hasFocus, isFalse);
      // The session stays configured — only the focus was given up.
      expect(a.coordinator.isSessionActive, isTrue);

      await arbiter.releaseOwnership(); // nothing to release

      expect(a.focus.calls, hasLength(2));
    });

    test('unregistering the owner clears the ownership book', () async {
      final arbiter = GlobalAudioCoordinator();
      final a = _makeCoordinator('a');
      final b = _makeCoordinator('b');
      arbiter
        ..register(a.coordinator)
        ..register(b.coordinator);

      await arbiter.claimOwnership(a.coordinator);
      await arbiter.claimOwnership(b.coordinator);

      arbiter.unregister(a.coordinator); // not the owner: book unchanged
      expect(arbiter.owner.value, same(b.coordinator));

      arbiter.unregister(b.coordinator);

      expect(arbiter.owner.value, isNull);
    });

    test('dispose clears the book and abandons the held focus', () async {
      final arbiter = GlobalAudioCoordinator();
      final a = _makeCoordinator('a');
      arbiter.register(a.coordinator);

      await arbiter.claimOwnership(a.coordinator);

      arbiter.dispose();
      await Future<void>.delayed(Duration.zero); // the abandon is fire-and-forget

      expect(a.focus.calls, ['focus.request', 'focus.abandon']);
      expect(arbiter.owner.value, isNull);
    });
  });
}
