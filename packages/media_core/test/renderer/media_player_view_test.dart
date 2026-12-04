import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kDoubleTapMinTime;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/adapter/contract/player_adapter.dart';
import 'package:media_core/src/adapter/contract/player_adapter_capabilities.dart';
import 'package:media_core/src/adapter/contract/player_audio_device.dart';
import 'package:media_core/src/adapter/contract/player_video.dart';
import 'package:media_core/src/adapter/select/engine_option.dart';
import 'package:media_core/src/adapter/select/player_adapter_factory.dart';
import 'package:media_core/src/adapter/select/player_adapter_registry.dart';
import 'package:media_core/src/adapter/state/player_adapter_event.dart';
import 'package:media_core/src/adapter/state/player_adapter_metrics.dart';
import 'package:media_core/src/core/state/player_core_state.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/kernel/handle/player_handle.dart';
import 'package:media_core/src/kernel/kernel_options.dart';
import 'package:media_core/src/kernel/player_kernel.dart';
import 'package:media_core/src/models/adapter/library.dart';
import 'package:media_core/src/models/screenshot/library.dart';
import 'package:media_core/src/models/source/player_source.dart';
import 'package:media_core/src/renderer/view/media_player_view.dart';
import 'package:media_core/src/renderer/view/video_zoom_controller.dart';
import 'package:media_core/src/source/model/media_source.dart';
import 'package:media_core/src/testing/fake/fake_player_adapter.dart';

/// The application-facing video widget. The pins target the seams a host
/// actually depends on: what renders when there is nothing to render, the
/// surface cache that survives rebuilds, the fit handed to the adapter,
/// the capture boundary, and the zoom/gesture wrappers.
final class _VideoAdapter implements PlayerAdapter, PlayerVideo {
  _VideoAdapter()
    : _inner = FakePlayerAdapter(behavior: const FakePlayerAdapterBehavior(openWidth: 1920, openHeight: 1080));

  final FakePlayerAdapter _inner;

  /// Whether a video surface is on offer right now; mutable so a test can
  /// flip the view between "nothing to render" and "rendering".
  @override
  bool available = true;

  final List<BoxFit> fits = <BoxFit>[];
  int attachCount = 0;
  int detachCount = 0;

  /// The widget handed out through [build] — one stable instance, which is
  /// what lets Flutter skip the subtree on rebuilds.
  static const Widget _picture = ColoredBox(color: Color(0xFF00FF00), child: SizedBox.expand());

  @override
  Widget build() => _picture;

  @override
  void setVideoFit(BoxFit fit) => fits.add(fit);

  @override
  Future<void> attach() async {
    attachCount++;
  }

  @override
  Future<void> detach() async {
    detachCount++;
  }

  @override
  String get id => _inner.id;

  @override
  PlayerAdapterCapabilities get capabilities => _inner.capabilities;

  @override
  PlayerCoreState get state => _inner.state;

  @override
  Duration get position => _inner.position;

  @override
  Duration? get duration => _inner.duration;

  @override
  PlayerAdapterMetrics get metrics => _inner.metrics;

  @override
  Stream<PlayerAdapterEvent> get events => _inner.events;

  @override
  bool get initialized => _inner.initialized;

  @override
  Future<void> initialize(PlayerAdapterContext context) => _inner.initialize(context);

  @override
  Future<void> open(PlayerSource source) => _inner.open(source);

  @override
  Future<void> play() => _inner.play();

  @override
  Future<void> pause() => _inner.pause();

  @override
  Future<void> stop() => _inner.stop();

  @override
  Future<void> seek(Duration position) => _inner.seek(position);

  @override
  Future<void> setVolume(double volume) => _inner.setVolume(volume);

  @override
  Future<void> silenceNow() => _inner.silenceNow();

  @override
  Future<void> setRate(double rate) => _inner.setRate(rate);

  @override
  Future<void> setAudioOnly({required bool audioOnly}) => _inner.setAudioOnly(audioOnly: audioOnly);

  @override
  Future<List<EngineOptionOutcome>> applyEngineOptions(List<EngineOption> options) =>
      _inner.applyEngineOptions(options);

  @override
  Future<Uint8List?> captureFrame(ScreenshotRequest request) => _inner.captureFrame(request);

  @override
  Future<List<PlayerAudioDevice>> listAudioDevices() => _inner.listAudioDevices();

  @override
  Future<void> close() => _inner.close();

  @override
  Future<void> dispose() => _inner.dispose();
}

PlayerSource _source(String name) =>
    PlayerSource.of(id: SourceId(name), uri: Uri.parse('https://example.com/$name.flv'));

MediaSource _media(String name) => ProgressiveMediaSource.url(Uri.parse('https://example.com/$name.flv'));

Future<(PlayerKernel, PlayerHandle, A)> rig<A extends PlayerAdapter>(A Function() make) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final kernel = PlayerKernel(options: const KernelOptions(pauseWhenBackgrounded: false))
    ..registerBackend(
      PlayerAdapterRegistration(
        id: 'fake',
        factory: DefaultPlayerAdapterFactory()..register('fake', make),
        capabilities: make().capabilities,
      ),
    );

  final handle = await kernel.create(source: _source('seed'));
  await pumpEventQueue();

  return (kernel, handle, handle.adapter as A);
}

void main() {
  group('MediaPlayerView', () {
    testWidgets('without a video output the view paints its background', (tester) async {
      final (kernel, handle, _) = (await tester.runAsync(() => rig<FakePlayerAdapter>(FakePlayerAdapter.new)))!;
      addTearDown(kernel.dispose);

      await tester.pumpWidget(MediaPlayerView(handle: handle));

      final box = tester.widget<ColoredBox>(find.byType(ColoredBox));
      expect(box.color, const Color(0xFF000000));
    });

    testWidgets('a custom background color is honoured', (tester) async {
      final (kernel, handle, _) = (await tester.runAsync(() => rig<FakePlayerAdapter>(FakePlayerAdapter.new)))!;
      addTearDown(kernel.dispose);

      await tester.pumpWidget(MediaPlayerView(handle: handle, backgroundColor: const Color(0x11223344)));

      expect(tester.widget<ColoredBox>(find.byType(ColoredBox)).color, const Color(0x11223344));
    });

    testWidgets('the video subtree is built once and reused across rebuilds', (tester) async {
      final (kernel, handle, video) = (await tester.runAsync(() => rig(_VideoAdapter.new)))!;
      addTearDown(kernel.dispose);

      await tester.pumpWidget(MediaPlayerView(handle: handle));
      final before = tester.widget<KeyedSubtree>(find.byType(KeyedSubtree));

      await tester.pumpWidget(MediaPlayerView(handle: handle));
      final after = tester.widget<KeyedSubtree>(find.byType(KeyedSubtree));

      expect(
        identical(before, after),
        isTrue,
        reason: 'the most expensive widget in the tree skips no-change rebuilds',
      );
      expect(video.attachCount, greaterThanOrEqualTo(1), reason: 'the surface was offered to the handle');
    });

    testWidgets('the fit rides to the adapter, on bind and on change', (tester) async {
      final (kernel, handle, video) = (await tester.runAsync(() => rig(_VideoAdapter.new)))!;
      addTearDown(kernel.dispose);

      await tester.pumpWidget(MediaPlayerView(handle: handle));
      expect(video.fits, contains(BoxFit.contain));

      await tester.pumpWidget(MediaPlayerView(handle: handle, fit: BoxFit.cover));
      expect(video.fits, contains(BoxFit.cover));
    });

    testWidgets('the capture boundary is opt-out, both ways', (tester) async {
      final (kernel, handle, _) = (await tester.runAsync(() => rig(_VideoAdapter.new)))!;
      addTearDown(kernel.dispose);

      await tester.pumpWidget(MediaPlayerView(handle: handle));
      expect(find.byType(RepaintBoundary), findsOneWidget);

      await tester.pumpWidget(MediaPlayerView(handle: handle, captureBoundary: false));
      expect(
        find.byType(RepaintBoundary),
        findsNothing,
        reason: 'a capture would read a boundary that is no longer in the tree',
      );

      await tester.pumpWidget(MediaPlayerView(handle: handle));
      expect(find.byType(RepaintBoundary), findsOneWidget);
    });

    testWidgets('mirroring wraps the picture, and only then', (tester) async {
      final (kernel, handle, _) = (await tester.runAsync(() => rig(_VideoAdapter.new)))!;
      addTearDown(kernel.dispose);

      await tester.pumpWidget(MediaPlayerView(handle: handle));
      expect(find.byType(Transform), findsNothing);

      await tester.pumpWidget(MediaPlayerView(handle: handle, mirror: true));
      expect(find.byType(Transform), findsOneWidget);
    });

    testWidgets('a supplied zoom wraps the picture only while active', (tester) async {
      final (kernel, handle, _) = (await tester.runAsync(() => rig(_VideoAdapter.new)))!;
      addTearDown(kernel.dispose);

      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      await tester.pumpWidget(MediaPlayerView(handle: handle, zoom: zoom));
      expect(find.byType(ClipRect), findsNothing, reason: 'at rest there is no wrapper at all');

      zoom.zoomTo(2.5, const Offset(100, 100), const Size(200, 200));
      await tester.pump();
      expect(find.byType(ClipRect), findsOneWidget);

      zoom.reset();
      await tester.pump();
      expect(find.byType(ClipRect), findsNothing);
    });

    testWidgets('a double tap magnifies around the tapped point', (tester) async {
      final (kernel, handle, _) = (await tester.runAsync(() => rig(_VideoAdapter.new)))!;
      addTearDown(kernel.dispose);

      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      await tester.pumpWidget(MediaPlayerView(handle: handle, zoom: zoom, enableDoubleTapZoom: true));
      expect(zoom.isZoomed, isFalse);

      // WidgetTester has no double-tap convenience: two taps separated by
      // more than the minimum gap are what the recognizer needs.
      final center = tester.getCenter(find.byType(MediaPlayerView));
      final first = await tester.startGesture(center);
      await first.up();
      await tester.pump(kDoubleTapMinTime);
      final second = await tester.startGesture(center);
      await second.up();
      await tester.pumpAndSettle();

      expect(zoom.isZoomed, isTrue);
      expect(find.byType(ClipRect), findsOneWidget);
    });

    testWidgets('a view without gestures installs no gesture layer', (tester) async {
      final (kernel, handle, _) = (await tester.runAsync(() => rig(_VideoAdapter.new)))!;
      addTearDown(kernel.dispose);

      await tester.pumpWidget(MediaPlayerView(handle: handle));

      expect(find.byType(GestureDetector), findsNothing);
    });

    testWidgets('a new source resets the magnification', (tester) async {
      final (kernel, handle, video) = (await tester.runAsync(() => rig(_VideoAdapter.new)))!;

      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      await tester.pumpWidget(MediaPlayerView(handle: handle, zoom: zoom));
      zoom.zoomTo(2.5, const Offset(100, 100), const Size(200, 200));
      await tester.pump();
      expect(zoom.isZoomed, isTrue);

      // The source announcement is synchronous with the open call; the
      // operation chain behind it belongs to the real zone, so it is
      // absorbed through the dispose's cancellation below instead of
      // being awaited inside the fake-async body (pumpEventQueue here
      // would wait on fake-zone timers that never advance).
      final opening = handle.openMedia(_media('next'), autoPlay: false);
      // The error handler must listen BEFORE the cancellation fires, or the
      // failure is reported as an unhandled async error mid-test.
      final swallowed = opening.catchError((Object _) {});
      await tester.pump(); // one beat for the stream delivery, one for the rebuild
      await tester.pump();

      expect(zoom.isZoomed, isFalse, reason: 'the next video is a different picture');
      expect(find.byType(ClipRect), findsNothing);
      expect(video.fits.last, BoxFit.contain, reason: 'the new source keeps the host fit');

      await tester.runAsync(kernel.dispose);
      await swallowed;
    });

    testWidgets('a host-owned zoom controller survives the view', (tester) async {
      final (kernel, handle, _) = (await tester.runAsync(() => rig(_VideoAdapter.new)))!;
      addTearDown(kernel.dispose);

      final zoom = VideoZoomController();

      await tester.pumpWidget(MediaPlayerView(handle: handle, zoom: zoom));
      await tester.pumpWidget(const SizedBox.expand());

      // The view owned nothing here: disposing the controller under the
      // host would be theft — this must not throw.
      zoom.zoomTo(2, Offset.zero, const Size(100, 100));
      expect(zoom.isZoomed, isTrue);
      zoom.dispose();
    });
  });
}
