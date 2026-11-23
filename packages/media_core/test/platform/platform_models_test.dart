import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/models/platform/library.dart';

void main() {
  group('PlatformAudio', () {
    test('the default answers a full-featured stereo output', () {
      final audio = PlatformAudio.of();

      expect(audio.enabled, isTrue);
      expect(audio.output, isTrue);
      expect(audio.volumeControl, isTrue);
      expect(audio.muteControl, isTrue);
      expect(audio.audioFocus, isFalse);
      expect(audio.bluetooth, isFalse);
      expect(audio.speaker, isTrue);
      expect(audio.headphones, isTrue);
      expect(audio.maxChannels, 2);
      expect(audio.sampleRates, [44100, 48000]);
    });

    test('the bare constructor keeps the same documented defaults', () {
      expect(PlatformAudio(), PlatformAudio.of());
    });

    test('the derived rows read their flags', () {
      expect(PlatformAudio.of().canPlay, isTrue);
      expect(PlatformAudio.of(enabled: false).canPlay, isFalse);
      expect(PlatformAudio.of(output: false).canPlay, isFalse);

      expect(PlatformAudio.of(maxChannels: 6).supportsStereo, isTrue);
      expect(PlatformAudio.of(maxChannels: 1).supportsStereo, isFalse);

      expect(PlatformAudio.of().supportsHighQuality, isTrue);
      expect(PlatformAudio.of(sampleRates: [44100]).supportsHighQuality, isFalse);
    });

    test('two audios with the same rows are one value', () {
      expect(PlatformAudio.of(maxChannels: 6), PlatformAudio.of(maxChannels: 6));
      expect(PlatformAudio.of(maxChannels: 6), isNot(PlatformAudio.of()));
    });
  });

  group('PlatformLifecycle', () {
    test('the default answers a foreground-only player', () {
      final lifecycle = PlatformLifecycle.of();

      expect(lifecycle.backgroundPlayback, isFalse);
      expect(lifecycle.pauseOnInactive, isTrue);
      expect(lifecycle.pauseOnBackground, isTrue);
      expect(lifecycle.resumeOnForeground, isTrue);
      expect(lifecycle.keepAudioAlive, isFalse);
      expect(lifecycle.suspendAllowed, isTrue);
      expect(lifecycle.restoreAfterSuspend, isTrue);
    });

    test('the derived rows compose the flags', () {
      expect(PlatformLifecycle.of().canBackgroundPlay, isFalse);
      expect(PlatformLifecycle.of(backgroundPlayback: true).canBackgroundPlay, isTrue);

      expect(PlatformLifecycle.of().canAutoResume, isTrue);
      expect(PlatformLifecycle.of(resumeOnForeground: false).canAutoResume, isFalse);
      expect(PlatformLifecycle.of(restoreAfterSuspend: false).canAutoResume, isFalse);

      expect(PlatformLifecycle.of().canControlLifecycle, isTrue);
      expect(PlatformLifecycle.of(pauseOnInactive: false, pauseOnBackground: false).canControlLifecycle, isFalse);
    });

    test('two lifecycles with the same rows are one value', () {
      expect(PlatformLifecycle.of(keepAudioAlive: true), PlatformLifecycle.of(keepAudioAlive: true));
      expect(PlatformLifecycle.of(keepAudioAlive: true), isNot(PlatformLifecycle.of()));
    });
  });

  group('PlatformNetwork', () {
    test('the default answers the ordinary http(s)/hls/dash stack', () {
      final network = PlatformNetwork.of();

      expect(network.enabled, isTrue);
      expect(network.http, isTrue);
      expect(network.https, isTrue);
      expect(network.hls, isTrue);
      expect(network.dash, isTrue);
      expect(network.rtmp, isFalse);
      expect(network.websocket, isFalse);
      expect(network.proxy, isTrue);
      expect(network.tls, isTrue);
      expect(network.maxConnections, 6);
    });

    test('the derived rows compose the flags', () {
      expect(PlatformNetwork.of().supportsLiveStream, isTrue); // hls alone carries it
      expect(PlatformNetwork.of(hls: false).supportsLiveStream, isFalse);
      expect(PlatformNetwork.of(rtmp: true).supportsLiveStream, isTrue);
      expect(PlatformNetwork.of(websocket: true).supportsLiveStream, isTrue);

      expect(PlatformNetwork.of().supportsSecureConnection, isTrue);
      expect(PlatformNetwork.of(tls: false).supportsSecureConnection, isFalse);
      expect(PlatformNetwork.of(https: false).supportsSecureConnection, isFalse);

      expect(PlatformNetwork.of().canPlayback, isTrue);
      expect(PlatformNetwork.of(enabled: false).canPlayback, isFalse);
      expect(PlatformNetwork.of(http: false, https: false).canPlayback, isFalse);
    });

    test('two networks with the same rows are one value', () {
      expect(PlatformNetwork.of(rtmp: true), PlatformNetwork.of(rtmp: true));
      expect(PlatformNetwork.of(rtmp: true), isNot(PlatformNetwork.of()));
    });
  });

  group('PlatformPip', () {
    test('the default answers no pip anywhere', () {
      final pip = PlatformPip.of();

      expect(pip.enabled, isFalse);
      expect(pip.systemPip, isFalse);
      expect(pip.customFloatingWindow, isFalse);
      expect(pip.autoEnter, isFalse);
      expect(pip.backgroundAudio, isFalse);
      expect(pip.resizeable, isTrue);
      expect(pip.keepControls, isFalse);
    });

    test('available needs the switch and at least one mode', () {
      expect(PlatformPip.of().available, isFalse);
      expect(PlatformPip.of(enabled: true).available, isFalse); // no mode behind the switch
      expect(PlatformPip.of(systemPip: true).available, isFalse); // mode without the switch
      expect(PlatformPip.of(enabled: true, systemPip: true).available, isTrue);
      expect(PlatformPip.of(enabled: true, customFloatingWindow: true).available, isTrue);
    });

    test('the derived rows read their flags', () {
      expect(PlatformPip.of(systemPip: true).preferSystem, isTrue);
      expect(PlatformPip.of(customFloatingWindow: true).preferSystem, isFalse);
      expect(PlatformPip.of(customFloatingWindow: true).canFloat, isTrue);
      expect(PlatformPip.of(backgroundAudio: true).canContinuePlayback, isTrue);
    });

    test('two pips with the same rows are one value', () {
      expect(PlatformPip.of(autoEnter: true), PlatformPip.of(autoEnter: true));
      expect(PlatformPip.of(autoEnter: true), isNot(PlatformPip.of()));
    });
  });

  group('PlatformRenderer', () {
    test('the default answers a texture renderer', () {
      final renderer = PlatformRenderer.of();

      expect(renderer.type, PlatformRendererType.texture);
      expect(renderer.hardwareAcceleration, isTrue);
      expect(renderer.gpuRendering, isTrue);
      expect(renderer.supportsSurface, isFalse);
      expect(renderer.supportsTexture, isTrue);
      expect(renderer.supportsOverlay, isFalse);
    });

    test('canRender needs at least one output path', () {
      expect(PlatformRenderer.of().canRender, isTrue); // texture
      expect(PlatformRenderer.of(supportsTexture: false, type: PlatformRendererType.software).canRender, isFalse);
      expect(
        PlatformRenderer.of(
          supportsTexture: false,
          supportsSurface: true,
          type: PlatformRendererType.surface,
        ).canRender,
        isTrue,
      );
      expect(
        PlatformRenderer.of(
          supportsTexture: false,
          supportsOverlay: true,
          type: PlatformRendererType.overlay,
        ).canRender,
        isTrue,
      );
    });

    test('preferHardware needs acceleration and gpu together', () {
      expect(PlatformRenderer.of().preferHardware, isTrue);
      expect(PlatformRenderer.of(hardwareAcceleration: false).preferHardware, isFalse);
      expect(PlatformRenderer.of(gpuRendering: false).preferHardware, isFalse);
    });

    test('two renderers with the same rows are one value', () {
      expect(PlatformRenderer.of(supportsOverlay: true), PlatformRenderer.of(supportsOverlay: true));
      expect(PlatformRenderer.of(supportsOverlay: true), isNot(PlatformRenderer.of()));
    });
  });

  group('PlatformRendererType', () {
    test('the enum covers the five kinds', () {
      expect(PlatformRendererType.values, hasLength(5));
      expect(PlatformRendererType.values.first, PlatformRendererType.texture);
      expect(PlatformRendererType.values.last, PlatformRendererType.unknown);
    });
  });

  group('PlatformSurface', () {
    test('the default answers a persistent resizable texture with no id', () {
      final surface = PlatformSurface.of();

      expect(surface.type, PlatformSurfaceType.texture);
      expect(surface.id, isNull);
      expect(surface.supportsResize, isTrue);
      expect(surface.supportsRotation, isTrue);
      expect(surface.requiresRecreationOnSizeChange, isFalse);
      expect(surface.persistent, isTrue);
    });

    test('the kind rows read their type', () {
      expect(PlatformSurface.of().isTexture, isTrue);
      expect(PlatformSurface.of().isNative, isFalse);
      expect(PlatformSurface.of(type: PlatformSurfaceType.surface).isNative, isTrue);
      expect(PlatformSurface.of(type: PlatformSurfaceType.window).isTexture, isFalse);
    });

    test('canReuse needs persistence and no recreation rule', () {
      expect(PlatformSurface.of().canReuse, isTrue);
      expect(PlatformSurface.of(persistent: false).canReuse, isFalse);
      expect(PlatformSurface.of(requiresRecreationOnSizeChange: true).canReuse, isFalse);
    });

    test('two surfaces with the same rows are one value', () {
      expect(PlatformSurface.of(id: 7), PlatformSurface.of(id: 7));
      expect(PlatformSurface.of(id: 7), isNot(PlatformSurface.of(id: 8)));
      expect(PlatformSurface.of(id: 7), isNot(PlatformSurface.of())); // null id differs from a named id
    });
  });

  group('PlatformSurfaceType', () {
    test('the enum covers the five kinds', () {
      expect(PlatformSurfaceType.values, hasLength(5));
      expect(PlatformSurfaceType.values.first, PlatformSurfaceType.texture);
      expect(PlatformSurfaceType.values.last, PlatformSurfaceType.unknown);
    });
  });
}
