import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/geometry/control/geometry_controller.dart';
import 'package:media_core/src/geometry/value/video_size.dart';
import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/session/session_context.dart';
import 'package:media_core/src/models/source/player_source.dart';
import 'package:media_core/src/playback/transport/playback_controller.dart';
import 'package:media_core/src/runtime/player_geometry_binding.dart';
import 'package:media_core/src/runtime/player_playback_binding.dart';
import 'package:media_core/src/runtime/player_runtime.dart';
import 'package:media_core/src/session/control/player_session.dart';
import 'package:media_core/src/testing/factory/test_player_factory.dart';
import 'package:media_core/src/testing/fake/fake_player_adapter.dart';

/// Adapter event deliveries ride microtasks; give them a turn.
Future<void> _tick() => Future<void>.delayed(Duration.zero);

PlayerSource get _source => PlayerSource.of(id: SourceId('src1'), uri: Uri.parse('https://example.com/a.flv'));

({PlayerRuntime runtime, FakePlayerAdapter a, FakePlayerAdapter b}) _rig() {
  final a = FakePlayerAdapter(id: 'a', behavior: const FakePlayerAdapterBehavior(openWidth: 1920, openHeight: 1080));
  final b = FakePlayerAdapter(id: 'b', behavior: const FakePlayerAdapterBehavior(openWidth: 640, openHeight: 360));
  final session = PlayerSession(
    context: SessionContext.of(
      playerId: PlayerId('p1'),
      sessionId: SessionId('s1'),
      generationId: GenerationId('g1'),
      sourceId: SourceId('src1'),
      source: _source,
    ),
  );
  final runtime = PlayerRuntime(adapter: a, session: session);
  addTearDown(runtime.dispose);

  return (runtime: runtime, a: a, b: b);
}

void main() {
  group('PlayerPlaybackBinding', () {
    test('adapter transport events drive the playback mirror', () async {
      final fake = FakePlayerAdapter();
      final playback = PlaybackController();
      final binding = PlayerPlaybackBinding(adapter: fake, playback: playback);
      addTearDown(binding.dispose);
      addTearDown(playback.dispose);
      addTearDown(fake.dispose);

      await fake.initialize(TestPlayerFactory.context());
      await fake.open(_source);
      await _tick();

      await fake.play();
      await _tick();
      expect(playback.current.isPlaying, isTrue);

      fake
        ..updatePosition(const Duration(seconds: 12))
        ..updateDuration(const Duration(minutes: 9));
      await _tick();
      expect(playback.current.position, const Duration(seconds: 12));
      expect(playback.current.duration, const Duration(minutes: 9));

      fake.emitBuffering(buffering: true);
      await _tick();
      expect(playback.current.buffering, isTrue);

      await fake.pause();
      await _tick();
      expect(playback.current.isPaused, isTrue);

      await fake.setVolume(0.5);
      await fake.setRate(1.25);
      await _tick();
      expect(playback.current.volume, 0.5);
      expect(playback.current.rate, 1.25);

      await fake.stop();
      await _tick();
      expect(playback.current.isStopped, isTrue);
    });

    test('completed and error leave the transport where it was', () async {
      final fake = FakePlayerAdapter();
      final playback = PlaybackController();
      final binding = PlayerPlaybackBinding(adapter: fake, playback: playback);
      addTearDown(binding.dispose);
      addTearDown(playback.dispose);
      addTearDown(fake.dispose);

      await fake.initialize(TestPlayerFactory.context());
      await fake.open(_source);
      await fake.play();
      fake.updatePosition(const Duration(seconds: 42));
      await _tick();

      // Completion must not fold into stop(): a source that played to the
      // end keeps its playhead, and the session layer owns the completion.
      fake.emitCompleted();
      await _tick();
      expect(playback.current.isPlaying, isTrue);
      expect(playback.current.position, const Duration(seconds: 42));

      // An engine error is the kernel's concern, not the mirror's.
      fake.emitError('engine exploded');
      await _tick();
      expect(playback.current.isPlaying, isTrue);
    });

    test('a disposed binding stops forwarding', () async {
      final fake = FakePlayerAdapter();
      final playback = PlaybackController();
      final binding = PlayerPlaybackBinding(adapter: fake, playback: playback);
      addTearDown(playback.dispose);
      addTearDown(fake.dispose);

      await fake.initialize(TestPlayerFactory.context());
      await fake.open(_source);
      await _tick();

      await binding.dispose();
      await fake.play();
      await _tick();

      expect(playback.current.isPlaying, isFalse); // nothing forwarded past the dispose
    });
  });

  group('PlayerGeometryBinding', () {
    test('a video size event reaches the geometry controller', () async {
      final fake = FakePlayerAdapter(behavior: const FakePlayerAdapterBehavior(openWidth: 1920, openHeight: 1080));
      final geometry = GeometryController();
      final binding = PlayerGeometryBinding(adapter: fake, geometry: geometry);
      addTearDown(binding.dispose);
      addTearDown(geometry.dispose);
      addTearDown(fake.dispose);

      await fake.initialize(TestPlayerFactory.context());
      await fake.open(_source);
      await _tick();

      expect(geometry.geometry.videoSize, const VideoSize(width: 1920, height: 1080));

      await binding.dispose();
    });
  });

  group('PlayerRuntime adapter swap', () {
    test('a swap clears the old geometry, stops the transport and keeps the old engine alive', () async {
      final rig = _rig();

      await rig.a.initialize(TestPlayerFactory.context());
      await rig.a.open(_source);
      await rig.a.play();
      await _tick();
      expect(rig.runtime.playback.current.isPlaying, isTrue);
      expect(rig.runtime.geometry.geometry.videoSize, const VideoSize(width: 1920, height: 1080));

      await rig.b.initialize(TestPlayerFactory.context());
      await rig.runtime.replaceAdapter(rig.b);
      await _tick();

      expect(rig.runtime.adapter, same(rig.b));
      // A video-size event arrives once per open, so the old engine's size
      // would letterbox the new picture until its own open reported.
      expect(rig.runtime.geometry.geometry.videoSize, const VideoSize.zero());
      expect(rig.runtime.playback.current.isPlaying, isFalse);
      expect(rig.a.calls.contains('dispose'), isFalse); // the caller disposes the old engine

      await rig.b.open(_source);
      await rig.b.play();
      await _tick();
      expect(rig.runtime.playback.current.isPlaying, isTrue); // the rebuilt binding follows the new engine
      expect(rig.runtime.geometry.geometry.videoSize, const VideoSize(width: 640, height: 360));
    });

    test('swapping in the same adapter changes nothing', () async {
      final rig = _rig();

      await rig.a.initialize(TestPlayerFactory.context());
      await rig.a.open(_source);
      await rig.a.play();
      await _tick();

      await rig.runtime.replaceAdapter(rig.runtime.adapter);

      // The identical-engine short circuit keeps the mirror intact.
      expect(rig.runtime.geometry.geometry.videoSize, const VideoSize(width: 1920, height: 1080));
      expect(rig.runtime.playback.current.isPlaying, isTrue);
    });

    test('a disposed runtime refuses swaps, and dispose is idempotent', () async {
      final rig = _rig();

      await rig.runtime.dispose();
      await rig.runtime.dispose();

      expect(rig.runtime.disposed, isTrue);
      expect(() => rig.runtime.replaceAdapter(rig.b), throwsStateError);
    });
  });
}
