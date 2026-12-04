import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/adapter/select/player_adapter_registry.dart';
import 'package:media_core/src/adapter/state/player_adapter_event.dart';
import 'package:media_core/src/error/player_error_code.dart';
import 'package:media_core/src/event/player_event_bus.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/kernel/handle/player_handle.dart';
import 'package:media_core/src/kernel/kernel_options.dart';
import 'package:media_core/src/models/error/player_error.dart';
import 'package:media_core/src/models/source/player_source.dart';
import 'package:media_core/src/testing/factory/test_player_factory.dart';
import 'package:media_core/src/testing/fake/fake_player_adapter.dart';

/// A handle over one fake engine, the same rig the ordering tests use.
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

Future<void> _opened(({PlayerHandle handle, FakePlayerAdapter fake}) rig) async {
  await rig.handle.initialize();

  final source = PlayerSource.of(id: SourceId('s1'), uri: Uri.parse('https://example.com/a.flv'));

  await rig.handle.open(source);
}

void main() {
  group('a track-attach failure is host-owned', () {
    test('the error reaches the host and the ladder never reopens', () async {
      final rig = _setup();
      addTearDown(rig.handle.dispose);

      await _opened(rig);

      final hostErrors = <String>[];
      final errors = rig.handle.adapterEvents.listen((event) {
        if (event is PlayerAdapterErrorEvent) hostErrors.add(event.message);
      });

      rig.fake.emitError(
        'The external audio track did not become playable',
        error: PlayerError.of(
          code: PlayerErrorCode.trackAttachFailed,
          message: 'The external audio track did not become playable',
        ),
      );

      // The ladder's first rung (a same-backend reopen) runs without delay;
      // anything still absent after a settle is absent by decision.
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(hostErrors, isNotEmpty, reason: 'the host still sees the error it owns the recovery for');
      expect(rig.fake.openedSources, hasLength(1), reason: 'no recovery reopen of the same source');
      await errors.cancel();
    });

    test('a plain playback failure still enters recovery and reopens', () async {
      final rig = _setup();
      addTearDown(rig.handle.dispose);

      await _opened(rig);

      rig.fake.emitError(
        'the stream died mid-play',
        error: PlayerError.of(code: PlayerErrorCode.playbackFailed, message: 'the stream died mid-play'),
      );

      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(rig.fake.openedSources.length, greaterThan(1), reason: 'recovery still answers ordinary failures');
    });
  });
}
