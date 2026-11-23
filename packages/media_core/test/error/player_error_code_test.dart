import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/error/player_error_code.dart';

void main() {
  group('PlayerErrorCode custom codes', () {
    test('a custom code trims its value and wears it as its name', () {
      final code = PlayerErrorCode.custom('  engine_release_pending  ');

      expect(code.value, 'engine_release_pending');
      expect(code.name, 'engine_release_pending');
      expect(code.isCustom, isTrue);
      expect(code.isBuiltIn, isFalse);
    });

    test('a blank custom value is rejected before it can exist', () {
      expect(() => PlayerErrorCode.custom('   '), throwsArgumentError);
      expect(() => PlayerErrorCode.custom(''), throwsArgumentError);
    });

    test('a custom code refuses to shadow a built-in value', () {
      // isBuiltIn classifies by value, so a shadowing custom code would
      // silently report itself as built-in and break the custom() contract.
      expect(() => PlayerErrorCode.custom('NETWORK_ERROR'), throwsArgumentError);
    });

    test('a custom code stays custom through copyWith', () {
      final code = PlayerErrorCode.custom('engine_release_pending');

      final renamed = code.copyWith(name: 'engine release pending');

      expect(renamed.value, 'engine_release_pending');
      expect(renamed.name, 'engine release pending');
      expect(renamed.isCustom, isTrue);
    });
  });

  group('PlayerErrorCode lookup', () {
    test('every built-in code resolves back to itself by value', () {
      for (final code in PlayerErrorCode.values) {
        expect(PlayerErrorCode.fromValue(code.value), code, reason: '${code.value} must round-trip');
        expect(code.isBuiltIn, isTrue);
      }
    });

    test('an unknown value falls back to the unknown code', () {
      expect(PlayerErrorCode.fromValue('NOT_A_REAL_CODE'), PlayerErrorCode.unknown);
      expect(PlayerErrorCode.fromValue('  NETWORK_ERROR  '), PlayerErrorCode.network);
    });

    test('parse is an alias of fromValue', () {
      expect(PlayerErrorCode.parse('HTTP_ERROR'), PlayerErrorCode.httpError);
      expect(PlayerErrorCode.parse('nonsense'), PlayerErrorCode.unknown);
    });

    test('tryFromValue answers null for strangers instead of guessing', () {
      expect(PlayerErrorCode.tryFromValue('NETWORK_ERROR'), PlayerErrorCode.network);
      expect(PlayerErrorCode.tryFromValue('nonsense'), isNull);
    });

    test('fromJson accepts strings and rejects everything else', () {
      expect(PlayerErrorCode.fromJson('TLS_ERROR'), PlayerErrorCode.tlsError);
      expect(() => PlayerErrorCode.fromJson(42), throwsFormatException);
      expect(() => PlayerErrorCode.fromJson(null), throwsFormatException);
    });

    test('toJson hands back the stable value', () {
      expect(PlayerErrorCode.network.toJson(), 'NETWORK_ERROR');
    });

    test('isBuiltInValue trims before answering', () {
      expect(PlayerErrorCode.isBuiltInValue('  LOCK_UNAVAILABLE '), isTrue);
      expect(PlayerErrorCode.isBuiltInValue('nope'), isFalse);
    });

    test('values answers an unmodifiable list', () {
      final values = PlayerErrorCode.values;
      expect(() => values.add(PlayerErrorCode.unknown), throwsUnsupportedError);
    });

    test('where filters the built-in family it is asked for', () {
      final cancellations = PlayerErrorCode.where((code) => code.isCancellation);

      expect(cancellations, [PlayerErrorCode.cancelled, PlayerErrorCode.staleGeneration, PlayerErrorCode.superseded]);
    });
  });

  group('PlayerErrorCode family flags', () {
    test('cancellation covers the three invalidation codes and nothing else', () {
      expect(PlayerErrorCode.cancelled.isCancellation, isTrue);
      expect(PlayerErrorCode.staleGeneration.isCancellation, isTrue);
      expect(PlayerErrorCode.superseded.isCancellation, isTrue);
      expect(PlayerErrorCode.disposed.isCancellation, isFalse);
      expect(PlayerErrorCode.network.isCancellation, isFalse);
    });

    test('the network family includes transport, HTTP, auth and TLS', () {
      expect(PlayerErrorCode.network.isNetworkRelated, isTrue);
      expect(PlayerErrorCode.networkTimeout.isNetworkRelated, isTrue);
      expect(PlayerErrorCode.httpError.isNetworkRelated, isTrue);
      expect(PlayerErrorCode.authenticationFailed.isNetworkRelated, isTrue);
      expect(PlayerErrorCode.authorizationFailed.isNetworkRelated, isTrue);
      expect(PlayerErrorCode.tlsError.isNetworkRelated, isTrue);
      expect(PlayerErrorCode.insufficientBandwidth.isNetworkRelated, isFalse);
    });

    test('the source family covers every source code', () {
      for (final code in PlayerErrorCode.where((code) => code.value.startsWith('SOURCE_'))) {
        expect(code.isSourceRelated, isTrue, reason: '${code.value} must be source-related');
      }

      expect(PlayerErrorCode.mediaCorrupted.isSourceRelated, isFalse);
    });

    test('adapter and backend answer together through both getters', () {
      expect(PlayerErrorCode.adapterDisposed.isAdapterOrBackendRelated, isTrue);
      expect(PlayerErrorCode.backendFatal.isAdapterOrBackendRelated, isTrue);
      expect(PlayerErrorCode.adapterDisposed.isBackendRelated, isTrue);
      expect(PlayerErrorCode.decoderError.isAdapterOrBackendRelated, isFalse);
    });

    test('playback, media pipeline, resource and presentation families hold their rows', () {
      expect(PlayerErrorCode.playbackInvalidState.isPlaybackRelated, isTrue);
      expect(PlayerErrorCode.invalidVolume.isPlaybackRelated, isTrue);
      expect(PlayerErrorCode.demuxerError.isMediaPipelineRelated, isTrue);
      expect(PlayerErrorCode.noPlayableStream.isMediaPipelineRelated, isTrue);
      expect(PlayerErrorCode.thermalPressure.isResourceRelated, isTrue);
      expect(PlayerErrorCode.insufficientBandwidth.isResourceRelated, isTrue);
      expect(PlayerErrorCode.geometryInvalid.isPresentationRelated, isTrue);
      expect(PlayerErrorCode.floatingFailed.isPresentationRelated, isTrue);
      expect(PlayerErrorCode.audioFocusFailed.isPresentationRelated, isFalse);
    });

    test('the recoverability hint marks network and spares caller mistakes', () {
      expect(PlayerErrorCode.networkConnectionFailed.isPotentiallyRecoverable, isTrue);
      expect(PlayerErrorCode.backendOpenFailed.isPotentiallyRecoverable, isTrue);
      expect(PlayerErrorCode.rendererSurfaceFailed.isPotentiallyRecoverable, isTrue);
      expect(PlayerErrorCode.invalidArgument.isPotentiallyRecoverable, isFalse);
      expect(PlayerErrorCode.codecUnsupported.isPotentiallyRecoverable, isFalse);
    });
  });

  group('PlayerErrorCode value semantics', () {
    test('codes with the same value are equal whatever their name', () {
      final plain = PlayerErrorCode.custom('engine_release_pending');
      final renamed = plain.copyWith(name: 'other');

      expect(renamed, plain);
      expect(renamed.hashCode, plain.hashCode);
      expect(renamed.isSameAs(plain), isTrue);
      expect(renamed.isDifferentFrom(PlayerErrorCode.network), isTrue);
    });

    test('codes order themselves by their stable value', () {
      expect(PlayerErrorCode.network.compareTo(PlayerErrorCode.tlsError), isNegative);
      expect(PlayerErrorCode.unknown.compareTo(PlayerErrorCode.unknown), isZero);
    });

    test('copyWith rejects blank results on either field', () {
      const code = PlayerErrorCode.network;

      expect(() => code.copyWith(value: '   '), throwsArgumentError);
      expect(() => code.copyWith(name: '  '), throwsArgumentError);
    });

    test('copyWith can adopt a built-in value on purpose', () {
      final custom = PlayerErrorCode.custom('engine_release_pending');
      final adopted = custom.copyWith(value: 'NETWORK_ERROR');

      expect(adopted, PlayerErrorCode.network);
      expect(adopted.isBuiltIn, isTrue);
    });

    test('toString hands back the stable value', () {
      expect(PlayerErrorCode.httpError.toString(), 'HTTP_ERROR');
    });
  });
}
