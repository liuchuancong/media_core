import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/adapter/select/player_adapter_factory.dart';
import 'package:media_core/src/adapter/select/player_adapter_registry.dart';
import 'package:media_core/src/composition/schedule/schedule_navigator.dart';
import 'package:media_core/src/composition/schedule/scheduled_playback.dart';
import 'package:media_core/src/composition/timeline/media_break.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/kernel/handle/player_handle.dart';
import 'package:media_core/src/kernel/kernel_options.dart';
import 'package:media_core/src/kernel/player_kernel.dart';
import 'package:media_core/src/models/composition/library.dart';
import 'package:media_core/src/models/source/player_source.dart';
import 'package:media_core/src/source/model/media_source.dart';
import 'package:media_core/src/testing/fake/fake_player_adapter.dart';

ScheduleClip content(String url, int seconds) => ScheduleClip.of(
  source: _source(url),
  duration: Duration(seconds: seconds),
);

ScheduleClip ad(String url, int seconds, {Duration? skipAfter}) => ScheduleClip.of(
  source: _source(url),
  duration: Duration(seconds: seconds),
  kind: ClipKind.advertisement,
  skipAfter: skipAfter,
);

MediaBreak pod(BreakPosition position, List<ScheduleClip> clips) => MediaBreak.of(position: position, clips: clips);

MediaSource _source(String url) => ProgressiveMediaSource.url(Uri.parse(url));

/// A kernel whose single backend is the fake adapter, reporting the given
/// dimensions on open.
Future<(PlayerKernel, PlayerHandle, FakePlayerAdapter)> rig({int width = 1920, int height = 1080}) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final kernel = PlayerKernel(options: const KernelOptions(pauseWhenBackgrounded: false))
    ..registerBackend(
      PlayerAdapterRegistration(
        id: 'fake',
        factory: DefaultPlayerAdapterFactory()
          ..register(
            'fake',
            () => FakePlayerAdapter(
              behavior: FakePlayerAdapterBehavior(openWidth: width, openHeight: height),
            ),
          ),
        capabilities: const FakePlayerAdapterBehavior().capabilities,
      ),
    );

  final handle = await kernel.create(
    source: PlayerSource.of(id: SourceId('seed'), uri: Uri.parse('https://example.com/seed.flv')),
  );
  await pumpEventQueue();

  return (kernel, handle, handle.adapter as FakePlayerAdapter);
}

/// Lets position ticks land: adapter events ride microtasks, and the
/// controller's dispatch tail adds a few more hops on top.
Future<void> settle() async {
  await pumpEventQueue();
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  await pumpEventQueue();
}

void main() {
  group('ScheduledPlayback', () {
    test('the combined timeline is the schedule, not the media', () async {
      final (kernel, handle, _) = await rig();
      addTearDown(kernel.dispose);

      final playback = ScheduledPlayback(
        handle: handle,
        schedule: PlaybackSchedule.of(
          program: content('https://e.com/p.mp4', 100),
          breaks: [
            pod(const PreRoll(), [ad('https://e.com/a1.mp4', 15)]),
          ],
        ),
      );

      expect(playback.totalDuration, const Duration(seconds: 115));
    });

    test('before the first open the combined clock is the media clock', () async {
      final (kernel, handle, _) = await rig();
      addTearDown(kernel.dispose);

      final playback = ScheduledPlayback(
        handle: handle,
        schedule: PlaybackSchedule.of(program: content('https://e.com/p.mp4', 100)),
      );

      expect(playback.combinedTimeFor(const Duration(seconds: 7)), const Duration(seconds: 7));
    });

    test('start opens the first clip and a second start is a no-op', () async {
      final (kernel, handle, fake) = await rig();
      addTearDown(kernel.dispose);

      final playback = ScheduledPlayback(
        handle: handle,
        schedule: PlaybackSchedule.of(
          program: content('https://e.com/p.mp4', 100),
          breaks: [
            pod(const PreRoll(), [ad('https://e.com/a1.mp4', 15)]),
          ],
        ),
      );
      addTearDown(playback.dispose);

      await playback.start();
      await settle();

      expect(fake.openedSources.last.uri.toString(), contains('a1.mp4'), reason: 'the pre-roll is what opens first');
      expect(fake.calls, contains('play'), reason: 'the first clip opens with autoplay');

      await playback.start();
      await settle();
      expect(
        fake.openedSources.where((s) => s.uri.toString().contains('a1.mp4')),
        hasLength(1),
        reason: 'the idempotence guard holds',
      );
    });

    test('every tick reports an observation, crossings report actions', () async {
      final (kernel, handle, fake) = await rig();
      addTearDown(kernel.dispose);

      final playback = ScheduledPlayback(
        handle: handle,
        schedule: PlaybackSchedule.of(
          program: content('https://e.com/p.mp4', 100),
          breaks: [
            pod(const PreRoll(), [ad('https://e.com/a1.mp4', 15)]),
          ],
        ),
      );
      addTearDown(playback.dispose);

      final observations = <ScheduleObservation>[];
      final subscription = playback.observationStream.listen(observations.add);
      addTearDown(subscription.cancel);

      await playback.start();
      await settle();
      expect(observations, isNotEmpty);
      expect(
        observations.first.actions.whereType<OpenClip>(),
        hasLength(1),
        reason: 'the first observation opens the pre-roll',
      );

      observations.clear();
      fake.updatePosition(const Duration(seconds: 1));
      await settle();
      expect(observations, hasLength(1), reason: 'a tick inside the ad carries no actions');
      expect(observations.single.actions, isEmpty);

      observations.clear();
      fake.updatePosition(const Duration(seconds: 16));
      await settle();
      // The open resets the handle to zero, and those echoes are extra
      // observations — what they must NOT do is read as a crossing back
      // into the pre-roll and re-open the ad.
      final crossings = observations.where((o) => o.actions.whereType<OpenClip>().isNotEmpty).toList();
      expect(crossings, hasLength(1), reason: 'exactly one crossing: into the program');
      expect(fake.openedSources.last.uri.toString(), contains('p.mp4'));
      expect(fake.seeks, contains(const Duration(seconds: 1)), reason: 'the resume point is program time 1s');
    });

    test('the skip flag arms once the ad passes its skip-after', () async {
      final (kernel, handle, fake) = await rig();
      addTearDown(kernel.dispose);

      final playback = ScheduledPlayback(
        handle: handle,
        schedule: PlaybackSchedule.of(
          program: content('https://e.com/p.mp4', 100),
          breaks: [
            pod(const PreRoll(), [ad('https://e.com/a1.mp4', 15, skipAfter: const Duration(seconds: 5))]),
          ],
        ),
      );
      addTearDown(playback.dispose);

      final observations = <ScheduleObservation>[];
      final subscription = playback.observationStream.listen(observations.add);
      addTearDown(subscription.cancel);

      await playback.start();
      await settle();
      observations.clear();

      fake.updatePosition(const Duration(seconds: 6));
      await settle();

      expect(observations, isNotEmpty);
      expect(observations.last.skipAvailable, isTrue, reason: '6s into a skip-after-5s ad, skipping is on the table');
    });

    test('the combined clock maps a program position onto the timeline', () async {
      final (kernel, handle, fake) = await rig();
      addTearDown(kernel.dispose);

      final playback = ScheduledPlayback(
        handle: handle,
        schedule: PlaybackSchedule.of(
          program: content('https://e.com/p.mp4', 100),
          breaks: [
            pod(const PreRoll(), [ad('https://e.com/a1.mp4', 15)]),
          ],
        ),
      );
      addTearDown(playback.dispose);

      final observations = <ScheduleObservation>[];
      final subscription = playback.observationStream.listen(observations.add);
      addTearDown(subscription.cancel);

      await playback.start();
      await settle();
      // Still on the ad (combined start 0): the local time is the combined time.
      expect(playback.combinedTimeFor(const Duration(seconds: 5)), const Duration(seconds: 5));

      fake.updatePosition(const Duration(seconds: 20));
      await settle();
      // Opened segment is now the content slice: program 20s sits at combined 35s.
      expect(playback.combinedTimeFor(const Duration(seconds: 20)), const Duration(seconds: 35));
    });

    test('seekCombined clamps and lands on the segment it finds', () async {
      final (kernel, handle, fake) = await rig();
      addTearDown(kernel.dispose);

      final playback = ScheduledPlayback(
        handle: handle,
        schedule: PlaybackSchedule.of(program: content('https://e.com/p.mp4', 100)),
      );
      addTearDown(playback.dispose);

      await playback.start();
      await settle();
      final openedAfterStart = fake.openedSources.length;

      await playback.seekCombined(const Duration(seconds: 30));
      await settle();
      expect(fake.seeks, contains(const Duration(seconds: 30)));
      expect(fake.openedSources.length, openedAfterStart, reason: 'the same segment does not re-open');

      await playback.seekCombined(const Duration(seconds: -5));
      await settle();
      expect(fake.seeks, contains(Duration.zero), reason: 'a negative scrub clamps to the head');

      await playback.seekCombined(const Duration(seconds: 500));
      await settle();
      expect(fake.seeks, contains(const Duration(seconds: 100)), reason: 'a runaway scrub clamps to the tail');
    });

    test('seekCombined across a boundary re-opens the other clip', () async {
      final (kernel, handle, fake) = await rig();
      addTearDown(kernel.dispose);

      final playback = ScheduledPlayback(
        handle: handle,
        schedule: PlaybackSchedule.of(
          program: content('https://e.com/p.mp4', 100),
          breaks: [
            pod(const PreRoll(), [ad('https://e.com/a1.mp4', 15)]),
          ],
        ),
      );
      addTearDown(playback.dispose);

      await playback.start();
      await settle();

      await playback.seekCombined(const Duration(seconds: 50));
      await settle();

      expect(fake.openedSources.last.uri.toString(), contains('p.mp4'));
      expect(
        fake.seeks,
        contains(const Duration(seconds: 35)),
        reason: 'combined 50s is program 35s after the 15s pre-roll',
      );
    });

    test('dispose stops the machine and refuses new work', () async {
      final (kernel, handle, _) = await rig();
      addTearDown(kernel.dispose);

      final playback = ScheduledPlayback(
        handle: handle,
        schedule: PlaybackSchedule.of(program: content('https://e.com/p.mp4', 100)),
      );

      await playback.dispose();
      await playback.dispose();

      // A late listener gets the closed stream's done — silence, no events.
      final latecomer = <ScheduleObservation>[];
      final closed = Completer<void>();
      playback.observationStream.listen(latecomer.add, onDone: closed.complete);
      await closed.future;
      expect(latecomer, isEmpty);

      expect(playback.start, throwsStateError);
      expect(() => playback.seekCombined(Duration.zero), throwsStateError);
    });
  });
}
