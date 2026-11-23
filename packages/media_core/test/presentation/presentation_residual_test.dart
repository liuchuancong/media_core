import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/geometry/value/video_orientation.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/models/presentation/library.dart';
import 'package:media_core/src/presentation/control/presentation_controller.dart';
import 'package:media_core/src/presentation/control/presentation_dispatcher.dart';
import 'package:media_core/src/presentation/control/presentation_manager.dart';
import 'package:media_core/src/presentation/control/presentation_service.dart';
import 'package:media_core/src/presentation/descriptor/device_profile.dart';
import 'package:media_core/src/presentation/descriptor/presentation_capabilities.dart';
import 'package:media_core/src/presentation/descriptor/presentation_mode.dart';
import 'package:media_core/src/presentation/descriptor/presentation_request.dart';
import 'package:media_core/src/presentation/driver/presentation_adapter_base.dart';
import 'package:media_core/src/presentation/floating/floating_controller.dart';
import 'package:media_core/src/presentation/fullscreen/fullscreen_controller.dart';
import 'package:media_core/src/presentation/fullscreen/fullscreen_fit_strategy.dart';
import 'package:media_core/src/presentation/pip/pip_controller.dart';
import 'package:media_core/src/presentation/state/presentation_event.dart';
import 'package:media_core/src/presentation/state/presentation_lifecycle.dart';

/// The presentation module's residual seams: the request dispatcher, the
/// controller's generation machinery, the service's adapter binding, the
/// manager facade, and the descriptor leftovers (lifecycle types, device
/// profile, fit strategy). The reducer's clearing semantics, the driver
/// chain and the mode controllers' error handling are covered by the two
/// existing suites and are not repeated here.
void main() {
  group('PresentationDispatcher', () {
    // The mode controllers are state machines: a dispatch opens the
    // transition, and the platform half lands via `update`. Both halves are
    // pinned so the dispatcher is seen driving the whole round trip.
    test('a fullscreen request opens the transition the platform then confirms', () async {
      final dispatcher = PresentationDispatcher(fullscreenController: FullscreenController());
      final fullscreen = dispatcher.fullscreenController!;
      addTearDown(fullscreen.dispose);

      await dispatcher.dispatch(PresentationRequest.fullscreen());
      expect(fullscreen.current.transitioning, isTrue);

      fullscreen.update(fullscreen.current.rebuild((builder) => builder..active = true));

      expect(fullscreen.isFullscreen, isTrue);
    });

    test('a pip request reaches the controller once the platform is available', () async {
      final dispatcher = PresentationDispatcher(pipController: PipController());
      final pip = dispatcher.pipController!;
      addTearDown(pip.dispose);

      // PiP starts unavailable — the platform probe turns it on.
      pip.updateAvailability(available: true);

      await dispatcher.dispatch(PresentationRequest.pip());
      expect(pip.current.transitioning, isTrue);

      pip.update(pip.current.rebuild((builder) => builder..active = true));

      expect(pip.current.active, isTrue);
    });

    test('a floating request drives the wired floating controller', () async {
      final dispatcher = PresentationDispatcher(floatingController: FloatingController());
      final floating = dispatcher.floatingController!;
      addTearDown(floating.dispose);

      floating.updateAvailability(available: true);

      await dispatcher.dispatch(PresentationRequest.floating());
      expect(floating.current.transitioning, isTrue);

      floating.update(floating.current.rebuild((builder) => builder..active = true));

      expect(floating.current.active, isTrue);
    });

    test('a normal request leaves the confirmed modes behind', () async {
      final fullscreen = FullscreenController();
      addTearDown(fullscreen.dispose);
      final dispatcher = PresentationDispatcher(fullscreenController: fullscreen);

      await dispatcher.dispatch(PresentationRequest.fullscreen());
      fullscreen.update(fullscreen.current.rebuild((builder) => builder..active = true));
      expect(fullscreen.isFullscreen, isTrue);

      await dispatcher.dispatch(PresentationRequest.normal());

      expect(fullscreen.current.transitioning, isTrue, reason: 'the exit is in flight');
      fullscreen.update(fullscreen.current.rebuild((builder) => builder..active = false));
      expect(fullscreen.isFullscreen, isFalse);
    });

    test('entering an unwired mode throws; leaving it is quietly done', () async {
      // The asymmetry is the contract: a host that never wired a controller
      // cannot be given the mode it asked for (loud), but has nothing to
      // leave either (silent).
      const dispatcher = PresentationDispatcher();

      await expectLater(dispatcher.dispatch(PresentationRequest.fullscreen()), throwsStateError);
      await expectLater(dispatcher.dispatch(PresentationRequest.pip()), throwsStateError);
      await expectLater(dispatcher.dispatch(PresentationRequest.floating()), throwsStateError);

      await dispatcher.exitFullscreen();
      await dispatcher.exitPip();
      await dispatcher.exitFloating();
      await dispatcher.exit();
    });
  });

  group('PresentationLifecycle', () {
    test('the four phases cover both directions of one transition', () {
      expect(PresentationLifecyclePhase.values, hasLength(4));
      expect(PresentationLifecyclePhase.beforeEnter.name, 'beforeEnter');
      expect(PresentationLifecyclePhase.afterExit.name, 'afterExit');
    });

    test('a lifecycle event names its phase, player and mode', () {
      final event = PresentationLifecycleEvent(
        phase: PresentationLifecyclePhase.afterEnter,
        playerId: PlayerId('p1'),
        mode: PresentationMode.pip,
      );

      expect(event.toString(), 'PresentationLifecycleEvent(afterEnter, p1, pip)');
    });

    test('the hook set answers whether anyone is listening', () {
      expect(const PresentationLifecycleHooks().isEmpty, isTrue);
      expect(PresentationLifecycleHooks(afterEnter: (_) async {}).isEmpty, isFalse);
      expect(PresentationLifecycleHooks(afterExit: (_) async {}).isEmpty, isFalse);
    });
  });

  group('DeviceProfile and FullscreenFitStrategy', () {
    test('the profile names the three device classes', () {
      expect(DeviceProfile.values, <DeviceProfile>[DeviceProfile.mobile, DeviceProfile.tablet, DeviceProfile.desktop]);
    });

    test('fill crops, rotate rotates, fit does neither', () {
      expect(FullscreenFitStrategy.fit.crops, isFalse);
      expect(FullscreenFitStrategy.fit.rotates, isFalse);
      expect(FullscreenFitStrategy.fill.crops, isTrue);
      expect(FullscreenFitStrategy.fill.rotates, isFalse);
      expect(FullscreenFitStrategy.rotate.crops, isFalse);
      expect(FullscreenFitStrategy.rotate.rotates, isTrue);
    });
  });

  group('PresentationController generation machinery', () {
    test('requests hand out ascending generations and open a transition', () async {
      final controller = PresentationController();
      addTearDown(controller.dispose);

      final first = await controller.request(PresentationRequest.fullscreen());
      final second = await controller.request(PresentationRequest.pip());

      expect(first, 1);
      expect(second, 2);
      expect(controller.current.targetMode, PresentationMode.pip);
      expect(controller.current.transitioning, isTrue);
      expect(controller.current.generation, 2);
    });

    test('a generation-zero event is always accepted; an older one is dropped', () async {
      final controller = PresentationController();
      addTearDown(controller.dispose);

      await controller.request(PresentationRequest.pip());

      // Generation 0 is the platform speaking for itself — never stale.
      controller.handleEvent(const PresentationEvent.changed(mode: PresentationMode.pip));
      expect(controller.mode, PresentationMode.pip);

      // A request-scoped event behind the state it would replace is stale.
      await controller.request(PresentationRequest.fullscreen());
      controller.handleEvent(const PresentationEvent.completed(mode: PresentationMode.pip, generation: 1));
      expect(
        controller.current.targetMode,
        PresentationMode.fullscreen,
        reason: 'the stale completion changed nothing',
      );
    });

    test('a restore update takes the newer state and refuses the older', () async {
      final controller = PresentationController();
      addTearDown(controller.dispose);

      final fresh = PresentationState.of(generation: 5, mode: PresentationMode.floating);
      controller.update(fresh);
      expect(controller.current.generation, 5);

      controller.update(PresentationState.of(generation: 3));
      expect(controller.current.generation, 5, reason: 'an older restore is not a rollback');
    });

    test('a repeated orientation is not republished', () async {
      final controller = PresentationController();
      addTearDown(controller.dispose);
      final states = <PresentationState>[];
      final subscription = controller.state.listen(states.add);
      addTearDown(subscription.cancel);

      controller
        ..updateOrientation(VideoOrientation.portrait)
        ..updateOrientation(VideoOrientation.portrait)
        ..updateOrientation(VideoOrientation.landscape);
      await Future<void>.delayed(const Duration(milliseconds: 1));

      final orientations = states
          .map((state) => state.orientation)
          .where((o) => o != VideoOrientation.unknown)
          .toList();
      expect(orientations, <VideoOrientation>[VideoOrientation.portrait, VideoOrientation.landscape]);
    });

    test('dispose seals the machine and double dispose is quiet', () async {
      final controller = PresentationController();

      await controller.dispose();
      await controller.dispose();

      expect(
        () => controller.handleEvent(const PresentationEvent.changed(mode: PresentationMode.pip)),
        throwsStateError,
      );
      expect(() => controller.update(PresentationState.of()), throwsStateError);
      await expectLater(controller.request(PresentationRequest.fullscreen()), throwsStateError);
    });
  });

  group('PresentationService binding', () {
    test('the service opens by syncing the adapter capabilities into the state', () {
      final controller = PresentationController();
      addTearDown(controller.dispose);
      final adapter = _ScriptedAdapter(initialCapabilities: const PresentationCapabilities(pip: true));
      addTearDown(adapter.dispose);

      final service = PresentationService(controller: controller, adapter: adapter);
      addTearDown(service.dispose);

      expect(service.capabilities.pip, isTrue);
      expect(controller.current.capabilities.pip, isTrue);
    });

    test('a silent apply still settles the transition it served', () async {
      final controller = PresentationController();
      addTearDown(controller.dispose);
      final adapter = _ScriptedAdapter();
      addTearDown(adapter.dispose);
      final service = PresentationService(controller: controller, adapter: adapter);
      addTearDown(service.dispose);

      await service.enterFullscreen();

      expect(adapter.applied.single.generation, greaterThan(0), reason: 'the request carries its generation');
      expect(service.current.mode, PresentationMode.fullscreen);
      expect(service.current.transitioning, isFalse);
      expect(service.current.error, isNull);
    });

    test('a self-reporting adapter settles the run; the service adds no second verdict', () async {
      final controller = PresentationController();
      addTearDown(controller.dispose);
      final adapter = _ScriptedAdapter()..reportOwnEvents = true;
      addTearDown(adapter.dispose);
      final service = PresentationService(controller: controller, adapter: adapter);
      addTearDown(service.dispose);
      final states = <PresentationState>[];
      final subscription = controller.state.listen(states.add);
      addTearDown(subscription.cancel);

      await service.enterPip();
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(service.current.mode, PresentationMode.pip);
      expect(service.current.transitioning, isFalse);
      expect(
        states.where((state) => state.mode == PresentationMode.pip && !state.transitioning),
        hasLength(1),
        reason: 'one completion, not two — the adapter already spoke',
      );
    });

    test('a platform failure lands in the state and never escapes the caller', () async {
      final controller = PresentationController();
      addTearDown(controller.dispose);
      final adapter = _ScriptedAdapter()..throwOnApply = StateError('the overlay was refused');
      addTearDown(adapter.dispose);
      final service = PresentationService(controller: controller, adapter: adapter);
      addTearDown(service.dispose);

      await service.enterFloating();

      expect(service.current.mode, PresentationMode.normal, reason: 'a failed attempt leaves the running mode alone');
      expect(service.current.transitioning, isFalse);
      expect(service.current.error, contains('refused'));
    });

    test('a generation-zero platform event is forwarded as an external change', () async {
      final controller = PresentationController();
      addTearDown(controller.dispose);
      final adapter = _ScriptedAdapter();
      addTearDown(adapter.dispose);
      final service = PresentationService(controller: controller, adapter: adapter);
      addTearDown(service.dispose);

      adapter.emit(const PresentationEvent.changed(mode: PresentationMode.pip));
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(service.current.mode, PresentationMode.pip, reason: 'the system entered pip on its own');
    });

    test('capability changes flow through, both pushed and refreshed', () async {
      final controller = PresentationController();
      addTearDown(controller.dispose);
      final adapter = _ScriptedAdapter();
      addTearDown(adapter.dispose);
      final service = PresentationService(controller: controller, adapter: adapter);
      addTearDown(service.dispose);

      adapter.updateCapabilities(const PresentationCapabilities(floating: true));
      await Future<void>.delayed(const Duration(milliseconds: 1));
      expect(service.current.capabilities.floating, isTrue, reason: 'pushed changes reach the state');

      adapter.refreshAnswer = const PresentationCapabilities(pip: true, floating: true);
      await service.refreshCapabilities();
      expect(service.current.capabilities.pip, isTrue, reason: 'a refreshed adapter is re-synced');
    });

    test('exit stamps its request with the service as the source', () async {
      final controller = PresentationController();
      addTearDown(controller.dispose);
      final adapter = _ScriptedAdapter();
      addTearDown(adapter.dispose);
      final service = PresentationService(controller: controller, adapter: adapter);
      addTearDown(service.dispose);

      await service.exit();

      expect(adapter.applied.single.source, 'service');
    });

    test('dispose seals the service, releases the adapter and stays quiet twice', () async {
      final controller = PresentationController();
      addTearDown(controller.dispose);
      final adapter = _ScriptedAdapter();
      final service = PresentationService(controller: controller, adapter: adapter);

      await service.dispose();
      await service.dispose();

      await expectLater(service.request(PresentationRequest.fullscreen()), throwsStateError);
      expect(adapter.isDisposedFlag, isTrue);
    });
  });

  group('PresentationManager facade', () {
    PresentationController freshController() {
      final controller = PresentationController();
      addTearDown(controller.dispose);
      return controller;
    }

    test('the facade starts normal and reads the profile it was given', () async {
      final manager = PresentationManager(controller: freshController());
      addTearDown(manager.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(manager.isNormal, isTrue);
      expect(manager.isAnyFullscreen, isFalse);
      expect(manager.isTransitioning, isFalse);
      expect(manager.shouldForceVertical, isTrue, reason: 'the default profile is mobile');
      expect(manager.shouldFillScreen, isFalse, reason: 'normal mode fills nothing');
    });

    test('a desktop profile forces neither vertical nor fill', () async {
      final manager = PresentationManager(controller: freshController(), deviceProfile: DeviceProfile.desktop);
      addTearDown(manager.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(manager.shouldForceVertical, isFalse);
      expect(manager.shouldFillScreen, isFalse);
    });

    test('a request opens the transition and a completion settles it', () async {
      final controller = freshController();
      final manager = PresentationManager(controller: controller);
      addTearDown(manager.dispose);

      await manager.enterFullscreen();
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(manager.isTransitioningToFullscreen, isTrue);
      expect(manager.targetMode, PresentationMode.fullscreen);
      expect(manager.isFullscreen, isFalse, reason: 'the mode lands only when the platform confirms');

      final generation = controller.current.generation;
      controller.handleEvent(PresentationEvent.completed(mode: PresentationMode.fullscreen, generation: generation));
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(manager.isFullscreen, isTrue);
      expect(manager.isAnyFullscreen, isTrue);
      expect(manager.isTransitioning, isFalse);
      expect(manager.shouldFillScreen, isTrue, reason: 'mobile fullscreen fills the screen');
    });

    test('exiting a mode that is not active is a completed no-op', () async {
      final controller = freshController();
      final manager = PresentationManager(controller: controller);
      addTearDown(manager.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final generation = manager.snapshot.generation;

      await manager.exitFullscreen();
      await manager.exitPip();
      await manager.exitWindowFullscreen();

      expect(controller.current.generation, generation, reason: 'no request was ever opened');
    });

    test('toggles read the mode they would leave', () async {
      final controller = freshController();
      final manager = PresentationManager(controller: controller);
      addTearDown(manager.dispose);

      await manager.enterPip();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      expect(manager.isPip, isFalse, reason: 'the facade has no adapter to confirm with');
      await settle(controller, PresentationMode.pip);

      // Now pip is the running mode: the toggle must ask to leave it.
      await manager.togglePip();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      expect(manager.targetMode, PresentationMode.normal);
      await settle(controller, PresentationMode.normal);

      expect(manager.isPip, isFalse);
      expect(manager.isNormal, isTrue);
    });

    test('the window variant is its own toggle', () async {
      final controller = freshController();
      final manager = PresentationManager(controller: controller);
      addTearDown(manager.dispose);

      await manager.enterWindowFullscreen();
      await settle(controller, PresentationMode.windowFullscreen);

      expect(manager.isWindowFullscreen, isTrue);
      expect(manager.isFullscreen, isFalse, reason: 'the system variant stays untouched by the window variant');

      await manager.toggleWindowFullscreen();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      expect(manager.targetMode, PresentationMode.normal);
    });

    test('orientation flows through to the state the facade reads', () async {
      final controller = freshController();
      final manager = PresentationManager(controller: controller);
      addTearDown(manager.dispose);

      manager.updateOrientation(VideoOrientation.portrait);
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(manager.orientation, VideoOrientation.portrait);
    });

    test('dispose seals the facade and takes its controller with it', () async {
      final controller = freshController();
      final manager = PresentationManager(controller: controller);

      await manager.dispose();

      expect(manager.isDisposed, isTrue);
      // `request` checks its guard before returning a future, so the throw
      // is a synchronous one.
      expect(() => manager.request(PresentationRequest.fullscreen()), throwsStateError);

      // A subject replays its cached value even after close, then ends.
      final afterClose = <Object?>[];
      final subscription = controller.state.listen(afterClose.add, onDone: () => afterClose.add(null));
      await Future<void>.delayed(const Duration(milliseconds: 1));
      await subscription.cancel();

      expect(afterClose.last, isNull, reason: 'the closed stream still terminates');
    });
  });
}

/// Settles the transition [controller] has open on [mode] with a completion
/// carrying the transition's own generation.
Future<void> settle(PresentationController controller, PresentationMode mode) async {
  final generation = controller.current.generation;
  controller.handleEvent(PresentationEvent.completed(mode: mode, generation: generation));
  await Future<void>.delayed(const Duration(milliseconds: 1));
}

/// An adapter whose apply answers on command and records every request.
final class _ScriptedAdapter extends PresentationAdapterBase {
  _ScriptedAdapter({super.initialCapabilities});

  final List<PresentationRequest> applied = <PresentationRequest>[];

  Error? throwOnApply;

  bool reportOwnEvents = false;

  PresentationCapabilities? refreshAnswer;

  bool _disposed = false;

  bool get isDisposedFlag => _disposed;

  @override
  Future<void> dispose() async {
    _disposed = true;
    await super.dispose();
  }

  @override
  Future<void> apply(PresentationRequest request) async {
    applied.add(request);

    final failure = throwOnApply;
    if (failure != null) {
      throw failure;
    }

    if (reportOwnEvents) {
      emit(PresentationEvent.completed(mode: request.mode, generation: request.generation, source: 'platform'));
    }
  }

  @override
  Future<void> refreshCapabilities() async {
    final answer = refreshAnswer;
    if (answer != null) {
      updateCapabilities(answer);
    }
  }
}
