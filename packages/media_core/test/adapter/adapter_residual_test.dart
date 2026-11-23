import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/adapter/contract/player_audio_device.dart';
import 'package:media_core/src/adapter/select/player_adapter_factory.dart';
import 'package:media_core/src/adapter/state/player_adapter_exception.dart';
import 'package:media_core/src/error/player_error_code.dart';
import 'package:media_core/src/models/error/library.dart';

/// The adapter layer's small residuals: the open exception's normalized
/// passenger, the audio device entry's engine-owned shape, and the default
/// factory's registry behaviour.
void main() {
  group('PlayerAdapterOpenException', () {
    test('the exception carries the normalized error and says so', () {
      final error = PlayerError.of(code: PlayerErrorCode.backendOpenFailed, message: 'the door stuck');
      final exception = PlayerAdapterOpenException(error);

      expect(exception.error, same(error));
      expect(exception.toString(), contains('PlayerAdapterOpenException'));
      expect(exception.toString(), contains('the door stuck'));
    });

    test('the diagnostic message rides into the toString', () {
      final error = PlayerError.of(code: PlayerErrorCode.backendOpenFailed, message: 'no room');
      final exception = PlayerAdapterOpenException(error);

      expect(exception.toString(), contains(error.diagnosticMessage));
    });
  });

  group('PlayerAudioDevice', () {
    test('a device entry answers its three fields', () {
      const device = PlayerAudioDevice(name: 'auto', description: 'Engine default', selected: true);

      expect(device.name, 'auto');
      expect(device.description, 'Engine default');
      expect(device.selected, isTrue);
    });

    test('same-shaped entries carry no value equality; consts canonicalize', () {
      // Selection is an engine option identified by `name`; the list is
      // the engine's own answer, so a settings surface keys on `name`.
      // The class defines no `==` of its own — but two const instances
      // with the same fields are canonicalized to one object by Dart.
      const a = PlayerAudioDevice(name: 'speakers', description: 'Speakers', selected: false);
      const b = PlayerAudioDevice(name: 'speakers', description: 'Speakers', selected: false);
      // A runtime argument keeps this twin out of const canonicalization,
      // so the comparisons below exercise plain identity, not Dart's
      // compile-time instance merging.
      final runtime = PlayerAudioDevice(name: 'speakers', description: 'Speakers', selected: b.selected);

      expect(identical(a, b), isTrue, reason: 'const canonicalization, not value equality');
      expect(identical(a, runtime), isFalse);
      expect(a == runtime, isFalse, reason: 'identity equality only');
    });
  });

  group('DefaultPlayerAdapterFactory', () {
    test('a registered creator answers create and supports', () {
      final factory = DefaultPlayerAdapterFactory();

      expect(factory.supports('missing'), isFalse);
      expect(factory.count, 0);

      factory.register('thing', () => throw UnimplementedError('never built in this pin'));
      expect(factory.count, 1);
      expect(factory.supports('thing'), isTrue);
    });

    test('creating through an unknown id is a StateError that names it', () {
      final factory = DefaultPlayerAdapterFactory();

      expect(() => factory.create('ghost'), throwsStateError);
      expect(() => factory.create('ghost'), throwsA(predicate((e) => e.toString().contains('ghost'))));
    });

    test('unregister and clear retire their creators', () {
      final factory = DefaultPlayerAdapterFactory()
        ..register('one', () => throw UnimplementedError())
        ..register('two', () => throw UnimplementedError());
      expect(factory.count, 2);

      factory.unregister('one');
      expect(factory.supports('one'), isFalse);
      expect(factory.count, 1);

      factory.clear();
      expect(factory.count, 0);
      expect(factory.supports('two'), isFalse);
    });
  });
}
