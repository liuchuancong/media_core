import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/audio/library.dart';
import 'package:media_core/src/models/audio/library.dart';

void main() {
  group('AudioMute', () {
    test('the two presets read their own value', () {
      expect(const AudioMute.muted().isMuted, isTrue);
      expect(const AudioMute.unmuted().isUnmuted, isTrue);
      expect(const AudioMute.muted().isUnmuted, isFalse);
    });

    test('mute, unmute and toggle compose', () {
      expect(const AudioMute.unmuted().mute().isMuted, isTrue);
      expect(const AudioMute.muted().unmute().isUnmuted, isTrue);
      expect(const AudioMute.unmuted().toggle().isMuted, isTrue);
      expect(const AudioMute.muted().toggle().isMuted, isFalse);
    });

    test('copyWith replaces and cannot clear', () {
      expect(const AudioMute.unmuted().copyWith(value: true).isMuted, isTrue);
      expect(const AudioMute.muted().copyWith(), const AudioMute.muted());
    });

    test('two mutes with the same value are one value', () {
      expect(const AudioMute.muted(), const AudioMute(value: true));
      expect(const AudioMute.muted(), isNot(const AudioMute.unmuted()));
      expect(const AudioMute.muted().toString(), 'AudioMute(true)');
    });
  });

  group('AudioVolume', () {
    test('the constructor refuses out-of-range values', () {
      // An assert, not an ArgumentError: the range check is a debug
      // contract on the constructor, not a runtime rejection path.
      expect(() => AudioVolume(-0.1), throwsA(isA<AssertionError>()));
      expect(() => AudioVolume(1.5), throwsA(isA<AssertionError>()));
      expect(() => AudioVolume.percent(50), returnsNormally);
    });

    test('percent clamps into the range', () {
      expect(AudioVolume.percent(50).value, 0.5);
      expect(AudioVolume.percent(-20).value, 0.0);
      expect(AudioVolume.percent(150).value, 1.0);
    });

    test('the presets sit on their steps', () {
      expect(AudioVolume.muted.value, 0.0);
      expect(AudioVolume.quiet.value, 0.25);
      expect(AudioVolume.medium.value, 0.5);
      expect(AudioVolume.loud.value, 0.75);
      expect(AudioVolume.full.value, 1.0);
    });

    test('the derived rows read the value', () {
      expect(AudioVolume.muted.isZero, isTrue);
      expect(AudioVolume.full.isFull, isTrue);
      expect(AudioVolume.muted.isAudible, isFalse);
      expect(AudioVolume.quiet.isAudible, isTrue);
      expect(AudioVolume.medium.percent, 50.0);
      expect(AudioVolume.quiet.toDouble(), 0.25);
    });

    test('clamped and copyWith both clamp out-of-range input', () {
      expect(const AudioVolume(0.45).clamped().value, 0.45);
      expect(const AudioVolume(0.45).copyWith(value: 2).value, 1.0);
      expect(const AudioVolume(0.45).copyWith(value: -1).value, 0.0);
      expect(const AudioVolume(0.45).copyWith(), const AudioVolume(0.45));
    });

    test('two volumes with the same value are one value', () {
      // Same value via a different construction path: percent(50) lands on 0.5.
      expect(AudioVolume.medium, AudioVolume.percent(50));
      expect(AudioVolume.medium, isNot(const AudioVolume(0.4)));
      expect(AudioVolume.medium.toString(), 'AudioVolume(0.5)');
    });
  });

  group('AudioRoute', () {
    test('a bare route is available and not default', () {
      final route = AudioRoute.of(id: 'r1', name: 'Speaker');

      expect(route.id, 'r1');
      expect(route.name, 'Speaker');
      expect(route.kind, AudioRouteKind.unknown);
      expect(route.isDefault, isFalse);
      expect(route.isAvailable, isTrue);
    });

    test('of carries every row it is given', () {
      final route = AudioRoute.of(
        id: 'bt1',
        name: 'Car',
        kind: AudioRouteKind.bluetooth,
        isDefault: true,
        isAvailable: false,
      );

      expect(route.kind, AudioRouteKind.bluetooth);
      expect(route.isDefault, isTrue);
      expect(route.isAvailable, isFalse);
    });

    test('identity is the id, not the presentation name', () {
      expect(AudioRoute.of(id: 'r1', name: 'A'), isNot(AudioRoute.of(id: 'r2', name: 'A')));
      expect(AudioRoute.of(id: 'r1', name: 'A'), isNot(AudioRoute.of(id: 'r1', name: 'B')));
    });
  });

  group('AudioRouteKind', () {
    test('the enum covers the nine kinds', () {
      expect(AudioRouteKind.values, hasLength(9));
      expect(AudioRouteKind.values.first, AudioRouteKind.unknown);
      expect(AudioRouteKind.values.last, AudioRouteKind.external);
    });
  });

  group('AudioSessionStatus', () {
    test('the enum covers the seven statuses', () {
      expect(AudioSessionStatus.values, hasLength(7));
      expect(AudioSessionStatus.values.first, AudioSessionStatus.inactive);
      expect(AudioSessionStatus.values.last, AudioSessionStatus.disposed);
    });
  });

  group('AudioFocusStatus', () {
    test('the enum covers the nine statuses', () {
      expect(AudioFocusStatus.values, hasLength(9));
      expect(AudioFocusStatus.values.first, AudioFocusStatus.idle);
      expect(AudioFocusStatus.values.last, AudioFocusStatus.disposed);
    });
  });

  group('AudioSessionState', () {
    test('the factories name their own status', () {
      expect(AudioSessionState.inactive().status, AudioSessionStatus.inactive);
      expect(AudioSessionState.activating().status, AudioSessionStatus.activating);
      expect(AudioSessionState.active().status, AudioSessionStatus.active);
      expect(AudioSessionState.deactivating().status, AudioSessionStatus.deactivating);
      expect(AudioSessionState.interrupted().status, AudioSessionStatus.interrupted);
      expect(AudioSessionState.error().status, AudioSessionStatus.error);
      expect(AudioSessionState.disposed().status, AudioSessionStatus.disposed);
    });

    test('a fresh state is inactive at generation zero', () {
      final state = AudioSessionState();

      expect(state.isInactive, isTrue);
      expect(state.generation, 0);
    });

    test('the derived rows read their status', () {
      expect(AudioSessionState.active().isActive, isTrue);
      expect(AudioSessionState.activating().isActivating, isTrue);
      expect(AudioSessionState.activating().isTransitioning, isTrue);
      expect(AudioSessionState.deactivating().isDeactivating, isTrue);
      expect(AudioSessionState.deactivating().isTransitioning, isTrue);
      expect(AudioSessionState.interrupted().isInterrupted, isTrue);
      expect(AudioSessionState.error().hasError, isTrue);
      expect(AudioSessionState.disposed().isDisposed, isTrue);
      expect(AudioSessionState.active().isTransitioning, isFalse);
    });

    test('the generation rides in equality', () {
      expect(AudioSessionState.active(generation: 2), AudioSessionState.active(generation: 2));
      expect(AudioSessionState.active(generation: 2), isNot(AudioSessionState.active(generation: 3)));
      expect(AudioSessionState.active(generation: 2), isNot(AudioSessionState.inactive(generation: 2)));
    });
  });

  group('AudioFocusState', () {
    test('the factories name their own status', () {
      expect(AudioFocusState.idle().status, AudioFocusStatus.idle);
      expect(AudioFocusState.requesting().status, AudioFocusStatus.requesting);
      expect(AudioFocusState.focused().status, AudioFocusStatus.focused);
      expect(AudioFocusState.lost().status, AudioFocusStatus.lost);
      expect(AudioFocusState.transientLoss().status, AudioFocusStatus.transientLoss);
      expect(AudioFocusState.permanentLoss().status, AudioFocusStatus.permanentLoss);
      expect(AudioFocusState.abandoned().status, AudioFocusStatus.abandoned);
      expect(AudioFocusState.error().status, AudioFocusStatus.error);
      expect(AudioFocusState.disposed().status, AudioFocusStatus.disposed);
    });

    test('a fresh state is idle at generation zero', () {
      final state = AudioFocusState();

      expect(state.isInactive, isTrue);
      expect(state.generation, 0);
    });

    test('only focused counts as holding focus', () {
      expect(AudioFocusState.focused().hasFocus, isTrue);
      expect(AudioFocusState.requesting().hasFocus, isFalse);
      expect(AudioFocusState.transientLoss().hasFocus, isFalse);
    });

    test('the loss rows read their statuses', () {
      expect(AudioFocusState.lost().isLost, isTrue);
      expect(AudioFocusState.transientLoss().isLost, isTrue);
      expect(AudioFocusState.permanentLoss().isLost, isTrue);
      expect(AudioFocusState.abandoned().isLost, isFalse);

      // Declaration shape: a plain lost is counted as temporary — the
      // vocabulary has no other home for "lost, reason unknown".
      expect(AudioFocusState.lost().isTemporarilyLost, isTrue);
      expect(AudioFocusState.transientLoss().isTemporarilyLost, isTrue);
      expect(AudioFocusState.permanentLoss().isTemporarilyLost, isFalse);

      expect(AudioFocusState.permanentLoss().requiresRequest, isTrue);
      expect(AudioFocusState.abandoned().requiresRequest, isTrue);
      expect(AudioFocusState.transientLoss().requiresRequest, isFalse);
    });

    test('idle and abandoned both read inactive', () {
      expect(AudioFocusState.idle().isInactive, isTrue);
      expect(AudioFocusState.abandoned().isInactive, isTrue);
      expect(AudioFocusState.disposed().isInactive, isFalse);
      expect(AudioFocusState.requesting().isTransitioning, isTrue);
      expect(AudioFocusState.focused().isTransitioning, isFalse);
      expect(AudioFocusState.error().hasError, isTrue);
      expect(AudioFocusState.disposed().isDisposed, isTrue);
    });

    test('the generation rides in equality', () {
      expect(AudioFocusState.focused(generation: 4), AudioFocusState.focused(generation: 4));
      expect(AudioFocusState.focused(generation: 4), isNot(AudioFocusState.focused(generation: 5)));
    });
  });
}
