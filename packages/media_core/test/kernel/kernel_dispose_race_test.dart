import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/media_core.dart';
import 'package:media_core/testing.dart';

final class _Factory implements PlayerAdapterFactory {
  _Factory(this.adapter);

  final FakePlayerAdapter adapter;

  @override
  PlayerAdapter create(String id) => adapter;

  @override
  bool supports(String id) => true;
}

void main() {
  test('a handle initialized after kernel disposal is disposed instead of registered', () async {
    final initializing = Completer<void>();
    final initializeGate = Completer<void>();
    final adapter = FakePlayerAdapter()
      ..gate = (call) {
        if (call != 'initialize') return Future<void>.value();
        if (!initializing.isCompleted) initializing.complete();
        return initializeGate.future;
      };
    final kernel = PlayerKernel()
      ..registerBackend(
        PlayerAdapterRegistration(
          id: 'fake',
          factory: _Factory(adapter),
          capabilities: FakePlayerAdapterBehavior.defaultCapabilities,
        ),
      );

    final creating = kernel.create();
    await initializing.future;
    await kernel.dispose();
    initializeGate.complete();

    await expectLater(creating, throwsA(isA<StateError>()));
    expect(adapter.calls, contains('dispose'));
    expect(kernel.handles, isEmpty);
    await expectLater(kernel.create(), throwsA(isA<StateError>()));
  });
}
