import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/error/player_error_category.dart';
import 'package:media_core/src/error/player_error_code.dart';
import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/identity/operation_id.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/request_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/slot_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/error/library.dart';

void main() {
  group('PlayerFailure factories', () {
    test('the typed factories pair each default code with its category', () {
      expect(PlayerFailure.unknown().code, PlayerErrorCode.unknown);
      expect(PlayerFailure.invalidArgument().effectiveCategory, PlayerErrorCategory.invalidArgument);
      expect(PlayerFailure.unsupported().effectiveCategory, PlayerErrorCategory.unsupported);
      expect(PlayerFailure.invalidState().effectiveCategory, PlayerErrorCategory.state);
      expect(PlayerFailure.cancelled().effectiveCategory, PlayerErrorCategory.cancellation);
      expect(PlayerFailure.timeout().effectiveCategory, PlayerErrorCategory.timeout);
      expect(PlayerFailure.network().effectiveCategory, PlayerErrorCategory.network);
      expect(PlayerFailure.source().effectiveCategory, PlayerErrorCategory.source);
      expect(PlayerFailure.backend().effectiveCategory, PlayerErrorCategory.backend);
      expect(PlayerFailure.playback().effectiveCategory, PlayerErrorCategory.playback);
      expect(PlayerFailure.decoder().effectiveCategory, PlayerErrorCategory.decoder);
      expect(PlayerFailure.renderer().effectiveCategory, PlayerErrorCategory.renderer);
      expect(PlayerFailure.lifecycle().effectiveCategory, PlayerErrorCategory.lifecycle);
      expect(PlayerFailure.recovery().effectiveCategory, PlayerErrorCategory.recovery);
      expect(PlayerFailure.fallback().effectiveCategory, PlayerErrorCategory.fallback);
    });

    test('of and fromCode build the same value', () {
      expect(
        PlayerFailure.fromCode(PlayerErrorCode.network, message: 'dropped'),
        PlayerFailure.of(code: PlayerErrorCode.network, message: 'dropped'),
      );
    });

    test('fromError keeps an existing failure and from delegates to it', () {
      final original = PlayerFailure.timeout();

      expect(PlayerFailure.fromError(original, code: PlayerErrorCode.network), same(original));
      expect(PlayerFailure.from(StateError('boom')).code, PlayerErrorCode.unknown);
    });

    test('two failures with the same fields are equal', () {
      final a = PlayerFailure.of(code: PlayerErrorCode.network, message: 'dropped');
      final b = PlayerFailure.of(code: PlayerErrorCode.network, message: 'dropped');

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });
  });

  group('PlayerFailure flags', () {
    test('diagnostics ignore the message row', () {
      final bare = PlayerFailure.of(code: PlayerErrorCode.network);
      final withMessage = PlayerFailure.of(code: PlayerErrorCode.network, message: 'dropped');
      final withCause = PlayerFailure.of(code: PlayerErrorCode.network, cause: StateError('boom'));

      expect(bare.hasDiagnostics, isFalse);
      expect(withMessage.hasMessage, isTrue);
      expect(withMessage.hasDiagnostics, isFalse); // a message is not a diagnostic
      expect(withCause.hasDiagnostics, isTrue);
    });

    test('an unknown code reads as unknown and a custom code does not', () {
      expect(PlayerFailure.unknown().isUnknown, isTrue);
      expect(PlayerFailure.of(code: PlayerErrorCode.custom('engine_release_pending')).isUnknown, isFalse);
    });

    test('invalid argument and unsupported read through an explicit category too', () {
      final byCategory = PlayerFailure.of(code: PlayerErrorCode.unknown, category: PlayerErrorCategory.unsupported);

      expect(byCategory.isUnsupported, isTrue);
      expect(PlayerFailure.of(code: PlayerErrorCode.invalidArgument).isInvalidArgument, isTrue);
      expect(
        PlayerFailure.of(
          code: PlayerErrorCode.unknown,
          category: PlayerErrorCategory.invalidArgument,
        ).isInvalidArgument,
        isTrue,
      );
    });

    test('invalid state reads through both state codes and the category', () {
      expect(PlayerFailure.of(code: PlayerErrorCode.invalidState).isInvalidState, isTrue);
      expect(PlayerFailure.of(code: PlayerErrorCode.playbackInvalidState).isInvalidState, isTrue);
      expect(
        PlayerFailure.of(code: PlayerErrorCode.unknown, category: PlayerErrorCategory.state).isInvalidState,
        isTrue,
      );
    });

    test('cancellation reads through the code family and the category', () {
      expect(PlayerFailure.of(code: PlayerErrorCode.staleGeneration).isCancelled, isTrue);
      expect(PlayerFailure.of(code: PlayerErrorCode.superseded).isCancelled, isTrue);
      expect(
        PlayerFailure.of(code: PlayerErrorCode.unknown, category: PlayerErrorCategory.cancellation).isCancelled,
        isTrue,
      );
      expect(PlayerFailure.of(code: PlayerErrorCode.disposed).isCancelled, isFalse);
    });

    test('timeout reads through both timeout codes', () {
      expect(PlayerFailure.of(code: PlayerErrorCode.timeout).isTimeout, isTrue);
      expect(PlayerFailure.of(code: PlayerErrorCode.networkTimeout).isTimeout, isTrue);
      expect(PlayerFailure.of(code: PlayerErrorCode.network).isTimeout, isFalse);
    });

    test('the network family reads through HTTP, auth and security categories', () {
      expect(PlayerFailure.of(code: PlayerErrorCode.httpError).isNetworkRelated, isTrue);
      expect(
        PlayerFailure.of(code: PlayerErrorCode.unknown, category: PlayerErrorCategory.security).isNetworkRelated,
        isTrue,
      );
      expect(PlayerFailure.of(code: PlayerErrorCode.invalidArgument).isNetworkRelated, isFalse);
    });

    test('backend-related reads through the adapter category', () {
      expect(PlayerFailure.of(code: PlayerErrorCode.adapterDisposed).isBackendRelated, isTrue);
      expect(
        PlayerFailure.of(code: PlayerErrorCode.unknown, category: PlayerErrorCategory.adapter).isBackendRelated,
        isTrue,
      );
    });

    test('the recoverability hint is a pure code property', () {
      expect(PlayerFailure.of(code: PlayerErrorCode.networkConnectionFailed).isPotentiallyRecoverable, isTrue);
      expect(PlayerFailure.of(code: PlayerErrorCode.invalidVolume).isPotentiallyRecoverable, isFalse);
    });

    test('an explicit category wins over the classification', () {
      final failure = PlayerFailure.of(code: PlayerErrorCode.tlsError, category: PlayerErrorCategory.network);

      expect(failure.hasCategory, isTrue);
      expect(failure.effectiveCategory, PlayerErrorCategory.network);
      expect(failure.categoryValue, 'network');
      expect(failure.hasCategoryValue(PlayerErrorCategory.network), isTrue);
      expect(failure.hasCategoryValue(PlayerErrorCategory.security), isFalse);
    });

    test('toException carries the payload into a runtime exception', () {
      final failure = PlayerFailure.of(code: PlayerErrorCode.backendFatal, message: 'fatal', cause: StateError('x'));

      final exception = failure.toException();

      expect(exception.code, PlayerErrorCode.backendFatal);
      expect(exception.message, 'fatal');
      expect(exception.cause, isA<StateError>());
    });
  });

  group('PlayerError snapshot', () {
    test('a bare snapshot records only its code and message', () {
      final error = PlayerError.of(code: PlayerErrorCode.network, message: 'dropped');

      expect(error.category, isNull);
      expect(error.hasCategory, isFalse);
      expect(error.effectiveCategory, PlayerErrorCategory.network);
      expect(error.hasCause, isFalse);
      expect(error.hasContext, isFalse);
      expect(error.hasMetadata, isFalse);
      expect(error.metadata, isEmpty); // the hook seeds an empty metadata map
    });

    test('an explicit category wins over the classifier', () {
      final error = PlayerError.of(
        code: PlayerErrorCode.tlsError,
        message: 'handshake failed',
        category: PlayerErrorCategory.network,
      );

      expect(error.effectiveCategory, PlayerErrorCategory.network);
    });

    test('a custom code reads as unknown here even though PlayerFailure says otherwise', () {
      // Declared divergence: PlayerError.isUnknown folds the classified
      // category into the answer, PlayerFailure.isUnknown reads the code
      // alone. Same fact, opposite answers — pinned so the split is loud.
      final error = PlayerError.of(code: PlayerErrorCode.custom('engine_release_pending'), message: 'pending');

      expect(error.isUnknown, isTrue);
      expect(PlayerFailure.of(code: PlayerErrorCode.custom('engine_release_pending')).isUnknown, isFalse);
    });

    test('the family flags read through codes and categories', () {
      expect(PlayerError.of(code: PlayerErrorCode.network, message: 'x').isNetworkRelated, isTrue);
      expect(PlayerError.of(code: PlayerErrorCode.httpError, message: 'x').isNetworkRelated, isTrue);
      expect(PlayerError.of(code: PlayerErrorCode.backendFatal, message: 'x').isBackendRelated, isTrue);
      // The code row still lists the playback state code even though the
      // classifier routes it to the state category — the two views disagree
      // by design, and this pins the code-row view.
      expect(PlayerError.of(code: PlayerErrorCode.playbackInvalidState, message: 'x').isPlaybackRelated, isTrue);
      expect(PlayerError.of(code: PlayerErrorCode.demuxerError, message: 'x').isMediaPipelineRelated, isTrue);
      expect(PlayerError.of(code: PlayerErrorCode.insufficientBandwidth, message: 'x').isResourceRelated, isTrue);
      expect(PlayerError.of(code: PlayerErrorCode.geometryInvalid, message: 'x').isPresentationRelated, isTrue);
      expect(PlayerError.of(code: PlayerErrorCode.network, message: 'x').isMediaPipelineRelated, isFalse);
    });

    test('cancellation and timeout read through codes and categories', () {
      expect(PlayerError.of(code: PlayerErrorCode.superseded, message: 'x').isCancellation, isTrue);
      expect(
        PlayerError.of(
          code: PlayerErrorCode.unknown,
          message: 'x',
          category: PlayerErrorCategory.cancellation,
        ).isCancellation,
        isTrue,
      );
      expect(PlayerError.of(code: PlayerErrorCode.timeout, message: 'x').isTimeout, isTrue);
      expect(PlayerError.of(code: PlayerErrorCode.network, message: 'x').isTimeout, isFalse);
    });

    test('hasContext aggregates every attachment', () {
      expect(PlayerError.of(code: PlayerErrorCode.network, message: 'x').hasContext, isFalse);
      expect(PlayerError.of(code: PlayerErrorCode.network, message: 'x', timestamp: DateTime(2026)).hasContext, isTrue);
      expect(PlayerError.of(code: PlayerErrorCode.network, message: 'x', playerId: PlayerId('p1')).hasContext, isTrue);
    });

    test('the with family replaces one field at a time', () {
      final base = PlayerError.of(code: PlayerErrorCode.network, message: 'dropped');

      final grown = base
          .withCode(PlayerErrorCode.httpError)
          .withMessage('503')
          .withCategory(PlayerErrorCategory.http)
          .withCause(StateError('x'))
          .withStackTrace(StackTrace.current)
          .withPlayer(PlayerId('p1'))
          .withSession(SessionId('s1'))
          .withSource(SourceId('src1'))
          .withRequest(RequestId('r1'))
          .withGeneration(GenerationId('g1'))
          .withTimestamp(DateTime(2026))
          .withMetadata('attempt', 2);

      expect(grown.code, PlayerErrorCode.httpError);
      expect(grown.message, '503');
      expect(grown.category, PlayerErrorCategory.http);
      expect(grown.hasCause, isTrue);
      expect(grown.hasStackTrace, isTrue);
      expect(grown.hasPlayer, isTrue);
      expect(grown.hasSession, isTrue);
      expect(grown.hasSource, isTrue);
      expect(grown.hasRequest, isTrue);
      expect(grown.hasGeneration, isTrue);
      expect(grown.hasTimestamp, isTrue);
      expect(grown.metadataValue('attempt'), 2);

      // The base snapshot never changed.
      expect(base.code, PlayerErrorCode.network);
      expect(base.hasPlayer, isFalse);
    });

    test('withMetadataMap merges without dropping earlier entries', () {
      final base = PlayerError.of(code: PlayerErrorCode.network, message: 'x', metadata: {'a': 1});

      final merged = base.withMetadataMap({'b': 2, 'a': 3});

      expect(merged.metadata, {'a': 3, 'b': 2});
      expect(base.withMetadataMap(const {}), same(base)); // nothing to merge
    });

    test('the without family strips exactly what it names', () {
      final base = PlayerError.of(
        code: PlayerErrorCode.network,
        message: 'dropped',
        category: PlayerErrorCategory.network,
        cause: StateError('x'),
        stackTrace: StackTrace.current,
        playerId: PlayerId('p1'),
        sessionId: SessionId('s1'),
        sourceId: SourceId('src1'),
        requestId: RequestId('r1'),
        generationId: GenerationId('g1'),
        metadata: {'a': 1, 'b': 2},
      );

      expect(base.withoutCategory().hasCategory, isFalse);
      expect(base.withoutCause().hasCause, isFalse);
      expect(base.withoutStackTrace().hasStackTrace, isFalse);
      expect(base.withoutPlayer().hasPlayer, isFalse);
      expect(base.withoutSession().hasSession, isFalse);
      expect(base.withoutSource().hasSource, isFalse);
      expect(base.withoutRequest().hasRequest, isFalse);
      expect(base.withoutGeneration().hasGeneration, isFalse);
      expect(base.withoutMetadata('a').metadata, {'b': 2});
      expect(base.withoutMetadata('ghost'), same(base)); // nothing to strip

      final cleared = base.clearMetadata();
      expect(cleared.hasMetadata, isFalse);
      expect(cleared.code, PlayerErrorCode.network);
    });

    test('typed metadata reads only when the type matches', () {
      final error = PlayerError.of(
        code: PlayerErrorCode.network,
        message: 'x',
        metadata: {'attempt': 2, 'line': 'cn1'},
      );

      expect(error.containsMetadata('attempt'), isTrue);
      expect(error.metadataValue('attempt'), 2);
      expect(error.metadataAs<int>('attempt'), 2);
      expect(error.metadataAs<String>('attempt'), isNull);
      expect(error.metadataAs<String>('line'), 'cn1');
      expect(error.metadataAs<String>('ghost'), isNull);
    });

    test('same-row helpers refuse to match through a null on either side', () {
      final bare = PlayerError.of(code: PlayerErrorCode.network, message: 'x');
      final player = bare.withPlayer(PlayerId('p1'));

      expect(bare.isSamePlayer(bare), isFalse); // both sides null
      expect(player.isSamePlayer(bare), isFalse);
      expect(player.isSamePlayer(player.withPlayer(PlayerId('p1'))), isTrue);
      expect(player.isSameCode(bare.withCode(PlayerErrorCode.httpError)), isFalse);
      expect(player.isSameCategory(bare), isTrue);
      expect(player.withSession(SessionId('s1')).isSameSession(player.withSession(SessionId('s2'))), isFalse);
      expect(player.withSource(SourceId('a')).isSameSource(player.withSource(SourceId('a'))), isTrue);
      expect(player.withRequest(RequestId('r')).isSameRequest(player.withRequest(RequestId('r'))), isTrue);
      expect(
        player.withGeneration(GenerationId('g')).isSameGeneration(player.withGeneration(GenerationId('g'))),
        isTrue,
      );
    });

    test('two snapshots with the same fields are equal', () {
      final a = PlayerError.of(code: PlayerErrorCode.network, message: 'dropped', playerId: PlayerId('p1'));
      final b = PlayerError.of(code: PlayerErrorCode.network, message: 'dropped', playerId: PlayerId('p1'));

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('the diagnostic line names code, message and every attachment', () {
      final error = PlayerError.of(
        code: PlayerErrorCode.network,
        message: 'dropped',
        category: PlayerErrorCategory.http,
        playerId: PlayerId('p1'),
        sessionId: SessionId('s1'),
        sourceId: SourceId('src1'),
        requestId: RequestId('r1'),
        generationId: GenerationId('g1'),
        timestamp: DateTime(2026),
      );

      final line = error.diagnosticMessage;

      expect(line, startsWith('[NETWORK_ERROR] dropped'));
      expect(line, contains('category=http'));
      expect(line, contains('playerId=p1'));
      expect(line, contains('sessionId=s1'));
      expect(line, contains('sourceId=src1'));
      expect(line, contains('requestId=r1'));
      expect(line, contains('generationId=g1'));
      expect(line, contains('timestamp='));
    });
  });

  group('ErrorContext', () {
    test('an empty context records nothing', () {
      final context = ErrorContext.of();

      expect(context.isEmpty, isTrue);
      expect(context.isNotEmpty, isFalse);
      expect(context.hasMetadata, isFalse);
      expect(context.metadata, isEmpty);
    });

    test('blank text fields do not count as recorded fields', () {
      final context = ErrorContext.of(operation: '   ', lineId: '', quality: ' ', uri: '  ');

      expect(context.hasOperation, isFalse);
      expect(context.hasLineId, isFalse);
      expect(context.hasQuality, isFalse);
      expect(context.hasUri, isFalse);
      expect(context.isEmpty, isTrue);
    });

    test('each filled field flips its own flag', () {
      final context = ErrorContext.of(
        playerId: PlayerId('p1'),
        sessionId: SessionId('s1'),
        slotId: SlotId('slot1'),
        sourceId: SourceId('src1'),
        requestId: RequestId('r1'),
        operationId: OperationId('op1'),
        generationId: GenerationId('g1'),
        operation: 'open',
        platform: 'android',
        backend: 'media_kit',
        adapter: 'media_kit',
        state: 'idle',
        metadata: {'attempt': 1},
      );

      expect(context.hasPlayerId, isTrue);
      expect(context.hasSessionId, isTrue);
      expect(context.hasSlotId, isTrue);
      expect(context.hasSourceId, isTrue);
      expect(context.hasRequestId, isTrue);
      expect(context.hasOperationId, isTrue);
      expect(context.hasGenerationId, isTrue);
      expect(context.hasOperation, isTrue);
      expect(context.hasPlatform, isTrue);
      expect(context.hasBackend, isTrue);
      expect(context.hasAdapter, isTrue);
      expect(context.hasState, isTrue);
      expect(context.hasMetadata, isTrue);
      expect(context.isEmpty, isFalse);
    });

    test('the metadata view refuses writes', () {
      final context = ErrorContext.of(metadata: {'attempt': 1});

      expect(() => context.metadataView['attempt'] = 2, throwsUnsupportedError);
      expect(() => context.metadataView.addAll({'x': 1}), throwsUnsupportedError);
    });

    test('typed metadata reads only when the type matches', () {
      final context = ErrorContext.of(metadata: {'attempt': 2, 'line': 'cn1'});

      expect(context.containsMetadata('attempt'), isTrue);
      expect(context.metadataValue('attempt'), 2);
      expect(context.metadataAs<int>('attempt'), 2);
      expect(context.metadataAs<String>('attempt'), isNull);
      expect(context.metadataAs<String>('ghost'), isNull);
    });
  });
}
