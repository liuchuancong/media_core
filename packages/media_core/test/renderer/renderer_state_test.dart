import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/renderer/model/renderer_capabilities.dart';
import 'package:media_core/src/renderer/model/renderer_config.dart';
import 'package:media_core/src/renderer/model/renderer_state.dart';

void main() {
  const full = RendererCapabilities();
  final ready = const RendererState.initial().initialize(capabilities: full).markSurfaceReady();

  group('RendererState lifecycle', () {
    test('the initial state has never seen a frame', () {
      const state = RendererState.initial();

      expect(state.initialized, isFalse);
      expect(state.rendering, isFalse);
      expect(state.surfaceReady, isFalse);
      expect(state.generation, 0);
      expect(state.updatedAt, isNull);
      expect(state.canRender, isFalse);
      expect(state.isUnavailable, isTrue);
    });

    test('canRender asks for initialization, surface, capability and a enabled config at once', () {
      final missingSurface = const RendererState.initial().initialize(capabilities: full);
      expect(missingSurface.canRender, isFalse); // initialized but no surface yet

      expect(ready.canRender, isTrue);

      final disabled = ready.copyWith(config: const RendererConfig(enabled: false));
      expect(disabled.canRender, isFalse); // the configuration switched rendering off
      expect(disabled.rendering, isFalse);
    });

    test('markSurfaceReady stops a running render when the surface is lost', () {
      final rendering = ready.startRendering();
      expect(rendering.rendering, isTrue);

      final lost = rendering.markSurfaceReady(value: false);

      expect(lost.surfaceReady, isFalse);
      expect(lost.rendering, isFalse); // a frame into a taken-back surface helps nobody
      expect(lost.initialized, isTrue); // initialization survives the loss

      final returned = lost.markSurfaceReady();
      expect(returned.surfaceReady, isTrue);
    });

    test('startRendering refuses an unready renderer', () {
      const initial = RendererState.initial();

      expect(initial.startRendering(), same(initial)); // not initialized

      final noSurface = initial.initialize(capabilities: full);
      expect(noSurface.startRendering(), same(noSurface)); // no surface

      final incapable = const RendererState.initial()
          .initialize(capabilities: const RendererCapabilities.none())
          .markSurfaceReady();
      expect(incapable.startRendering(), same(incapable)); // nothing to draw with
    });

    test('a disabled configuration cannot start rendering', () {
      final disabled = ready.copyWith(config: const RendererConfig(enabled: false));

      expect(disabled.startRendering(), same(disabled)); // switched off means switched off
      expect(disabled.rendering, isFalse);
    });

    test('stopRendering keeps the renderer initialized and its surface', () {
      final rendering = ready.startRendering();

      final stopped = rendering.stopRendering();

      expect(stopped.rendering, isFalse);
      expect(stopped.initialized, isTrue);
      expect(stopped.surfaceReady, isTrue);
    });

    test('nextGeneration advances and invalidates the old lifecycle', () {
      final rendering = ready.copyWith(generation: 4).startRendering();

      final next = rendering.nextGeneration();

      expect(next.generation, 5);
      expect(next.initialized, isFalse); // a new renderer instance starts from scratch
      expect(next.rendering, isFalse);
      expect(next.surfaceReady, isFalse);
    });

    test('reset clears the facts but keeps the generation', () {
      final rendering = ready.copyWith(generation: 7).startRendering();

      final reset = rendering.reset();

      expect(reset.generation, 7); // same lifecycle, wiped state
      expect(reset.initialized, isFalse);
      expect(reset.capabilities, const RendererCapabilities.none());
    });
  });

  group('RendererState serialization', () {
    test('a state round-trips through its map, generation included', () {
      final state = ready.copyWith(generation: 3).startRendering();

      final restored = RendererState.fromMap(state.toMap());

      expect(restored, state);
      expect(restored.generation, 3); // the restored lifecycle carries on, not restarts
    });

    test('a bare map restores as a renderer that cannot render yet', () {
      final restored = RendererState.fromMap(const {});

      expect(restored.config, const RendererConfig.defaults());
      expect(restored.capabilities, const RendererCapabilities.none());
      expect(restored.initialized, isFalse);
      expect(restored.canRender, isFalse); // a half-restored renderer claims nothing
    });

    test('a malformed config section falls back to the defaults', () {
      final restored = RendererState.fromMap(const {'config': 'not a map', 'capabilities': 42});

      expect(restored.config, const RendererConfig.defaults());
      expect(restored.capabilities, const RendererCapabilities.none());
    });

    test('an unparsable timestamp reads as absent', () {
      expect(RendererState.fromMap(const {'updatedAt': 'yesterday'}).updatedAt, isNull);
      expect(RendererState.fromMap(const {'updatedAt': '2026-05-01T00:00:00'}).updatedAt, DateTime(2026, 5));
    });
  });

  group('RendererCapabilities', () {
    test('the full set assumes everything but low latency', () {
      const capabilities = RendererCapabilities();

      expect(capabilities.canRender, isTrue);
      expect(capabilities.isFullySupported, isTrue);
      expect(capabilities.lowLatency, isFalse); // less buffering is an opt-in trade
    });

    test('none supports nothing', () {
      const capabilities = RendererCapabilities.none();

      expect(capabilities.canRender, isFalse);
      expect(capabilities.isFullySupported, isFalse);
    });

    test('supports reads only the features that were asked for', () {
      const videoOnly = RendererCapabilities(overlay: false, mirror: false, rotation: false);
      const none = RendererCapabilities.none();

      expect(none.supports(), isTrue); // asking for nothing is always satisfiable
      expect(videoOnly.supports(), isTrue);
      expect(videoOnly.supports(overlay: true), isFalse);
      expect(const RendererCapabilities().supports(mirror: true, rotation: true, hardwareAcceleration: true), isTrue);
      expect(const RendererCapabilities().supports(lowLatency: true), isFalse); // the one off-by-default flag
    });

    test('capabilities round-trip through their map with the same defaults', () {
      const capabilities = RendererCapabilities(lowLatency: true);

      expect(RendererCapabilities.fromMap(capabilities.toMap()), capabilities);
      expect(RendererCapabilities.fromMap(const {}), const RendererCapabilities());
      expect(RendererCapabilities.fromMap(const {}) == const RendererCapabilities.none(), isFalse);
    });
  });

  group('RendererConfig', () {
    test('the defaults render on, keep the ratio and prefer acceleration', () {
      const config = RendererConfig.defaults();

      expect(config.enabled, isTrue);
      expect(config.keepAspectRatio, isTrue);
      expect(config.fill, isFalse);
      expect(config.mirror, isFalse);
      expect(config.hardwareAcceleration, isTrue);
      expect(config.lowLatency, isFalse);
    });

    test('a config round-trips through its map', () {
      const config = RendererConfig(enabled: false, mirror: true, lowLatency: true);

      expect(RendererConfig.fromMap(config.toMap()), config);
      expect(RendererConfig.fromMap(const {}), const RendererConfig.defaults());
    });

    test('copyWith replaces what it is given', () {
      const config = RendererConfig.defaults();

      final changed = config.copyWith(fill: true, enabled: false);

      expect(changed.fill, isTrue);
      expect(changed.enabled, isFalse);
      expect(changed.keepAspectRatio, config.keepAspectRatio);
      expect(changed, isNot(config));
    });
  });
}
