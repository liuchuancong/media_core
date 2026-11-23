import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/error/error_classifier.dart';
import 'package:media_core/src/error/player_error_category.dart';
import 'package:media_core/src/error/player_error_code.dart';

void main() {
  group('ErrorClassifier classification', () {
    test('every built-in code except unknown lands in a real category', () {
      for (final code in PlayerErrorCode.values) {
        if (code == PlayerErrorCode.unknown) {
          continue;
        }

        expect(ErrorClassifier.isKnown(code), isTrue, reason: '${code.value} must not fall through to unknown');
      }
    });

    test('the unknown code and custom codes both answer unknown', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.unknown), PlayerErrorCategory.unknown);
      expect(ErrorClassifier.classify(PlayerErrorCode.custom('engine_release_pending')), PlayerErrorCategory.unknown);
      expect(ErrorClassifier.isKnown(PlayerErrorCode.custom('engine_release_pending')), isFalse);
    });

    test('general codes keep their general rows', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.invalidArgument), PlayerErrorCategory.invalidArgument);
      expect(ErrorClassifier.classify(PlayerErrorCode.unsupported), PlayerErrorCategory.unsupported);
      expect(ErrorClassifier.classify(PlayerErrorCode.invalidState), PlayerErrorCategory.state);
      expect(ErrorClassifier.classify(PlayerErrorCode.internal), PlayerErrorCategory.internal);
    });

    test('the three invalidation codes classify as cancellation', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.cancelled), PlayerErrorCategory.cancellation);
      expect(ErrorClassifier.classify(PlayerErrorCode.staleGeneration), PlayerErrorCategory.cancellation);
      expect(ErrorClassifier.classify(PlayerErrorCode.superseded), PlayerErrorCategory.cancellation);
    });

    test('both timeouts classify as timeout, including the network one', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.timeout), PlayerErrorCategory.timeout);
      expect(ErrorClassifier.classify(PlayerErrorCode.networkTimeout), PlayerErrorCategory.timeout);
    });

    test('a playback state problem is a state error, not a playback one', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.playbackInvalidState), PlayerErrorCategory.state);
    });

    test('every source code classifies as source', () {
      for (final code in PlayerErrorCode.where((code) => code.value.startsWith('SOURCE_'))) {
        expect(ErrorClassifier.classify(code), PlayerErrorCategory.source, reason: code.value);
      }
    });

    test('network, HTTP, auth and TLS each keep their own rows', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.networkDnsFailed), PlayerErrorCategory.network);
      expect(ErrorClassifier.classify(PlayerErrorCode.networkConnectionRefused), PlayerErrorCategory.network);
      expect(ErrorClassifier.classify(PlayerErrorCode.httpError), PlayerErrorCategory.http);
      expect(ErrorClassifier.classify(PlayerErrorCode.authorizationFailed), PlayerErrorCategory.authentication);
      expect(ErrorClassifier.classify(PlayerErrorCode.tlsError), PlayerErrorCategory.security);
    });

    test('adapter and backend families keep their rows', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.adapterDisposed), PlayerErrorCategory.adapter);
      expect(ErrorClassifier.classify(PlayerErrorCode.backendSeekFailed), PlayerErrorCategory.backend);
    });

    test('decoder, demuxer and media split the media pipeline', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.codecUnsupported), PlayerErrorCategory.decoder);
      expect(ErrorClassifier.classify(PlayerErrorCode.demuxerError), PlayerErrorCategory.demuxer);
      expect(ErrorClassifier.classify(PlayerErrorCode.streamEndedUnexpectedly), PlayerErrorCategory.media);
    });

    test('resource pressures split into resource, memory, thermal and bandwidth', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.resourceLimitExceeded), PlayerErrorCategory.resource);
      expect(ErrorClassifier.classify(PlayerErrorCode.memoryPressure), PlayerErrorCategory.memory);
      expect(ErrorClassifier.classify(PlayerErrorCode.thermalPressure), PlayerErrorCategory.thermal);
      expect(ErrorClassifier.classify(PlayerErrorCode.insufficientBandwidth), PlayerErrorCategory.bandwidth);
    });

    test('renderer, geometry and presentation keep their rows', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.rendererTextureFailed), PlayerErrorCategory.renderer);
      expect(ErrorClassifier.classify(PlayerErrorCode.geometryInvalid), PlayerErrorCategory.geometry);
      expect(ErrorClassifier.classify(PlayerErrorCode.pipFailed), PlayerErrorCategory.presentation);
    });

    test('audio, recording and cache keep their rows', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.audioRouteFailed), PlayerErrorCategory.audio);
      expect(ErrorClassifier.classify(PlayerErrorCode.recordingStorageUnavailable), PlayerErrorCategory.recording);
      expect(ErrorClassifier.classify(PlayerErrorCode.cacheEntryInvalid), PlayerErrorCategory.cache);
    });

    test('concurrency and lifecycle keep their rows', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.lockUnavailable), PlayerErrorCategory.concurrency);
      expect(ErrorClassifier.classify(PlayerErrorCode.disposed), PlayerErrorCategory.lifecycle);
      expect(ErrorClassifier.classify(PlayerErrorCode.lifecycleTransitionFailed), PlayerErrorCategory.lifecycle);
    });

    test('fallback and recovery keep their rows', () {
      expect(ErrorClassifier.classify(PlayerErrorCode.fallbackSelectionFailed), PlayerErrorCategory.fallback);
      expect(ErrorClassifier.classify(PlayerErrorCode.recoveryExhausted), PlayerErrorCategory.recovery);
    });
  });

  group('ErrorClassifier helpers', () {
    test('categoryValue hands back the classification value', () {
      expect(ErrorClassifier.categoryValue(PlayerErrorCode.networkTimeout), 'timeout');
    });

    test('isCategory compares the classification result', () {
      expect(ErrorClassifier.isCategory(PlayerErrorCode.tlsError, PlayerErrorCategory.security), isTrue);
      expect(ErrorClassifier.isCategory(PlayerErrorCode.tlsError, PlayerErrorCategory.network), isFalse);
    });

    test('isUnsupported and isCancellation read the classification', () {
      expect(ErrorClassifier.isUnsupported(PlayerErrorCode.unsupported), isTrue);
      expect(ErrorClassifier.isUnsupported(PlayerErrorCode.adapterUnsupported), isFalse);
      expect(ErrorClassifier.isCancellation(PlayerErrorCode.superseded), isTrue);
      expect(ErrorClassifier.isCancellation(PlayerErrorCode.disposed), isFalse);
    });

    test('family helpers read the classified category, not the code row', () {
      // httpError classifies to http, which is inside the network family.
      expect(ErrorClassifier.isNetworkRelated(PlayerErrorCode.httpError), isTrue);
      expect(ErrorClassifier.isMediaRelated(PlayerErrorCode.demuxerError), isTrue);
      expect(ErrorClassifier.isPlaybackRelated(PlayerErrorCode.backendFatal), isTrue);
      expect(ErrorClassifier.isResourceRelated(PlayerErrorCode.memoryPressure), isTrue);
      expect(ErrorClassifier.isPresentationRelated(PlayerErrorCode.geometryInvalid), isTrue);
      expect(ErrorClassifier.isNetworkRelated(PlayerErrorCode.invalidArgument), isFalse);
    });
  });
}
