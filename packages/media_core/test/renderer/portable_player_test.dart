import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/adapter/select/player_adapter_factory.dart';
import 'package:media_core/src/adapter/select/player_adapter_registry.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/kernel/handle/player_handle.dart';
import 'package:media_core/src/kernel/kernel_options.dart';
import 'package:media_core/src/kernel/player_kernel.dart';
import 'package:media_core/src/models/source/player_source.dart';
import 'package:media_core/src/renderer/surface/portable_player.dart';
import 'package:media_core/src/testing/fake/fake_player_adapter.dart';

/// The handover registry: the small window's lookup over the kernel. The
/// pins cover the documented distinction — "found nothing" (null) versus
/// "found a disposed player" (a wrapper whose handle hatch is closed).
Future<(PlayerKernel, PlayerHandle)> rig() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final kernel = PlayerKernel(options: const KernelOptions(pauseWhenBackgrounded: false))
    ..registerBackend(
      PlayerAdapterRegistration(
        id: 'fake',
        factory: DefaultPlayerAdapterFactory()
          ..register(
            'fake',
            () => FakePlayerAdapter(behavior: const FakePlayerAdapterBehavior(openWidth: 1280, openHeight: 720)),
          ),
        capabilities: const FakePlayerAdapterBehavior().capabilities,
      ),
    );

  final handle = await kernel.create(
    source: PlayerSource.of(id: SourceId('seed'), uri: Uri.parse('https://example.com/seed.flv')),
  );
  await pumpEventQueue();

  return (kernel, handle);
}

/// A host-owned player: not the kernel's, so its handle hatch stays shut
/// and only the host knows how to render it.
class _HostOwnedPlayer implements PortablePlayer {
  @override
  PlayerId get id => PlayerId('host-1');

  @override
  bool get isDisposed => false;

  @override
  int get videoWidth => 640;

  @override
  int get videoHeight => 360;

  @override
  PlayerHandle? get handle => null;
}

void main() {
  group('KernelPortablePlayerRegistry', () {
    test('a lookup that finds nothing answers null, not a wrapper', () async {
      final (kernel, _) = await rig();
      addTearDown(kernel.dispose);

      final registry = KernelPortablePlayerRegistry(kernel);

      expect(registry.find(PlayerId('never-created')), isNull);
    });

    test('the wrapper carries the handle and its geometry', () async {
      final (kernel, handle) = await rig();
      addTearDown(kernel.dispose);

      final player = KernelPortablePlayerRegistry(kernel).find(handle.id)!;

      expect(player.id, handle.id);
      expect(player.isDisposed, isFalse);
      expect(identical(player.handle, handle), isTrue, reason: 'the handover is free: the same player, not a copy');
      expect(player.videoWidth, 1280);
      expect(player.videoHeight, 720);
    });

    test('a disposed player is still found, but its hatch is closed', () async {
      final (kernel, handle) = await rig();
      addTearDown(kernel.dispose);

      await handle.dispose();

      final player = KernelPortablePlayerRegistry(kernel).find(handle.id)!;
      expect(player.isDisposed, isTrue);
      expect(player.handle, isNull, reason: '"found a disposed player" and "found nothing" are different bugs');
    });

    test('a host-owned player is representable without a handle', () {
      final host = _HostOwnedPlayer();

      expect(host.handle, isNull, reason: 'the host supplies its own surface builder');
      expect(host.videoWidth, 640);
    });
  });
}
