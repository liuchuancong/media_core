import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/adapter/select/player_adapter_factory.dart';
import 'package:media_core/src/adapter/select/player_adapter_registry.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/kernel/handle/player_handle.dart';
import 'package:media_core/src/kernel/handle/player_handle_snapshot.dart';
import 'package:media_core/src/kernel/kernel_options.dart';
import 'package:media_core/src/kernel/player_kernel.dart';
import 'package:media_core/src/models/source/player_source.dart';
import 'package:media_core/src/testing/fake/fake_player_adapter.dart';

/// The handle snapshot: one demand-built aggregate with no cache and no
/// history. The pins cover what a debug overlay would read off it —
/// identity, convenience getters, the flat map and the never-equal
/// property its own timestamp imposes.
Future<(PlayerKernel, PlayerHandle)> rig() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final kernel = PlayerKernel(options: const KernelOptions(pauseWhenBackgrounded: false))
    ..registerBackend(
      PlayerAdapterRegistration(
        id: 'fake',
        factory: DefaultPlayerAdapterFactory()
          ..register(
            'fake',
            () => FakePlayerAdapter(behavior: const FakePlayerAdapterBehavior(openWidth: 1920, openHeight: 1080)),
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

void main() {
  group('PlayerHandleSnapshot', () {
    test('the aggregate answers who, what and where', () async {
      final (kernel, handle) = await rig();
      addTearDown(kernel.dispose);
      await handle.play();
      await pumpEventQueue();

      final snapshot = handle.combinedSnapshot;

      expect(snapshot.playerId, handle.id);
      expect(snapshot.sessionId, isNotNull);
      expect(snapshot.generationId, isNotNull);
      expect(snapshot.backendId, 'fake');
      expect(snapshot.source, handle.source);
      expect(snapshot.disposed, isFalse);
    });

    test('the convenience getters read the sub-snapshots', () async {
      final (kernel, handle) = await rig();
      addTearDown(kernel.dispose);
      await handle.play();
      await pumpEventQueue();

      final snapshot = handle.combinedSnapshot;

      expect(snapshot.isPlaying, isTrue);
      expect(snapshot.isBuffering, isFalse);
      // The fake backend announced video but no display, and the getter
      // wants BOTH — a lone video answer is not "geometry is readable".
      expect(snapshot.hasGeometry, isFalse);
      expect(
        snapshot.aspectRatio,
        closeTo(1920 / 1080, 1e-9),
        reason: 'the video ratio answers even without a display',
      );
      expect(snapshot.isPortrait, isFalse);
    });

    test('toMap flattens every module and stamps the time', () async {
      final (kernel, handle) = await rig();
      addTearDown(kernel.dispose);

      final snapshot = handle.combinedSnapshot;
      final map = snapshot.toMap();

      expect(map['playerId'], handle.id.value);
      expect(map['backendId'], 'fake');
      expect(map['source'], 'https://example.com/seed.flv');
      expect(map['disposed'], isFalse);
      expect(map['session'], isNotEmpty);
      expect(map['playback'], isNotEmpty);
      expect(map['geometry'], isNotEmpty);
      expect(map['lifecycle'], isNotEmpty);
      expect(map['recovery'], isNotEmpty);
      expect(DateTime.parse(map['timestamp']! as String), snapshot.timestamp);
    });

    test('a rebuilt copy equals the original; a moved stamp does not', () async {
      final (kernel, handle) = await rig();
      addTearDown(kernel.dispose);

      final base = handle.combinedSnapshot;
      PlayerHandleSnapshot rebuild({required bool disposed, required DateTime timestamp}) => PlayerHandleSnapshot(
        playerId: base.playerId,
        sessionId: base.sessionId,
        generationId: base.generationId,
        backendId: base.backendId,
        source: base.source,
        session: base.session,
        playback: base.playback,
        geometry: base.geometry,
        lifecycle: base.lifecycle,
        recovery: base.recovery,
        disposed: disposed,
        timestamp: timestamp,
      );

      expect(rebuild(disposed: base.disposed, timestamp: base.timestamp), base);
      expect(rebuild(disposed: true, timestamp: base.timestamp), isNot(base), reason: 'disposed rides in the props');
      expect(
        rebuild(disposed: base.disposed, timestamp: base.timestamp.add(const Duration(days: 1))),
        isNot(base),
        reason: 'the stamp rides in the props — equality is per-instant, never per-shape',
      );
    });

    test('the diagnostic toString names the player and the backend', () async {
      final (kernel, handle) = await rig();
      addTearDown(kernel.dispose);

      final text = handle.combinedSnapshot.toString();

      expect(text, startsWith('PlayerHandleSnapshot('));
      expect(text, contains('fake'));
      expect(text, contains(handle.id.value));
    });
  });
}
