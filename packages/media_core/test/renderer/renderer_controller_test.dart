import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/renderer/model/renderer_capabilities.dart';
import 'package:media_core/src/renderer/model/renderer_config.dart';
import 'package:media_core/src/renderer/model/renderer_state.dart';
import 'package:media_core/src/renderer/view/renderer_controller.dart';

void main() {
  const full = RendererCapabilities();

  RendererController readyController() {
    final controller = RendererController();
    addTearDown(controller.dispose);

    controller
      ..initialize(capabilities: full)
      ..setSurfaceReady(value: true);

    return controller;
  }

  group('RendererController lifecycle', () {
    test('a fresh controller starts unable to render', () {
      final controller = RendererController();
      addTearDown(controller.dispose);

      expect(controller.generation, 0);
      expect(controller.initialized, isFalse);
      expect(controller.canRender, isFalse);
      expect(controller.rendering, isFalse);
    });

    test('a controller restored from a state keeps its generation', () {
      // The counter follows the restored state: starting from zero would let
      // reports from the renderer instance that was replaced look current.
      final controller = RendererController(initialState: const RendererState.initial().copyWith(generation: 6));
      addTearDown(controller.dispose);

      expect(controller.generation, 6);

      controller.initialize(capabilities: full);

      expect(controller.generation, 6); // initialize without a new generation keeps it
    });

    test('initialize publishes capabilities and an initialized state', () {
      final controller = RendererController();
      addTearDown(controller.dispose);

      controller.initialize(capabilities: full, config: const RendererConfig(mirror: true));

      expect(controller.initialized, isTrue);
      expect(controller.capabilities, full);
      expect(controller.config.mirror, isTrue);
      expect(controller.current.updatedAt, isNotNull);
    });

    test('initialize accepts an externally supplied generation', () {
      final controller = RendererController();
      addTearDown(controller.dispose);

      controller.initialize(capabilities: full, generation: 9);

      expect(controller.generation, 9); // the platform renderer was recreated elsewhere
    });

    test('the state stream replays the latest state to a late subscriber', () async {
      final controller = readyController()..startRendering();

      await Future<void>.delayed(Duration.zero);

      final states = <RendererState>[];
      final subscription = controller.state.listen(states.add);
      addTearDown(subscription.cancel);
      await Future<void>.delayed(Duration.zero);

      expect(states.single.rendering, isTrue); // BehaviorSubject seed, not a blank slate
    });
  });

  group('RendererController rendering', () {
    test('rendering starts only on a ready renderer', () {
      final controller = RendererController()..startRendering();
      addTearDown(controller.dispose);

      expect(controller.rendering, isFalse); // not initialized

      controller
        ..initialize(capabilities: full)
        ..startRendering();
      expect(controller.rendering, isFalse); // no surface yet

      controller
        ..setSurfaceReady(value: true)
        ..startRendering();
      expect(controller.rendering, isTrue);
    });

    test('losing the surface stops a running render', () {
      final controller = readyController()
        ..startRendering()
        ..setSurfaceReady(value: false);

      expect(controller.rendering, isFalse);
      expect(controller.initialized, isTrue);
    });

    test('stopping keeps the renderer ready for another start', () {
      final controller = readyController()
        ..startRendering()
        ..stopRendering();

      expect(controller.rendering, isFalse);
      expect(controller.canRender, isTrue); // everything needed is still in place

      controller.startRendering();
      expect(controller.rendering, isTrue);
    });

    test('losing the video capability stops a running render', () {
      final controller = readyController()
        ..startRendering()
        ..updateCapabilities(const RendererCapabilities.none());

      expect(controller.capabilities, const RendererCapabilities.none());
      expect(controller.rendering, isFalse); // nothing to draw with anymore
    });

    test('a disabled configuration stops a running render', () {
      final controller = readyController()
        ..startRendering()
        ..updateConfig(const RendererConfig(enabled: false));

      expect(controller.config.enabled, isFalse);
      expect(controller.rendering, isFalse); // switched off means not drawing
      expect(controller.canRender, isFalse);
    });

    test('a disabled renderer refuses to start rendering', () {
      final controller = readyController()
        ..updateConfig(const RendererConfig(enabled: false))
        ..startRendering();

      expect(controller.rendering, isFalse);
    });
  });

  group('RendererController generations', () {
    test('nextGeneration invalidates the lifecycle and answers the new number', () {
      final controller = readyController()..startRendering();

      final generation = controller.nextGeneration();

      expect(controller.generation, generation);
      expect(controller.current.generation, generation);
      expect(controller.initialized, isFalse); // the new instance starts uninitialized
      expect(controller.rendering, isFalse);
    });

    test('reset wipes the facts and keeps the generation', () {
      final controller = readyController()..startRendering();
      final generation = controller.generation;

      controller.reset();

      expect(controller.generation, generation);
      expect(controller.initialized, isFalse);
      expect(controller.capabilities, const RendererCapabilities.none());
    });

    test('restore adopts a same-or-newer state, generation included', () {
      final controller = RendererController();
      addTearDown(controller.dispose);

      final state = const RendererState.initial().copyWith(generation: 12).initialize(capabilities: full);

      controller.restore(state);

      expect(controller.current, state);
      expect(controller.generation, 12);

      final sameAge = const RendererState.initial().copyWith(generation: 12).reset();

      controller.restore(sameAge);
      expect(controller.current, sameAge); // the same age is still adopted
      expect(controller.generation, 12);
    });

    test('restore refuses an older state instead of dialling the counter back', () {
      final controller = RendererController();
      addTearDown(controller.dispose);

      final newer = const RendererState.initial().copyWith(generation: 12).initialize(capabilities: full);
      controller
        ..restore(newer)
        ..restore(const RendererState.initial()); // a stale snapshot arrives

      expect(controller.current, newer); // unchanged
      expect(controller.generation, 12); // and the counter did not go backwards
    });
  });

  group('RendererController disposal', () {
    test('dispose is idempotent and refuses further use', () async {
      final controller = RendererController();

      await controller.dispose();
      await controller.dispose();

      expect(() => controller.initialize(capabilities: full), throwsStateError);
      expect(() => controller.updateConfig(const RendererConfig.defaults()), throwsStateError);
      expect(controller.startRendering, throwsStateError);
      expect(() => controller.restore(const RendererState.initial()), throwsStateError);
      expect(controller.nextGeneration, throwsStateError);
    });
  });
}
