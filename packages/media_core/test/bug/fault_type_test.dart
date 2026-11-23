import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/bug/fault_type.dart';

void main() {
  group('FaultType custom types', () {
    test('a custom type trims its value and drops a blank name', () {
      final type = FaultType.custom('  engine_stall  ', name: '  ');

      expect(type.value, 'engine_stall');
      expect(type.name, isNull);
      expect(type.isCustom, isTrue);
      expect(type.isBuiltIn, isFalse);
    });

    test('a custom type keeps a real name', () {
      final type = FaultType.custom('engine_stall', name: ' Engine Stall ');

      expect(type.name, 'Engine Stall');
    });

    test('a blank custom value is rejected before it can exist', () {
      expect(() => FaultType.custom('   '), throwsArgumentError);
    });

    test('a custom type refuses to shadow a built-in value', () {
      expect(() => FaultType.custom('delay'), throwsArgumentError);
      expect(() => FaultType.custom('  chaos  '), throwsArgumentError);
    });
  });

  group('FaultType lookup', () {
    test('every built-in type resolves back to itself by value', () {
      for (final type in FaultType.builtIns) {
        expect(FaultType.fromValue(type.value), type, reason: '${type.value} must round-trip');
        expect(type.isBuiltIn, isTrue);
      }
    });

    test('an unknown value becomes a custom type', () {
      final type = FaultType.fromValue('  engine_stall  ');

      expect(type.value, 'engine_stall');
      expect(type.isCustom, isTrue);
    });

    test('a blank value has no type at all', () {
      expect(() => FaultType.fromValue(' '), throwsArgumentError);
      expect(FaultType.tryParse(null), isNull);
      expect(FaultType.tryParse('   '), isNull);
    });

    test('tryParse turns any real value into a type', () {
      expect(FaultType.tryParse('chaos'), FaultType.chaos);
      expect(FaultType.tryParse('engine_stall')?.value, 'engine_stall');
    });

    test('isValid only asks for non-blank text', () {
      expect(FaultType.isValid('delay'), isTrue);
      expect(FaultType.isValid('  '), isFalse);
    });

    test('isBuiltInValue trims before answering', () {
      expect(FaultType.isBuiltInValue('  chaos '), isTrue);
      expect(FaultType.isBuiltInValue('engine_stall'), isFalse);
    });

    test('builtIn answers the built-in instance or refuses', () {
      expect(FaultType.builtIn('timeout'), FaultType.timeout);
      expect(() => FaultType.builtIn('engine_stall'), throwsArgumentError);
    });

    test('fromJson accepts strings and rejects everything else', () {
      expect(FaultType.fromJson('delay'), FaultType.delay);
      expect(() => FaultType.fromJson(7), throwsFormatException);
    });
  });

  group('FaultType value semantics', () {
    test('types with the same value are equal whatever their name', () {
      // Equality is documented as value-based; the optional display name
      // must not split two types apart.
      final plain = FaultType.custom('engine_stall');
      final named = FaultType.custom('engine_stall', name: 'Engine Stall');

      expect(named, plain);
      expect(named.hashCode, plain.hashCode);
      expect(named.isSameAs(plain), isTrue);
      expect(named.isDifferentFrom(FaultType.delay), isTrue);
      expect(named.compareTo(plain), isZero);
    });

    test('types order themselves by their stable value', () {
      expect(FaultType.chaos.compareTo(FaultType.delay), isNegative);
      expect(FaultType.delay.compareTo(FaultType.delay), isZero);
    });

    test('copyWith adopts a built-in value on purpose', () {
      final custom = FaultType.custom('engine_stall');

      final adopted = custom.copyWith(value: 'delay');

      expect(adopted, FaultType.delay);
      expect(adopted.isBuiltIn, isTrue);
    });

    test('copyWith keeps the name for custom results', () {
      final named = FaultType.custom('engine_stall', name: 'Engine Stall');

      final renamed = named.copyWith(name: 'Stall');

      expect(renamed.value, 'engine_stall');
      expect(renamed.name, 'Stall');
      expect(renamed, named); // same value, equality ignores the name
    });

    test('copyWith rejects a blank value', () {
      expect(() => FaultType.delay.copyWith(value: '  '), throwsArgumentError);
    });

    test('serialization round-trips through value and json', () {
      expect(FaultType.delay.rawValue, 'delay');
      expect(FaultType.delay.toValue, 'delay');
      expect(FaultType.delay.toJson(), 'delay');
      expect(FaultType.fromValue(FaultType.networkTimeout.toJson()), FaultType.networkTimeout);
    });

    test('toString prefers the name when there is one', () {
      expect(FaultType.delay.toString(), 'delay(Delay)'); // built-ins carry a name
      expect(FaultType.custom('engine_stall').toString(), 'engine_stall');
      expect(FaultType.custom('engine_stall', name: 'Stall').toString(), 'engine_stall(Stall)');
    });
  });

  group('FaultType family flags', () {
    test('single-type predicates answer only for their own row', () {
      expect(FaultType.delay.isDelay, isTrue);
      expect(FaultType.timeout.isTimeout, isTrue);
      expect(FaultType.unknown.isUnknown, isTrue);
      expect(FaultType.cancellation.isCancellation, isTrue);
      expect(FaultType.exception.isException, isTrue);
      expect(FaultType.random.isRandom, isTrue);
      expect(FaultType.chaos.isChaos, isTrue);
      expect(FaultType.memoryPressure.isMemoryPressure, isTrue);
      expect(FaultType.authenticationFailure.isAuthenticationRelated, isTrue);
      expect(FaultType.decoderFailure.isDecoderRelated, isTrue);
      expect(FaultType.demuxerFailure.isDemuxerRelated, isTrue);
      expect(FaultType.mediaCorruption.isMediaRelated, isTrue);
      expect(FaultType.audioFailure.isAudioRelated, isTrue);
      expect(FaultType.recordingFailure.isRecordingRelated, isTrue);
      expect(FaultType.delay.isTimeout, isFalse);
    });

    test('the network family covers availability, timeout and connection', () {
      expect(FaultType.networkUnavailable.isNetworkRelated, isTrue);
      expect(FaultType.networkTimeout.isNetworkRelated, isTrue);
      expect(FaultType.connectionFailure.isNetworkRelated, isTrue);
      expect(FaultType.sourceFailure.isNetworkRelated, isFalse);
    });

    test('playback folds backend, decoder, demuxer, media and stop together', () {
      expect(FaultType.backendFailure.isPlaybackRelated, isTrue);
      expect(FaultType.decoderFailure.isPlaybackRelated, isTrue);
      expect(FaultType.demuxerFailure.isPlaybackRelated, isTrue);
      expect(FaultType.mediaCorruption.isPlaybackRelated, isTrue);
      expect(FaultType.unexpectedStop.isPlaybackRelated, isTrue);
      expect(FaultType.rendererFailure.isPlaybackRelated, isFalse);
    });

    test('renderer covers geometry, resource covers memory', () {
      expect(FaultType.rendererFailure.isRendererRelated, isTrue);
      expect(FaultType.geometryFailure.isRendererRelated, isTrue);
      expect(FaultType.resourceExhaustion.isResourceRelated, isTrue);
      expect(FaultType.memoryPressure.isResourceRelated, isTrue);
      expect(FaultType.audioFailure.isResourceRelated, isFalse);
    });

    test('deterministic means neither random nor chaos', () {
      expect(FaultType.delay.isDeterministic, isTrue);
      expect(FaultType.random.isDeterministic, isFalse);
      expect(FaultType.chaos.isDeterministic, isFalse);
      expect(FaultType.custom('engine_stall').isDeterministic, isTrue);
    });

    test('the disruptive set lists the damaging families', () {
      expect(FaultType.cancellation.isDisruptive, isTrue);
      expect(FaultType.exception.isDisruptive, isTrue);
      expect(FaultType.backendFailure.isDisruptive, isTrue);
      expect(FaultType.unexpectedStop.isDisruptive, isTrue);
      expect(FaultType.rendererFailure.isDisruptive, isTrue);
      expect(FaultType.memoryPressure.isDisruptive, isTrue);
      expect(FaultType.delay.isDisruptive, isFalse);
      expect(FaultType.timeout.isDisruptive, isFalse);
      expect(FaultType.networkTimeout.isDisruptive, isFalse);
    });

    test('the stress set folds resource pressure and network starvation', () {
      expect(FaultType.resourceExhaustion.isStress, isTrue);
      expect(FaultType.memoryPressure.isStress, isTrue);
      expect(FaultType.networkUnavailable.isStress, isTrue);
      expect(FaultType.networkTimeout.isStress, isTrue);
      expect(FaultType.connectionFailure.isStress, isTrue);
      expect(FaultType.delay.isStress, isFalse);
    });
  });
}
