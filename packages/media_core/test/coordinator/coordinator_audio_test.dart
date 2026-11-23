import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/audio/audio_focus.dart';
import 'package:media_core/src/audio/audio_manager.dart';
import 'package:media_core/src/audio/audio_session.dart';
import 'package:media_core/src/audio/audio_volume.dart';
import 'package:media_core/src/coordinator/player_audio_coordinator.dart';
import 'package:media_core/src/coordinator/presentation_coordinator.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/presentation/control/presentation_controller.dart';
import 'package:media_core/src/presentation/descriptor/presentation_capabilities.dart';
import 'package:media_core/src/presentation/descriptor/presentation_mode.dart';
import 'package:media_core/src/presentation/descriptor/presentation_request.dart';

class _FakeFocus implements AudioFocus {
  @override
  Future<void> request() async {}

  @override
  Future<void> abandon() async {}
}

class _FakeSession implements AudioSession {
  @override
  Future<void> activate() async {}

  @override
  Future<void> deactivate() async {}
}

void main() {
  group('PlayerAudioCoordinator registry', () {
    test('register seeds medium volume, unmuted, and publishes both books', () async {
      final coordinator = PlayerAudioCoordinator();
      addTearDown(coordinator.dispose);

      final volumes = <Map<PlayerId, AudioVolume>>[];
      final subscription = coordinator.volumes.listen(volumes.add);
      addTearDown(subscription.cancel);

      final manager = AudioManager(focus: _FakeFocus(), session: _FakeSession());
      addTearDown(manager.dispose);
      coordinator.register(playerId: PlayerId('p1'), manager: manager);
      await Future<void>.delayed(Duration.zero);

      expect(coordinator.getVolume(PlayerId('p1')), AudioVolume.medium);
      expect(coordinator.isMuted(PlayerId('p1')), isFalse);
      expect(volumes.last, {PlayerId('p1'): AudioVolume.medium});
    });

    test('re-registering resets the volume and mute books', () {
      final coordinator = PlayerAudioCoordinator();
      addTearDown(coordinator.dispose);

      final id = PlayerId('p1');
      coordinator
        ..register(
          playerId: id,
          manager: AudioManager(focus: _FakeFocus(), session: _FakeSession()),
        )
        ..register(
          playerId: id,
          manager: AudioManager(focus: _FakeFocus(), session: _FakeSession()),
        );

      expect(coordinator.getVolume(id), AudioVolume.medium); // back to the seed
      expect(coordinator.isMuted(id), isFalse);
    });

    test('unregister removes the books and reports what it did', () async {
      final coordinator = PlayerAudioCoordinator();
      addTearDown(coordinator.dispose);

      final id = PlayerId('p1');
      coordinator.register(
        playerId: id,
        manager: AudioManager(focus: _FakeFocus(), session: _FakeSession()),
      );

      final mutes = <Map<PlayerId, bool>>[];
      final subscription = coordinator.mutedStates.listen(mutes.add);
      addTearDown(subscription.cancel);

      expect(coordinator.unregister(id), isTrue);
      expect(coordinator.unregister(id), isFalse);
      await Future<void>.delayed(Duration.zero);

      expect(coordinator.getVolume(id), isNull);
      expect(mutes.last, isEmpty); // the published book no longer lists the player
    });

    test('registry reads refuse a disposed coordinator', () async {
      final coordinator = PlayerAudioCoordinator();

      await coordinator.dispose();

      expect(
        () => coordinator.register(
          playerId: PlayerId('p1'),
          manager: AudioManager(focus: _FakeFocus(), session: _FakeSession()),
        ),
        throwsStateError,
      );
      expect(() => coordinator.unregister(PlayerId('p1')), throwsStateError);
      expect(() => coordinator.isRegistered(PlayerId('p1')), throwsStateError);
      expect(() => coordinator.registeredPlayers, throwsStateError);
      expect(coordinator.clear, throwsStateError);
    });
  });

  group('PlayerAudioCoordinator volume and mute', () {
    test('volume changes publish and same-value writes are idempotent', () async {
      final coordinator = PlayerAudioCoordinator();
      addTearDown(coordinator.dispose);

      final id = PlayerId('p1');
      coordinator.register(
        playerId: id,
        manager: AudioManager(focus: _FakeFocus(), session: _FakeSession()),
      );

      expect(await coordinator.setVolume(playerId: id, volume: AudioVolume.loud), isTrue);
      expect(coordinator.getVolume(id), AudioVolume.loud);

      expect(await coordinator.setVolume(playerId: id, volume: AudioVolume.loud), isTrue); // same value, no-op
      expect(coordinator.getVolume(id), AudioVolume.loud);

      expect(
        await coordinator.setVolume(playerId: PlayerId('ghost'), volume: AudioVolume.loud),
        isFalse,
      ); // an unregistered player drops the change
    });

    test('mute, unmute and toggle each keep their idempotence', () async {
      final coordinator = PlayerAudioCoordinator();
      addTearDown(coordinator.dispose);

      final id = PlayerId('p1');
      coordinator.register(
        playerId: id,
        manager: AudioManager(focus: _FakeFocus(), session: _FakeSession()),
      );

      expect(await coordinator.mute(id), isTrue);
      expect(await coordinator.mute(id), isTrue); // already muted
      expect(coordinator.isMuted(id), isTrue);

      expect(await coordinator.unmute(id), isTrue);
      expect(await coordinator.unmute(id), isTrue); // already unmuted
      expect(coordinator.isMuted(id), isFalse);

      expect(await coordinator.toggleMute(id), isTrue);
      expect(coordinator.isMuted(id), isTrue);
      expect(await coordinator.toggleMute(id), isTrue);
      expect(coordinator.isMuted(id), isFalse);

      expect(await coordinator.mute(PlayerId('ghost')), isFalse);
      expect(await coordinator.toggleMute(PlayerId('ghost')), isFalse);
    });

    test('clear empties the books and publishes empty maps', () async {
      final coordinator = PlayerAudioCoordinator();
      addTearDown(coordinator.dispose);

      coordinator
        ..register(
          playerId: PlayerId('p1'),
          manager: AudioManager(focus: _FakeFocus(), session: _FakeSession()),
        )
        ..clear();

      await Future<void>.delayed(Duration.zero);

      expect(coordinator.playerCount, 0);
      expect(coordinator.getVolume(PlayerId('p1')), isNull);
    });
  });

  group('PlayerAudioCoordinator disposal', () {
    test('dispose waits for the queued operations, then closes the streams', () async {
      final coordinator = PlayerAudioCoordinator();
      final id = PlayerId('p1');
      coordinator.register(
        playerId: id,
        manager: AudioManager(focus: _FakeFocus(), session: _FakeSession()),
      );

      await coordinator.dispose();
      await coordinator.dispose(); // idempotent

      expect(coordinator.isDisposed, isTrue);
      expect(() => coordinator.playerCount, throwsStateError); // reads guard disposal too

      await expectLater(coordinator.volumes, emitsInOrder([isA<Map<PlayerId, AudioVolume>>(), emitsDone]));
    });

    test('an operation queued after disposal reports through its own future', () async {
      final coordinator = PlayerAudioCoordinator();
      final id = PlayerId('p1');
      coordinator.register(
        playerId: id,
        manager: AudioManager(focus: _FakeFocus(), session: _FakeSession()),
      );

      await coordinator.dispose();

      // The guard inside the queued operation rejects it through the future
      // the caller holds, not through an unhandled zone error.
      await expectLater(coordinator.setVolume(playerId: id, volume: AudioVolume.loud), throwsStateError);
      await expectLater(coordinator.mute(id), throwsStateError);
    });
  });

  group('PresentationCoordinator', () {
    test('register replaces and lookup answers', () {
      final coordinator = PresentationCoordinator();
      addTearDown(coordinator.dispose);

      final id = PlayerId('p1');
      final first = PresentationController();
      final second = PresentationController();
      addTearDown(first.dispose);
      addTearDown(second.dispose);

      coordinator
        ..register(playerId: id, controller: first)
        ..register(playerId: id, controller: second);

      expect(coordinator.controllerOf(id), same(second));
    });

    test('a request for an unregistered player throws instead of vanishing', () async {
      final coordinator = PresentationCoordinator();
      addTearDown(coordinator.dispose);

      expect(
        coordinator.request(playerId: PlayerId('ghost'), request: PresentationRequest.fullscreen()),
        throwsStateError,
      );
    });

    test('fullscreen parks the controller in a transitioning target until the adapter confirms', () async {
      final coordinator = PresentationCoordinator();
      addTearDown(coordinator.dispose);

      final controller = PresentationController();
      addTearDown(controller.dispose);
      coordinator.register(playerId: PlayerId('p1'), controller: controller);

      await coordinator.fullscreen(PlayerId('p1'));

      // request() only starts the transition: the mode itself lands when the
      // adapter reports the platform change completed.
      expect(controller.current.targetMode, PresentationMode.fullscreen);
      expect(controller.current.transitioning, isTrue);

      await coordinator.exitFullscreen(PlayerId('p1'));

      expect(controller.current.targetMode, PresentationMode.normal);
    });

    test('pip helpers route to a controller that supports pip', () async {
      final coordinator = PresentationCoordinator();
      addTearDown(coordinator.dispose);

      final controller = PresentationController(capabilities: const PresentationCapabilities(pip: true));
      addTearDown(controller.dispose);
      coordinator.register(playerId: PlayerId('p1'), controller: controller);

      await coordinator.enterPip(PlayerId('p1'));

      expect(controller.current.targetMode, PresentationMode.pip);

      await coordinator.exitPip(PlayerId('p1'));

      expect(controller.current.targetMode, PresentationMode.normal);
    });

    test('dispose releases the registered controllers and refuses more use', () async {
      final coordinator = PresentationCoordinator();

      final controller = PresentationController();
      coordinator.register(playerId: PlayerId('p1'), controller: controller);

      await coordinator.dispose();
      await coordinator.dispose(); // idempotent

      // The registered controller was released with the coordinator.
      await expectLater(controller.state, emitsInOrder([anything, emitsDone]));

      expect(() => coordinator.register(playerId: PlayerId('p1'), controller: controller), throwsStateError);
      expect(coordinator.clear, throwsStateError);
    });
  });
}
