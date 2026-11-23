import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart' as clock_pkg;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/adapter/contract/player_adapter_capabilities.dart';
import 'package:media_core/src/adapter/select/engine_option.dart';
import 'package:media_core/src/adapter/select/player_adapter_factory.dart';
import 'package:media_core/src/adapter/state/player_adapter_event.dart';
import 'package:media_core/src/core/state/player_core_state.dart';
import 'package:media_core/src/models/lifecycle/library.dart';
import 'package:media_core/src/models/network/library.dart';
import 'package:media_core/src/models/screenshot/library.dart';
import 'package:media_core/src/models/visibility/library.dart';
import 'package:media_core/src/platform/capability/platform_type.dart';
import 'package:media_core/src/screenshot/screenshot_format.dart';
import 'package:media_core/src/source/types/source_format.dart';
import 'package:media_core/src/source/types/source_media_type.dart';
import 'package:media_core/src/source/types/source_protocol.dart';
import 'package:media_core/src/source/types/source_type.dart';
import 'package:media_core/src/testing/factory/test_player_factory.dart';
import 'package:media_core/src/testing/factory/test_session_factory.dart';
import 'package:media_core/src/testing/factory/test_source_factory.dart';
import 'package:media_core/src/testing/fake/fake_clock.dart';
import 'package:media_core/src/testing/fake/fake_lifecycle.dart';
import 'package:media_core/src/testing/fake/fake_network.dart';
import 'package:media_core/src/testing/fake/fake_platform.dart';
import 'package:media_core/src/testing/fake/fake_player.dart';
import 'package:media_core/src/testing/fake/fake_player_adapter.dart';
import 'package:media_core/src/testing/fake/fake_timer.dart';
import 'package:media_core/src/testing/fake/fake_visibility.dart';
import 'package:media_core/src/testing/test_assertions.dart';
import 'package:media_core/src/testing/test_scenarios.dart';

/// One microtask pump: broadcast controllers deliver asynchronously, so a
/// single event-loop hop drains every queued delivery.
Future<void> settle() => Future<void>.delayed(Duration.zero);

/// Variant names of [PlayerAdapterEvent], mirroring TestScenarios' private
/// mapper so tests can assert on event kinds.
String _nameOf(PlayerAdapterEvent event) {
  return event.map<String>(
    opened: (_) => 'opened',
    playing: (_) => 'playing',
    paused: (_) => 'paused',
    stopped: (_) => 'stopped',
    buffering: (_) => 'buffering',
    completed: (_) => 'completed',
    positionChanged: (_) => 'positionChanged',
    durationChanged: (_) => 'durationChanged',
    videoSizeChanged: (_) => 'videoSizeChanged',
    videoFrameProgress: (_) => 'videoFrameProgress',
    videoReconfigured: (_) => 'videoReconfigured',
    hwdecChanged: (_) => 'hwdecChanged',
    audioReconfigured: (_) => 'audioReconfigured',
    audioDeviceChanged: (_) => 'audioDeviceChanged',
    subtitleChanged: (_) => 'subtitleChanged',
    cacheChanged: (_) => 'cacheChanged',
    bufferedRangesChanged: (_) => 'bufferedRangesChanged',
    metadataChanged: (_) => 'metadataChanged',
    playlistChanged: (_) => 'playlistChanged',
    clientMessage: (_) => 'clientMessage',
    logMessage: (_) => 'logMessage',
    volumeChanged: (_) => 'volumeChanged',
    rateChanged: (_) => 'rateChanged',
    loudnessChanged: (_) => 'loudnessChanged',
    error: (_) => 'error',
  );
}

void main() {
  group('FakeClock', () {
    test('the anchor stays put until the test argues it forward', () {
      final clock = FakeClock.start();

      expect(clock.now, DateTime.utc(2024));

      clock.advance(const Duration(minutes: 5));

      expect(clock.now, DateTime.utc(2024, 1, 1, 0, 5));
    });

    test('a custom anchor is honored verbatim', () {
      final clock = FakeClock.start(DateTime.utc(2020, 3, 15));

      expect(clock.now, DateTime.utc(2020, 3, 15));
    });

    test('run installs the clock so clock.now reads the fake', () {
      final clock = FakeClock.start(DateTime.utc(2021));

      final inside = clock.run(() => clock_pkg.clock.now());

      expect(inside, DateTime.utc(2021));
    });

    test('runAsync keeps answering the fake across awaits', () async {
      final clock = FakeClock.start(DateTime.utc(2022));

      await clock.runAsync(() async {
        await Future<void>.delayed(Duration.zero);

        expect(clock_pkg.clock.now(), DateTime.utc(2022));
      });
    });

    test('advanceTo refuses a rewind but takes any later instant', () {
      final clock = FakeClock.start(DateTime.utc(2024))..advanceTo(DateTime.utc(2023)); // stale rewind is ignored
      expect(clock.now, DateTime.utc(2024));

      clock.advanceTo(DateTime.utc(2024, 1, 2));
      expect(clock.now, DateTime.utc(2024, 1, 2));

      clock.advanceTo(DateTime.utc(2024, 1, 2)); // equal instant is a no-op
      expect(clock.now, DateTime.utc(2024, 1, 2));
    });
  });

  group('FakeTimer', () {
    test('the callback fires only once pumped time reaches the due line', () {
      var fires = 0;
      final timer = FakeTimer(const Duration(milliseconds: 100), () => fires++)..pump(const Duration(milliseconds: 40));
      expect(timer.isActive, isTrue);
      expect(fires, 0);

      timer.pump(const Duration(milliseconds: 60));
      expect(fires, 1);
      expect(timer.isActive, isFalse);
      expect(timer.fired, isTrue);
      expect(timer.elapsed, const Duration(milliseconds: 100));
      expect(timer.pumpCount, 2);
    });

    test('overshooting the due line in one pump still fires once', () {
      var fires = 0;
      FakeTimer(const Duration(milliseconds: 50), () => fires++).pump(const Duration(hours: 1));

      expect(fires, 1);
    });

    test('a fired or canceled timer swallows further pumps', () {
      var fires = 0;
      final timer = FakeTimer(const Duration(milliseconds: 10), () => fires++)
        ..pump(const Duration(milliseconds: 10))
        ..pump(const Duration(milliseconds: 10));

      expect(fires, 1);
      expect(timer.pumpCount, 1); // the post-fire pump is not even recorded
      expect(timer.tick, 1);

      final canceled = FakeTimer(const Duration(milliseconds: 10), () => fail('should not fire'))..cancel();
      expect(canceled.isActive, isFalse);
      canceled
        ..pump(const Duration(milliseconds: 10))
        ..fireNow();
      expect(canceled.pumpCount, 0);
    });

    test('fireNow lands the callback without any pumped time', () {
      var fires = 0;
      final timer = FakeTimer(const Duration(minutes: 5), () => fires++)..fireNow();

      expect(fires, 1);
      expect(timer.elapsed, Duration.zero);
    });

    test('a zero-duration timer fires on the first bare pump', () {
      var fires = 0;
      FakeTimer(Duration.zero, () => fires++).pump();

      expect(fires, 1);
    });
  });

  group('FakePlayerAdapter', () {
    test('every contract call is recorded in invocation order', () async {
      final adapter = FakePlayerAdapter();
      final context = TestPlayerFactory.context();

      await adapter.initialize(context);
      await adapter.open(TestSourceFactory.httpMp4());
      await adapter.play();
      await adapter.pause();
      await adapter.stop();
      await adapter.seek(const Duration(seconds: 10));
      await adapter.setVolume(0.4);
      await adapter.setRate(2);
      await adapter.setAudioOnly(audioOnly: true);
      await adapter.close();
      await adapter.dispose();

      expect(adapter.calls, [
        'initialize',
        'open',
        'play',
        'pause',
        'stop',
        'seek',
        'setVolume',
        'setRate',
        'setAudioOnly',
        'close',
        'dispose',
      ]);
      expect(adapter.disposed, isTrue);
    });

    test('open answers with the scripted dimensions and announces them', () async {
      final adapter = FakePlayerAdapter(behavior: const FakePlayerAdapterBehavior(openWidth: 1920, openHeight: 1080));
      final names = <String>[];
      final subscription = adapter.events.listen((event) => names.add(_nameOf(event)));
      final media = TestSourceFactory.httpMp4();

      await adapter.initialize(TestPlayerFactory.context());
      await adapter.open(media);
      await settle();

      expect(adapter.openedSources, [media]);
      expect(adapter.currentSource?.id, media.id);
      expect(adapter.state.hasSource, isTrue); // the mirror's opened flag
      expect(adapter.duration, const Duration(minutes: 3));
      expect(names, ['opened', 'durationChanged', 'videoSizeChanged']);

      await subscription.cancel();
    });

    test('the announce knob separates an announcing engine from a latched one', () async {
      final announcing = FakePlayerAdapter();
      final latched = FakePlayerAdapter(behavior: const FakePlayerAdapterBehavior(announcesPlaying: false));

      final announcingNames = <String>[];
      final latchedNames = <String>[];
      final s1 = announcing.events.listen((event) => announcingNames.add(_nameOf(event)));
      final s2 = latched.events.listen((event) => latchedNames.add(_nameOf(event)));

      await announcing.initialize(TestPlayerFactory.context());
      await latched.initialize(TestPlayerFactory.context());
      await announcing.play();
      await latched.play();
      await settle();

      expect(announcing.state.playing, isTrue);
      expect(latched.state.playing, isTrue); // the mirror moved regardless
      expect(announcingNames, contains('playing'));
      expect(latchedNames, isEmpty); // the latched engine stays silent

      await s1.cancel();
      await s2.cancel();
    });

    test('setVolume keeps the raw argument but announces the clamped value', () async {
      final adapter = FakePlayerAdapter();
      final volumes = <double>[];
      final subscription = adapter.events.listen(
        (event) => event.map<void>(
          volumeChanged: (event) => volumes.add(event.volume),
          opened: (_) {},
          playing: (_) {},
          paused: (_) {},
          stopped: (_) {},
          buffering: (_) {},
          completed: (_) {},
          positionChanged: (_) {},
          durationChanged: (_) {},
          videoSizeChanged: (_) {},
          videoFrameProgress: (_) {},
          videoReconfigured: (_) {},
          hwdecChanged: (_) {},
          audioReconfigured: (_) {},
          audioDeviceChanged: (_) {},
          subtitleChanged: (_) {},
          cacheChanged: (_) {},
          bufferedRangesChanged: (_) {},
          metadataChanged: (_) {},
          playlistChanged: (_) {},
          clientMessage: (_) {},
          logMessage: (_) {},
          rateChanged: (_) {},
          loudnessChanged: (_) {},
          error: (_) {},
        ),
      );

      await adapter.setVolume(1.5);
      await adapter.setVolume(-2);
      await settle();

      expect(adapter.volumes, [1.5, -2]); // the raw arguments are kept
      expect(volumes, [1.0, 0.0]); // what the stream hears is clamped

      await subscription.cancel();
    });

    test('stop answers zero position and a fresh completed flag', () async {
      final adapter = FakePlayerAdapter();

      await adapter.open(TestSourceFactory.httpMp4());
      await adapter.play();
      adapter.emitCompleted();
      await adapter.stop();

      expect(adapter.state.completed, isFalse);
      expect(adapter.state.playing, isFalse);
      expect(adapter.state.paused, isFalse);
      expect(adapter.position, Duration.zero);
    });

    test('capture refuses silently when the capability is missing', () async {
      final adapter = FakePlayerAdapter(); // default capabilities have no screenshot
      final request = ScreenshotRequest.of(format: ScreenshotFormat.png);

      final bytes = await adapter.captureFrame(request);

      expect(bytes, isNull);
      expect(adapter.screenshotRequests, isEmpty);
      expect(adapter.calls, contains('captureFrame'));
    });

    test('a capture-capable fake answers its scripted bytes', () async {
      final payload = Uint8List.fromList(<int>[1, 2, 3]);
      final adapter = FakePlayerAdapter(
        behavior: FakePlayerAdapterBehavior(
          capabilities: const PlayerAdapterCapabilities(supportsScreenshot: true),
          screenshotBytes: payload,
        ),
      );
      final request = ScreenshotRequest.of(format: ScreenshotFormat.jpeg);

      final bytes = await adapter.captureFrame(request);

      expect(identical(bytes, payload), isTrue);
      expect(adapter.screenshotRequests, [request]);
    });

    test('failOpenContaining refuses one source while another opens fine', () async {
      final adapter = FakePlayerAdapter(behavior: const FakePlayerAdapterBehavior(failOpenContaining: {'bad-host'}));

      await expectLater(adapter.open(TestSourceFactory.httpMp4(url: 'https://bad-host.com/v.mp4')), throwsStateError);
      expect(adapter.openedSources, isEmpty);

      await adapter.open(TestSourceFactory.httpMp4()); // the rollback candidate
      expect(adapter.openedSources, hasLength(1));
    });

    test('failOn throws the injected error object itself', () async {
      final failure = StateError('boom');
      final adapter = FakePlayerAdapter(
        behavior: FakePlayerAdapterBehavior(failOn: {'play'}, failureError: failure),
      );

      await expectLater(adapter.play(), throwsA(same(failure)));
    });

    test('a failing method never reaches the recording lists', () async {
      final adapter = FakePlayerAdapter(behavior: const FakePlayerAdapterBehavior(failOn: {'setVolume'}));

      await expectLater(adapter.setVolume(0.3), throwsStateError);

      expect(adapter.volumes, isEmpty);
    });

    test('failingOn carries the response fields a forgetful copy would drop', () {
      final payload = Uint8List.fromList(<int>[9]);
      final base = FakePlayerAdapterBehavior(
        announcesPlaying: false,
        screenshotBytes: payload,
        openDuration: const Duration(seconds: 7),
        openWidth: 100,
        openHeight: 50,
        applyInitialConfig: false,
      );

      final copy = base.failingOn({'open'});

      expect(copy.announcesPlaying, isFalse);
      expect(identical(copy.screenshotBytes, payload), isTrue);
      expect(copy.openDuration, const Duration(seconds: 7));
      expect(copy.openWidth, 100);
      expect(copy.openHeight, 50);
      expect(copy.applyInitialConfig, isFalse);
    });

    test('the gate holds play until the test lets it go', () async {
      final adapter = FakePlayerAdapter();
      final release = Completer<void>();

      await adapter.initialize(TestPlayerFactory.context());

      adapter.gate = (call) async {
        expect(call, 'play');
        await release.future;
      };

      final playing = adapter.play();

      await Future<void>.delayed(Duration.zero);
      expect(adapter.state.playing, isFalse); // still held in flight

      release.complete();
      await playing;

      expect(adapter.state.playing, isTrue);
    });

    test('engine options are recorded and the handler scripts each answer', () async {
      final adapter = FakePlayerAdapter()
        ..engineOptionHandler = (option) =>
            option.key == 'speed' ? EngineOptionOutcome.stagedForNextOpen : EngineOptionOutcome.appliedLive;

      final outcomes = await adapter.applyEngineOptions([
        const EngineOption('speed', 2.0),
        const EngineOption('cache', 'yes'),
      ]);

      expect(outcomes, [EngineOptionOutcome.stagedForNextOpen, EngineOptionOutcome.appliedLive]);
      expect(adapter.receivedEngineOptions.map((option) => option.key), ['speed', 'cache']);
    });

    test('dispose closes the event stream and clears the mirror', () async {
      final adapter = FakePlayerAdapter();
      await adapter.initialize(TestPlayerFactory.context());
      await adapter.open(TestSourceFactory.httpMp4());
      await adapter.play();

      var done = false;
      final subscription = adapter.events.listen((_) {}, onDone: () => done = true);

      await adapter.dispose();
      await settle();

      expect(done, isTrue);
      expect(adapter.initialized, isFalse);
      expect(adapter.currentSource, isNull);
      expect(adapter.state.isIdle, isTrue);

      await subscription.cancel();
    });

    test('emits after dispose are swallowed, not thrown', () async {
      final adapter = FakePlayerAdapter();
      await adapter.dispose();

      adapter.emitPlaying(); // must not throw on the closed controller

      expect(adapter.eventCount, 1); // the generation still counted it
    });

    test('manual emit helpers move the mirror and the stream together', () async {
      final adapter = FakePlayerAdapter();
      final names = <String>[];
      final subscription = adapter.events.listen((event) => names.add(_nameOf(event)));

      await adapter.initialize(TestPlayerFactory.context());

      adapter
        ..emitPlaying()
        ..emitBuffering(buffering: true, progress: 0.5)
        ..emitPosition(const Duration(seconds: 9))
        ..updateDuration(const Duration(seconds: 99))
        ..emitVolumeChanged(2) // clamped on the helper path too
        ..emitRateChanged(1.25)
        ..emitVideoReconfigured()
        ..emitVideoFrameProgress()
        ..emitVideoSizeChanged(width: 640, height: 360)
        ..emitVideoSizeChanged(width: 0, height: 360) // non-positive is ignored
        ..emitError('broken');

      await settle();

      expect(adapter.position, const Duration(seconds: 9));
      expect(adapter.duration, const Duration(seconds: 99));
      expect(adapter.state.hasError, isTrue);
      expect(adapter.state.playing, isFalse);
      expect(adapter.eventCount, 10); // the ignored size change did not count

      expect(names, contains('playing'));
      expect(names, contains('buffering'));
      expect(names.where((name) => name == 'videoSizeChanged'), hasLength(1));
      expect(names, contains('videoFrameProgress'));
      expect(names, contains('videoReconfigured'));
      expect(names, contains('error'));
      expect(names, isNot(contains('completed'))); // only emitCompleted lands it

      await subscription.cancel();
    });

    test('completion only lands through its own helper', () async {
      final adapter = FakePlayerAdapter();
      final names = <String>[];
      final subscription = adapter.events.listen((event) => names.add(_nameOf(event)));

      await adapter.initialize(TestPlayerFactory.context());
      adapter.emitCompleted();

      expect(adapter.state.completed, isTrue);

      await settle();
      expect(names, contains('completed'));

      await subscription.cancel();
    });
  });

  group('PlayerAdapterStateMirror', () {
    test('unset-sentinel fields clear on explicit null and hold on omission', () {
      const mirror = PlayerAdapterStateMirror.initial();
      final stamped = mirror.copyWith(duration: Duration.zero, width: 100, height: 60, errorMessage: 'x');

      expect(stamped.duration, Duration.zero);
      expect(stamped.width, 100);

      final cleared = stamped.copyWith(duration: null, width: null, height: null, errorMessage: null);
      final kept = stamped.copyWith();

      expect(cleared.duration, isNull);
      expect(cleared.width, isNull);
      expect(cleared.errorMessage, isNull);
      expect(kept.duration, Duration.zero); // omission keeps the old value
      expect(kept.width, 100);
    });

    test('toPlayerState answers idle before initialize', () {
      const mirror = PlayerAdapterStateMirror.initial();

      expect(mirror.toPlayerState(), PlayerCoreState.idle);
    });

    test('the playback ladder prefers error over completed over buffering', () {
      expect(
        const PlayerAdapterStateMirror(
          initialized: true,
          hasError: true,
          completed: true,
          buffering: true,
          playing: true,
        ).toPlayerState().hasError,
        isTrue,
      );
      expect(
        const PlayerAdapterStateMirror(initialized: true, completed: true, buffering: true).toPlayerState().completed,
        isTrue,
      );
      expect(
        const PlayerAdapterStateMirror(initialized: true, buffering: true, playing: true).toPlayerState().buffering,
        isTrue,
      );
      expect(const PlayerAdapterStateMirror(initialized: true, playing: true).toPlayerState().playing, isTrue);
      expect(const PlayerAdapterStateMirror(initialized: true, paused: true).toPlayerState().paused, isTrue);
      expect(const PlayerAdapterStateMirror(initialized: true).toPlayerState().stopped, isTrue);
    });

    test('video capability needs both dimensions', () {
      expect(const PlayerAdapterStateMirror(initialized: true, width: 100).toPlayerState().videoEnabled, isFalse);
      expect(
        const PlayerAdapterStateMirror(initialized: true, width: 100, height: 50).toPlayerState().videoEnabled,
        isTrue,
      );
    });
  });

  group('FakePlayerAdapterFactory', () {
    test('created ids count up under the configured prefix', () {
      final factory = FakePlayerAdapterFactory(prefix: 'unit');

      final a = factory.create();
      final b = factory.create();

      expect(a.id, 'unit-1');
      expect(b.id, 'unit-2');
    });

    test('the shared behavior reaches every created adapter', () async {
      final factory = FakePlayerAdapterFactory(behavior: const FakePlayerAdapterBehavior(failOn: {'open'}));

      await expectLater(factory.create().open(TestSourceFactory.httpMp4()), throwsStateError);
    });
  });

  group('FakeLifecycleObserver', () {
    test('every pushed event is recorded with its type in order', () {
      final observer = FakeLifecycleObserver()
        ..onLifecycleEvent(FakeLifecycleEvents.of(LifecycleEventType.created))
        ..onLifecycleEvent(FakeLifecycleEvents.of(LifecycleEventType.activated));

      expect(observer.count, 2);
      expect(observer.types, [LifecycleEventType.created, LifecycleEventType.activated]);
      expect(observer.last?.type, LifecycleEventType.activated);
      expect(observer.received(LifecycleEventType.created), isTrue);
      expect(observer.received(LifecycleEventType.disposed), isFalse);
    });

    test('reset empties the book without breaking recording', () {
      final observer = FakeLifecycleObserver()
        ..onLifecycleEvent(FakeLifecycleEvents.of(LifecycleEventType.created))
        ..reset()
        ..onLifecycleEvent(FakeLifecycleEvents.of(LifecycleEventType.paused));

      expect(observer.count, 1);
    });

    test('the event list refuses mutation', () {
      final observer = FakeLifecycleObserver();

      expect(() => observer.events.add(FakeLifecycleEvents.of(LifecycleEventType.created)), throwsUnsupportedError);
    });

    test('attach and detach marks answer independently of events', () {
      final observer = FakeLifecycleObserver();

      expect(observer.attached, isFalse);
      expect(observer.detached, isFalse);

      observer
        ..markAttached()
        ..markDetached();

      expect(observer.attached, isTrue);
      expect(observer.detached, isTrue);
    });

    test('the scripted sequences carry the lifecycle stages in order', () {
      expect(FakeLifecycleEvents.foregroundSequence().map((event) => event.type), [
        LifecycleEventType.created,
        LifecycleEventType.initialized,
        LifecycleEventType.activated,
      ]);
      expect(FakeLifecycleEvents.backgroundSequence().map((event) => event.type), [
        LifecycleEventType.paused,
        LifecycleEventType.inactive,
      ]);
      expect(FakeLifecycleEvents.disposeSequence().map((event) => event.type), [
        LifecycleEventType.inactive,
        LifecycleEventType.detached,
        LifecycleEventType.disposing,
        LifecycleEventType.disposed,
      ]);
    });

    test('an explicit timestamp wins over the clock', () {
      final stamp = DateTime.utc(2020);

      expect(FakeLifecycleEvents.of(LifecycleEventType.created, timestamp: stamp).timestamp, stamp);
    });
  });

  group('FakeVisibilityObserver', () {
    test('ratio events accumulate with their visibility values', () {
      final observer = FakeVisibilityObserver()
        ..onVisibilityEvent(FakeVisibilityEvents.ratio(0.5))
        ..onVisibilityEvent(FakeVisibilityEvents.ratio(1));

      expect(observer.count, 2);
      expect(observer.latestRatio, 1);
      expect(observer.sawVisible, isTrue);
      expect(observer.sawHidden, isFalse);
    });

    test('an empty observer answers zero and no sightings', () {
      final observer = FakeVisibilityObserver();

      expect(observer.latestRatio, 0);
      expect(observer.sawVisible, isFalse);
      expect(observer.sawHidden, isFalse);
      expect(observer.last, isNull);
    });

    test('the hidden builder pins the zero ratio', () {
      final observer = FakeVisibilityObserver()..onVisibilityEvent(FakeVisibilityEvents.hidden());

      expect(observer.sawHidden, isTrue);
      expect(observer.latestRatio, 0);
      expect(observer.last?.type, VisibilityEventType.hidden);
    });

    test('reset empties the book', () {
      final observer = FakeVisibilityObserver()
        ..onVisibilityEvent(FakeVisibilityEvents.visible())
        ..reset();

      expect(observer.count, 0);
    });
  });

  group('FakeNetworkMonitor', () {
    test('a fresh monitor reports the unknown initial state', () {
      final monitor = FakeNetworkMonitor();

      expect(monitor.started, isFalse);
      expect(monitor.state.connected, isFalse);
      expect(monitor.metrics.downloadSpeed, isNull);
    });

    test('updateState pushes the snapshot and its derived condition', () async {
      final monitor = FakeNetworkMonitor();
      final conditions = <NetworkCondition>[];
      final s1 = monitor.conditionStream.listen(conditions.add);

      monitor.updateState(NetworkState.of(connected: true, type: NetworkType.wifi));
      await settle();

      expect(monitor.state.connected, isTrue);
      expect(conditions.single.connected, isTrue);
      expect(conditions.single.type, NetworkType.wifi);

      await s1.cancel();
    });

    test('updateMetrics flows through its own stream', () async {
      final monitor = FakeNetworkMonitor();
      final metrics = <NetworkMetrics>[];
      final s1 = monitor.metricsStream.listen(metrics.add);

      monitor.updateMetrics(NetworkMetrics.of(downloadSpeed: 4200));
      await settle();

      expect(metrics.single.downloadSpeed, 4200);
      expect(monitor.metrics.downloadSpeed, 4200);

      await s1.cancel();
    });

    test('stop drops the started flag without closing the streams', () async {
      final monitor = FakeNetworkMonitor();
      final states = <NetworkState>[];
      final s1 = monitor.stateStream.listen(states.add);

      await monitor.start();
      await monitor.stop();

      expect(monitor.started, isFalse);
      monitor.updateState(NetworkState.of(connected: true));
      await settle();
      expect(states, hasLength(1)); // streams still alive after stop

      await s1.cancel();
    });

    test('dispose closes every stream exactly once', () async {
      final monitor = FakeNetworkMonitor();
      var done = 0;
      final s1 = monitor.stateStream.listen((_) {}, onDone: () => done++);
      final s2 = monitor.conditionStream.listen((_) {}, onDone: () => done++);
      final s3 = monitor.metricsStream.listen((_) {}, onDone: () => done++);

      await monitor.dispose();
      await monitor.dispose(); // idempotent
      await settle();

      expect(done, 3);
      expect(monitor.disposed, isTrue);
      expect(monitor.started, isFalse);

      await s1.cancel();
      await s2.cancel();
      await s3.cancel();
    });

    test('a late push after dispose updates the snapshot without throwing', () async {
      final monitor = FakeNetworkMonitor();
      final states = <NetworkState>[];
      final s1 = monitor.stateStream.listen(states.add);

      await monitor.dispose();

      expect(() => monitor.updateState(NetworkState.of(connected: true)), returnsNormally);
      expect(() => monitor.updateMetrics(NetworkMetrics.empty()), returnsNormally);
      expect(monitor.state.connected, isTrue); // the snapshot still moved

      await settle();
      expect(states, isEmpty); // but the closed stream stays silent

      await s1.cancel();
    });

    test('start refuses to re-arm a disposed monitor', () async {
      final monitor = FakeNetworkMonitor();

      await monitor.dispose();
      await monitor.start();

      expect(monitor.started, isFalse);
    });
  });

  group('FakePlatformProvider', () {
    test('defaults answer an unknown platform and an unready flag', () {
      final provider = FakePlatformProvider();

      expect(provider.type, PlatformType.unknown);
      expect(provider.info.name, 'FakeDevice');
      expect(provider.isReady, isFalse);

      provider.markReady();
      expect(provider.isReady, isTrue);
    });

    test('the provider slots are mutable for mid-test re-scripting', () {
      final provider = FakePlatformProvider()..type = PlatformType.android;

      expect(provider.type, PlatformType.android);
    });
  });

  group('FakePlayer', () {
    test('the same seed always mints the same identity', () {
      final a = FakePlayer.fromSeed(7).player;
      final b = FakePlayer.fromSeed(7).player;

      expect(a.id.value, b.id.value);
      expect(a.id.value, 'fake-player-7');
    });

    test('different seeds never collide', () {
      expect(FakePlayer.fromSeed(1).player.id.value, isNot(FakePlayer.fromSeed(2).player.id.value));
    });

    test('seed timestamps derive from the seed deterministically', () {
      expect(FakePlayer.fromSeed(0).player.createdAt, DateTime.fromMillisecondsSinceEpoch(0));
    });

    test('seeds maps a batch in order', () {
      final players = FakePlayer.seeds([1, 2, 3]);

      expect(players.map((player) => player.id.value), ['fake-player-1', 'fake-player-2', 'fake-player-3']);
    });

    test('generate honors an explicit createdAt', () {
      final stamp = DateTime.utc(2025);

      final identity = FakePlayer.generate(createdAt: stamp);

      expect(identity.createdAt, stamp);
    });
  });

  group('TestPlayerFactory', () {
    test('player and players mint deterministic identities', () {
      final one = TestPlayerFactory.player(42);
      final batch = TestPlayerFactory.players(3);

      expect(one.id.value, 'fake-player-42');
      expect(batch.map((player) => player.id.value).toSet(), hasLength(3));
    });

    test('context defaults to the well-known test ids', () {
      final context = TestPlayerFactory.context();

      expect(context.playerId.value, 'test-player');
      expect(TestPlayerFactory.playerId('other').value, 'other');
    });

    test('fakeAdapter hands out a working fake and the factory registers it', () async {
      final adapter = TestPlayerFactory.fakeAdapter();

      await adapter.initialize(TestPlayerFactory.context());
      expect(adapter.initialized, isTrue);

      final PlayerAdapterFactory factory = TestPlayerFactory.fakeAdapterFactory();
      final created = factory.create('fake');
      expect(created, isA<FakePlayerAdapter>());
    });
  });

  group('TestSourceFactory', () {
    test('httpMp4 carries its url, protocol, format and headers', () {
      final source = TestSourceFactory.httpMp4();

      expect(source.uri, Uri.parse('https://example.com/video.mp4'));
      expect(source.protocol, SourceProtocol.https);
      expect(source.type, SourceType.remote);
      expect(source.mediaType, SourceMediaType.video);
      expect(source.format, SourceFormat.mp4);
      expect(source.title, 'HTTP MP4 sample');
    });

    test('custom url and headers flow through httpMp4', () {
      final source = TestSourceFactory.httpMp4(url: 'https://cdn.example.org/a.mp4');

      expect(source.uri.host, 'cdn.example.org');
    });

    test('the audio, live, dash, file and asset shapes each match their wire', () {
      expect(TestSourceFactory.httpAudio().mediaType, SourceMediaType.audio);
      expect(TestSourceFactory.httpAudio().format, SourceFormat.mp3);

      final hls = TestSourceFactory.hlsLive();
      expect(hls.type, SourceType.live);
      expect(hls.protocol, SourceProtocol.hls);
      expect(hls.format, SourceFormat.m3u8);

      final dash = TestSourceFactory.dash();
      expect(dash.protocol, SourceProtocol.dash);
      expect(dash.format, SourceFormat.mpd);

      final file = TestSourceFactory.file(path: '/tmp/movie.mp4');
      expect(file.type, SourceType.file);
      expect(file.protocol, SourceProtocol.file);
      expect(file.uri.scheme, 'file');

      final asset = TestSourceFactory.asset();
      expect(asset.type, SourceType.asset);
      expect(asset.protocol, SourceProtocol.asset);
    });

    test('rtmp keeps the live type over its own protocol', () {
      final source = TestSourceFactory.rtmp();

      expect(source.protocol, SourceProtocol.rtmp);
      expect(source.type, SourceType.live);
    });

    test('all() hands back the full distinct sample shelf', () {
      final all = TestSourceFactory.all();

      expect(all, hasLength(7));
      expect(all.map((source) => source.id.value).toSet(), hasLength(7));
    });
  });

  group('TestSessionFactory', () {
    test('context wires the ids and the default http mp4 source', () {
      final context = TestSessionFactory.context();

      expect(context.playerId.value, 'test-player');
      expect(context.sessionId.value, 'test-session');
      expect(context.sourceId, TestSourceFactory.httpMp4().id);
    });

    test('contextFor keeps an arbitrary source identity', () {
      final hls = TestSourceFactory.hlsLive();
      final context = TestSessionFactory.contextFor(hls);

      expect(context.sourceId, hls.id);
    });

    test('session carries its context and sessions count off distinctly', () {
      final session = TestSessionFactory.session();
      final batch = TestSessionFactory.sessions(3);

      expect(session.context.playerId.value, 'test-player');
      expect(batch.map((item) => item.context.playerId.value).toSet(), hasLength(3));
    });
  });

  group('TestAssertions', () {
    test('state predicates answer each playback shape through the fake', () async {
      final adapter = FakePlayerAdapter();

      TestAssertions.isIdle(adapter.state); // uninitialized mirror maps to idle

      await adapter.initialize(TestPlayerFactory.context());
      await adapter.open(TestSourceFactory.httpMp4());
      await adapter.play();
      TestAssertions.isPlaying(adapter.state);

      await adapter.pause();
      TestAssertions.isPaused(adapter.state);

      adapter.emitBuffering(buffering: true);
      TestAssertions.isBuffering(adapter.state);

      adapter.emitCompleted();
      TestAssertions.isCompleted(adapter.state);

      adapter.emitError('x');
      TestAssertions.hasError(adapter.state);
    });

    test('isDisposed demands a disposed lifecycle', () {
      expect(() => TestAssertions.isDisposed(PlayerCoreState.idle), throwsStateError);
    });

    test('disposesCleanly passes a well-behaved disposer and wraps a throwing one', () async {
      await TestAssertions.disposesCleanly(() async {});

      await expectLater(
        TestAssertions.disposesCleanly(() async => throw StateError('nope')),
        throwsA(isA<StateError>().having((error) => error.message, 'message', contains('dispose threw'))),
      );
    });

    test('nextEvent returns the first stream value matching the test', () async {
      final monitor = FakeNetworkMonitor();

      unawaited(Future<void>(() => monitor.updateMetrics(NetworkMetrics.of(downloadSpeed: 100))));
      unawaited(Future<void>(() => monitor.updateMetrics(NetworkMetrics.of(downloadSpeed: 9000))));

      final fast = await TestAssertions.nextEvent<NetworkMetrics>(
        monitor.metricsStream,
        (metrics) => (metrics.downloadSpeed ?? 0) > 1000,
      );

      expect(fast.downloadSpeed, 9000);
    });

    test('completesWithin passes a ready future and times a hanging one out', () async {
      await TestAssertions.completesWithin(Future<void>.value(), const Duration(milliseconds: 50));

      await expectLater(
        TestAssertions.completesWithin(Completer<void>().future, const Duration(milliseconds: 20)),
        throwsStateError,
      );
    });

    test('containsError demands at least one error event', () {
      final events = <PlayerAdapterEvent>[const PlayerAdapterEvent.error(message: 'x')];

      TestAssertions.containsError(events);
      expect(
        () => TestAssertions.containsError(<PlayerAdapterEvent>[const PlayerAdapterEvent.playing()]),
        throwsStateError,
      );
    });
  });

  group('TestScenarios', () {
    test('playPauseStop rides a compliant adapter end to end', () async {
      final adapter = FakePlayerAdapter();

      final events = await TestScenarios.playPauseStop(adapter);

      expect(events, isNotEmpty);
      expect(adapter.calls, containsAllInOrder(['open', 'play', 'pause', 'stop']));
    });

    test('a latched engine that never announces playing fails the scenario', () async {
      final adapter = FakePlayerAdapter(behavior: const FakePlayerAdapterBehavior(announcesPlaying: false));

      await expectLater(TestScenarios.playPauseStop(adapter), throwsStateError);
    });

    test('volumeAndRate round-trips through the recording lists', () async {
      final adapter = FakePlayerAdapter();

      await TestScenarios.volumeAndRate(adapter, volume: 0.25, rate: 0.5);

      expect(adapter.volumes.last, 0.25);
      expect(adapter.rates.last, 0.5);
    });

    test('seekAndComplete drives position and completion without assertions', () async {
      final adapter = FakePlayerAdapter();

      final events = await TestScenarios.seekAndComplete(adapter, target: const Duration(seconds: 5));

      expect(adapter.seeks, [const Duration(seconds: 5)]);
      final names = events.map(_nameOf).toSet();
      expect(names, contains('positionChanged'));
      expect(names, contains('completed'));
    });

    test('an adapter refusing open fails the scenario outright', () async {
      final adapter = FakePlayerAdapter(behavior: const FakePlayerAdapterBehavior(failOn: {'open'}));

      await expectLater(TestScenarios.volumeAndRate(adapter), throwsStateError);
    });
  });
}
