import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/adapter/select/player_adapter_registry.dart';
import 'package:media_core/src/event/player_event_bus.dart';
import 'package:media_core/src/kernel/handle/player_handle.dart';
import 'package:media_core/src/kernel/kernel_options.dart';
import 'package:media_core/src/models/source/media_track.dart';
import 'package:media_core/src/models/source/media_track_type.dart';
import 'package:media_core/src/source/model/media_source.dart';
import 'package:media_core/src/testing/factory/test_player_factory.dart';
import 'package:media_core/src/testing/fake/fake_player_adapter.dart';
import 'package:media_core/src/visibility/player_visibility_binding.dart';
import 'package:media_core/src/visibility/visibility_controller.dart';

({PlayerHandle handle, FakePlayerAdapter fake}) _setup() {
  final fake = FakePlayerAdapter(id: 'fake-1');
  final handle = PlayerHandle(
    player: TestPlayerFactory.player(1),
    adapter: fake,
    registration: PlayerAdapterRegistration(
      id: 'fake',
      factory: TestPlayerFactory.fakeAdapterFactory(),
      capabilities: const FakePlayerAdapterBehavior().capabilities,
    ),
    adapterContext: TestPlayerFactory.context(),
    eventBus: PlayerEventBus(),
    options: const KernelOptions(),
  );

  return (handle: handle, fake: fake);
}

/// The binding drives the handle with fire-and-forget commands; give the
/// pause/play chain enough turns to land before asserting on it.
Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

Future<void> _openPlaying(({PlayerHandle handle, FakePlayerAdapter fake}) rig) async {
  await rig.handle.initialize();

  final source = ProgressiveMediaSource(
    track: MediaTrack.of(uri: Uri.parse('https://example.com/a.flv'), kind: MediaTrackType.video),
  );

  await rig.handle.openMedia(source, autoPlay: true);
}

/// A controller is born hidden; nobody scrolls a playing player off screen
/// without first having had it on screen.
Future<(VisibilityController, PlayerVisibilityBinding)> _boundOnScreen(PlayerHandle handle) async {
  final visibility = VisibilityController();
  final binding = PlayerVisibilityBinding(handle, visibility);

  visibility
    ..update(0.9)
    ..setViewport(value: true);
  await _settle();

  return (visibility, binding);
}

void main() {
  test('a player that scrolls off screen is paused, and back on screen is resumed', () async {
    final rig = _setup();
    await _openPlaying(rig);
    expect(rig.handle.isPlaying, isTrue);

    final (visibility, binding) = await _boundOnScreen(rig.handle);
    addTearDown(visibility.dispose);
    addTearDown(binding.dispose);

    visibility.update(0); // scrolled away
    await _settle();

    expect(rig.handle.isPlaying, isFalse);
    expect(binding.pausedByInvisibility, isTrue);

    visibility.update(0.9); // scrolled back
    await _settle();

    expect(rig.handle.isPlaying, isTrue);
    expect(binding.pausedByInvisibility, isFalse);
  });

  test('a pause the viewer made before hiding is never undone by scrolling back', () async {
    final rig = _setup();
    await rig.handle.initialize();

    final source = ProgressiveMediaSource(
      track: MediaTrack.of(uri: Uri.parse('https://example.com/a.flv'), kind: MediaTrackType.video),
    );

    // The viewer paused it themselves: nothing is playing when the page hides.
    await rig.handle.openMedia(source, autoPlay: false);
    expect(rig.handle.isPlaying, isFalse);

    final (visibility, binding) = await _boundOnScreen(rig.handle);
    addTearDown(visibility.dispose);
    addTearDown(binding.dispose);

    visibility.update(0);
    await _settle();

    expect(binding.pausedByInvisibility, isFalse); // the binding did not pause it

    visibility.update(0.9);
    await _settle();

    expect(rig.handle.isPlaying, isFalse); // and it does not start playing either
    expect(rig.fake.calls.where((call) => call == 'play'), isEmpty);
    expect(rig.fake.calls.where((call) => call == 'pause'), isEmpty);
  });

  test('an occluded player pauses, and uncovered it resumes', () async {
    final rig = _setup();
    await _openPlaying(rig);

    final (visibility, binding) = await _boundOnScreen(rig.handle);
    addTearDown(visibility.dispose);
    addTearDown(binding.dispose);

    visibility.setOccluded(value: true); // covered: the changed event reads a covered state
    await _settle();

    expect(rig.handle.isPlaying, isFalse);

    visibility.setOccluded(value: false); // uncovered: on screen, playing ratio, in viewport
    await _settle();

    expect(rig.handle.isPlaying, isTrue);
    expect(binding.pausedByInvisibility, isFalse);
  });

  test('after the binding is disposed, visibility no longer drives playback', () async {
    final rig = _setup();
    await _openPlaying(rig);

    final (visibility, binding) = await _boundOnScreen(rig.handle);
    addTearDown(visibility.dispose);

    await binding.dispose();

    visibility.setOccluded(value: true);
    await _settle();

    expect(rig.handle.isPlaying, isTrue); // the player kept its own life
    expect(binding.pausedByInvisibility, isFalse);
  });
}
