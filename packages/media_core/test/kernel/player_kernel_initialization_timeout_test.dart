import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/media_core.dart';
import 'package:media_core/testing.dart';

final class _Factory implements PlayerAdapterFactory {
  _Factory(this.adapters);

  final List<FakePlayerAdapter> adapters;
  int _created = 0;

  @override
  PlayerAdapter create(String id) => adapters[_created++];

  @override
  bool supports(String id) => true;
}

void main() {
  test('a hung initialize times out without blocking the kernel or leaking its late handle', () async {
    final initializeGate = Completer<void>();
    final initializing = Completer<void>();
    final hung = FakePlayerAdapter(id: 'hung')
      ..gate = (call) {
        if (call != 'initialize') return Future<void>.value();
        if (!initializing.isCompleted) initializing.complete();
        return initializeGate.future;
      };
    final healthy = FakePlayerAdapter(id: 'healthy');
    final kernel = PlayerKernel()
      ..registerBackend(
        PlayerAdapterRegistration(
          id: 'fake',
          factory: _Factory([hung, healthy]),
          capabilities: FakePlayerAdapterBehavior.defaultCapabilities,
        ),
      );
    addTearDown(kernel.dispose);

    final creating = kernel.create();
    await initializing.future;
    await expectLater(
      creating,
      throwsA(
        isA<TimeoutException>().having((error) => error.duration, 'duration', PlayerConstants.initializationTimeout),
      ),
    );

    expect(kernel.handles, isEmpty);
    expect(hung.calls, isNot(contains('dispose')));

    final handle = await kernel.create();
    expect(kernel.handles, [same(handle)]);

    initializeGate.complete();
    for (var i = 0; i < 4; i++) {
      await pumpEventQueue();
    }

    expect(hung.calls, contains('dispose'));
    expect(kernel.handles, [same(handle)]);

    await kernel.release(handle.id);
    expect(kernel.handles, isEmpty);
  }, timeout: const Timeout(Duration(seconds: 25)));
}
