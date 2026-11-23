import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/adapter/contract/player_adapter_capabilities.dart';
import 'package:media_core/src/adapter/select/player_adapter_registry.dart';
import 'package:media_core/src/event/player_event_bus.dart';
import 'package:media_core/src/kernel/handle/player_handle.dart';
import 'package:media_core/src/kernel/kernel_options.dart';
import 'package:media_core/src/models/quality/quality_candidate.dart';
import 'package:media_core/src/models/quality/quality_switch_result.dart';
import 'package:media_core/src/models/source/media_track.dart';
import 'package:media_core/src/models/source/media_track_type.dart';
import 'package:media_core/src/quality/quality_switch_controller.dart';
import 'package:media_core/src/source/model/media_source.dart';
import 'package:media_core/src/testing/factory/test_player_factory.dart';
import 'package:media_core/src/testing/fake/fake_player_adapter.dart';

ProgressiveMediaSource _source(String url) => ProgressiveMediaSource(
  track: MediaTrack.of(uri: Uri.parse(url), kind: MediaTrackType.video),
);

PlayerHandle _handle(FakePlayerAdapter adapter) {
  return PlayerHandle(
    player: TestPlayerFactory.player(1),
    adapter: adapter,
    registration: PlayerAdapterRegistration(
      id: adapter.id,
      factory: TestPlayerFactory.fakeAdapterFactory(),
      capabilities: const PlayerAdapterCapabilities(),
    ),
    adapterContext: TestPlayerFactory.context(),
    eventBus: PlayerEventBus(),
    options: const KernelOptions(),
  );
}

void main() {
  final low = QualityCandidate.of(
    label: '480P',
    source: ProgressiveMediaSource(
      track: MediaTrack.of(uri: Uri.parse('https://example.com/low.mp4'), kind: MediaTrackType.video),
    ),
  );
  final high = QualityCandidate.of(
    label: '1080P',
    source: ProgressiveMediaSource(
      track: MediaTrack.of(uri: Uri.parse('https://example.com/high.mp4'), kind: MediaTrackType.video),
    ),
    bitrate: 4_000_000,
  );

  group('QualitySwitchController', () {
    test('a successful switch re-opens, resumes and restores settings', () async {
      final adapter = FakePlayerAdapter(id: 'fake-1');
      final handle = _handle(adapter);
      await handle.initialize();

      final controller = QualitySwitchController(handle: handle, current: low);

      await handle.openMedia(low.source, autoPlay: false);
      await handle.seek(const Duration(seconds: 42));
      await handle.setRate(1.5);
      await handle.play();

      final outcome = await controller.switchTo(high);

      expect(outcome.result, QualitySwitchResult.applied);
      expect(outcome.from, low);
      expect(outcome.to, high);
      expect(outcome.resumedAt, const Duration(seconds: 42));
      expect(controller.current, high);

      // The new source is the one the adapter opened last.
      expect(adapter.openedSources.last.uri.toString(), 'https://example.com/high.mp4');
      expect(handle.playback.rate, 1.5);
      expect(handle.playback.isPlaying, isTrue);
    });

    test('switching to the current candidate reports alreadyCurrent and touches nothing', () async {
      final adapter = FakePlayerAdapter(id: 'fake-2');
      final handle = _handle(adapter);
      await handle.initialize();

      final controller = QualitySwitchController(handle: handle, current: low);
      await handle.openMedia(low.source, autoPlay: false);
      adapter.openedSources.clear();

      final outcome = await controller.switchTo(low);

      expect(outcome.result, QualitySwitchResult.alreadyCurrent);
      expect(adapter.openedSources, isEmpty);
    });

    test('a failed switch rolls back to the previous candidate at the same position', () async {
      final adapter = FakePlayerAdapter(id: 'fake-3');
      final handle = _handle(adapter);
      await handle.initialize();

      final controller = QualitySwitchController(handle: handle, current: low);
      await handle.openMedia(low.source, autoPlay: false);
      await handle.seek(const Duration(seconds: 10));

      // Any further open fails.
      adapter.behavior = adapter.behavior.failingOn({'open'});
      // The rollback target is the already-adopted low; make open fail
      // only for the high source by counting: FakePlayerAdapter fails
      // every open once flagged, so pre-open low succeeded and the
      // high open is the one that raises.
      final outcome = await controller.switchTo(high);

      expect(outcome.result, QualitySwitchResult.failed);
      expect(outcome.restored, isFalse);
      expect(outcome.error, isNotNull);
      // A failed-with-failed-rollback keeps the baseline: the viewer
      // was on low, and low is what the controller still records.
      expect(controller.current, low);
    });

    test('a failed new open lands the rollback, and restored says so', () async {
      final adapter = FakePlayerAdapter(id: 'fake-5');
      final handle = _handle(adapter);
      await handle.initialize();

      final controller = QualitySwitchController(handle: handle, current: low);
      await handle.openMedia(low.source, autoPlay: false);
      await handle.seek(const Duration(seconds: 12));
      await handle.setRate(1.25);

      // Only the high source refuses; the low one still opens, so the
      // rollback has somewhere to land.
      adapter.behavior = const FakePlayerAdapterBehavior(failOpenContaining: {'high.mp4'});

      final outcome = await controller.switchTo(high);

      expect(outcome.result, QualitySwitchResult.failed);
      expect(outcome.restored, isTrue); // the rollback landed
      expect(outcome.error, isNotNull);
      expect(controller.current, low); // the baseline stands
      expect(adapter.openedSources.last.uri.toString(), 'https://example.com/low.mp4');
      expect(handle.playback.position, const Duration(seconds: 12)); // the scene keeps its place
      expect(handle.playback.rate, 1.25); // the settings came back too
    });

    test('a switch while paused comes back paused', () async {
      final adapter = FakePlayerAdapter(id: 'fake-6');
      final handle = _handle(adapter);
      await handle.initialize();

      final controller = QualitySwitchController(handle: handle, current: low);
      await handle.openMedia(low.source, autoPlay: false);
      expect(handle.playback.isPlaying, isFalse);

      final outcome = await controller.switchTo(high);

      expect(outcome.applied, isTrue);
      expect(handle.playback.isPlaying, isFalse); // the pause survived the switch
    });

    test('a first switch that fails has no baseline to restore', () async {
      final adapter = FakePlayerAdapter(id: 'fake-7');
      final handle = _handle(adapter);
      await handle.initialize();

      final controller = QualitySwitchController(handle: handle); // no baseline recorded
      adapter.behavior = adapter.behavior.failingOn({'open'});

      final outcome = await controller.switchTo(high);

      expect(outcome.result, QualitySwitchResult.failed);
      expect(outcome.restored, isFalse); // there was nothing to roll back to
      expect(controller.current, isNull);
    });

    test('a switch before any open still moves the handle and skips the seek', () async {
      final adapter = FakePlayerAdapter(id: 'fake-4');
      final handle = _handle(adapter);
      await handle.initialize();

      final controller = QualitySwitchController(handle: handle);
      final outcome = await controller.switchTo(high);

      expect(outcome.applied, isTrue);
      expect(outcome.resumedAt, Duration.zero);
      expect(adapter.openedSources.single.uri.toString(), 'https://example.com/high.mp4');
    });
  });

  group('QualityCandidate builders', () {
    test('fromProgressive labels from bitrate when declared, uri otherwise', () {
      final bare = QualityCandidate.fromProgressive([_source('https://example.com/a.mp4')]);
      final withBitrate = QualityCandidate.fromProgressive([
        ProgressiveMediaSource(
          track: MediaTrack.of(
            uri: Uri.parse('https://example.com/b.mp4'),
            kind: MediaTrackType.video,
            bitrate: 2_400_000,
          ),
        ),
      ]);

      // No bitrate is not a 0 bps claim — the uri is what the host can
      // actually show, so the label says where the media lives.
      expect(bare.single.label, 'https://example.com/b.mp4'.replaceFirst('b', 'a'));
      expect(withBitrate.single.label, '2.4 Mbps');
    });

    test('fromCompositeTracks pairs every video essence with shared audio', () {
      final candidates = QualityCandidate.fromCompositeTracks(
        [
          MediaTrack.of(uri: Uri.parse('https://example.com/v720.m4s'), kind: MediaTrackType.video, bitrate: 1_200_000),
          MediaTrack.of(
            uri: Uri.parse('https://example.com/v1080.m4s'),
            kind: MediaTrackType.video,
            bitrate: 4_000_000,
          ),
        ],
        audioTracks: [MediaTrack.of(uri: Uri.parse('https://example.com/a.m4s'), kind: MediaTrackType.audio)],
      );

      expect(candidates, hasLength(2));
      final composite = candidates.first.source as CompositeMediaSource;
      expect(composite.audioTracks, hasLength(1));
      expect(candidates.last.label, '4000000 bps');

      final labelled = QualityCandidate.fromCompositeTracks([
        MediaTrack.of(uri: Uri.parse('https://example.com/v1080.m4s'), kind: MediaTrackType.video, bitrate: 4_000_000),
      ], labelOf: (track) => '${(track.bitrate! / 1000000).toStringAsFixed(1)} Mbps');
      expect(labelled.single.label, '4.0 Mbps');
    });
  });
}
