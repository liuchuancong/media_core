import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/error/error_utils.dart';
import 'package:media_core/src/error/player_error_category.dart';
import 'package:media_core/src/error/player_error_code.dart';
import 'package:media_core/src/error/player_exception.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/models/error/library.dart';

void main() {
  group('PlayerException diagnostics', () {
    test('a bare exception reports no diagnostics at all', () {
      final exception = PlayerException(code: PlayerErrorCode.network);

      expect(exception.hasMessage, isFalse);
      expect(exception.hasCause, isFalse);
      expect(exception.hasStackTrace, isFalse);
      expect(exception.hasContext, isFalse);
      expect(exception.hasDiagnostics, isFalse);
    });

    test('a blank message does not count as a message', () {
      final exception = PlayerException(code: PlayerErrorCode.network, message: '   ');

      expect(exception.hasMessage, isFalse);
    });

    test('each attached diagnostic flips its own flag', () {
      expect(PlayerException(code: PlayerErrorCode.network, cause: StateError('x')).hasDiagnostics, isTrue);
      expect(PlayerException(code: PlayerErrorCode.network, stackTrace: StackTrace.current).hasStackTrace, isTrue);
      expect(
        PlayerException(
          code: PlayerErrorCode.network,
          context: ErrorContext.of(playerId: PlayerId('p1')),
        ).hasContext,
        isTrue,
      );
    });

    test('toString names the code and every attached diagnostic', () {
      final exception = PlayerException(
        code: PlayerErrorCode.backendOpenFailed,
        message: '  open timed out  ',
        cause: StateError('backend gone'),
        stackTrace: StackTrace.current,
        context: ErrorContext.of(operation: 'open'),
      );

      final text = exception.toString();

      expect(text, startsWith('PlayerException('));
      expect(text, contains('code: BACKEND_OPEN_FAILED'));
      expect(text, contains('message: open timed out'));
      expect(text, contains('cause: Bad state: backend gone'));
      expect(text, contains('context:'));
      expect(text, isNot(contains('stackTrace')));
    });

    test('toString stays compact when nothing is attached', () {
      expect(PlayerException(code: PlayerErrorCode.network).toString(), 'PlayerException(code: NETWORK_ERROR)');
    });

    test('throwSelf throws this exact instance', () {
      final exception = PlayerException(code: PlayerErrorCode.disposed);

      expect(exception.throwSelf, throwsA(same(exception)));
    });
  });

  group('PlayerException wrapping', () {
    test('from hands a PlayerException back untouched', () {
      final original = PlayerException(code: PlayerErrorCode.timeout, message: 'late');

      final result = PlayerException.from(original, code: PlayerErrorCode.network, message: 'other');

      expect(result, same(original));
    });

    test('from wraps a foreign error with the given diagnostics', () {
      final cause = StateError('boom');

      final exception = PlayerException.from(
        cause,
        code: PlayerErrorCode.internal,
        message: 'wrapped',
        stackTrace: StackTrace.current,
      );

      expect(exception.code, PlayerErrorCode.internal);
      expect(exception.message, 'wrapped');
      expect(exception.cause, same(cause));
      expect(exception.hasStackTrace, isTrue);
    });

    test('from defaults the code to unknown', () {
      expect(PlayerException.from(ArgumentError('x')).code, PlayerErrorCode.unknown);
    });

    test('copyWith replaces only the fields it is given', () {
      final cause = StateError('boom');
      final exception = PlayerException(code: PlayerErrorCode.network, message: 'first', cause: cause);

      final reworked = exception.copyWith(code: PlayerErrorCode.httpError, message: 'second');

      expect(reworked.code, PlayerErrorCode.httpError);
      expect(reworked.message, 'second');
      expect(reworked.cause, same(cause));
    });

    test('the without family removes exactly one field each', () {
      final base = PlayerException(
        code: PlayerErrorCode.network,
        message: 'keep me out',
        cause: StateError('boom'),
        stackTrace: StackTrace.current,
        context: ErrorContext.of(operation: 'open'),
      );

      expect(base.withoutMessage().hasMessage, isFalse);
      expect(base.withoutMessage().hasCause, isTrue);

      expect(base.withoutCause().hasCause, isFalse);
      expect(base.withoutCause().hasMessage, isTrue);

      expect(base.withoutStackTrace().hasStackTrace, isFalse);
      expect(base.withoutStackTrace().hasMessage, isTrue);

      expect(base.withoutContext().hasContext, isFalse);
      expect(base.withoutContext().hasCause, isTrue);
    });

    test('toFailure carries the whole diagnostic payload across', () {
      final cause = StateError('boom');
      final stack = StackTrace.current;
      final context = ErrorContext.of(playerId: PlayerId('p1'));

      final failure = PlayerException(
        code: PlayerErrorCode.backendFatal,
        message: 'fatal',
        cause: cause,
        stackTrace: stack,
        context: context,
      ).toFailure();

      expect(failure.code, PlayerErrorCode.backendFatal);
      expect(failure.message, 'fatal');
      expect(failure.cause, same(cause));
      expect(failure.stackTrace, same(stack));
      expect(failure.context, same(context));
      expect(failure.effectiveCategory, PlayerErrorCategory.backend);
    });
  });

  group('ErrorUtils conversions', () {
    test('toFailure keeps an existing PlayerFailure unchanged', () {
      final original = PlayerFailure.of(code: PlayerErrorCode.timeout, message: 'late');

      final result = ErrorUtils.toFailure(original, code: PlayerErrorCode.network, message: 'other');

      expect(result, original);
    });

    test('toFailure wraps a foreign error with everything it is given', () {
      final cause = StateError('boom');

      final failure = ErrorUtils.toFailure(
        cause,
        code: PlayerErrorCode.sourceInvalid,
        message: 'bad uri',
        stackTrace: StackTrace.current,
        category: PlayerErrorCategory.source,
      );

      expect(failure.code, PlayerErrorCode.sourceInvalid);
      expect(failure.cause, same(cause));
      expect(failure.category, PlayerErrorCategory.source);
    });

    test('tryToFailure answers null when there is nothing to convert', () {
      expect(ErrorUtils.tryToFailure(null), isNull);
      expect(ErrorUtils.tryToFailure(StateError('boom'))?.code, PlayerErrorCode.unknown);
    });

    test('unwrap prefers the cause and falls back to the failure itself', () {
      final cause = StateError('boom');
      final withCause = PlayerFailure.of(code: PlayerErrorCode.network, cause: cause);
      final withoutCause = PlayerFailure.of(code: PlayerErrorCode.network);

      expect(ErrorUtils.unwrap(withCause), same(cause));
      expect(ErrorUtils.unwrap(withoutCause), same(withoutCause));
    });

    test('messageOf prefers the failure message, then the cause, then itself', () {
      expect(ErrorUtils.messageOf(PlayerFailure.of(code: PlayerErrorCode.network, message: '  dropped ')), 'dropped');
      expect(
        ErrorUtils.messageOf(PlayerFailure.of(code: PlayerErrorCode.network, cause: StateError('boom'))),
        'Bad state: boom',
      );
      expect(ErrorUtils.messageOf(StateError('raw')), 'Bad state: raw');
    });

    test('codeOf and categoryOf answer only for PlayerFailure', () {
      final failure = PlayerFailure.of(code: PlayerErrorCode.tlsError);

      expect(ErrorUtils.codeOf(failure), PlayerErrorCode.tlsError);
      expect(ErrorUtils.categoryOf(failure), PlayerErrorCategory.security);

      // The documented contract: anything that is not a PlayerFailure —
      // including a PlayerException that carries a code of its own —
      // answers the unknown row.
      final exception = PlayerException(code: PlayerErrorCode.tlsError);
      expect(ErrorUtils.codeOf(exception), PlayerErrorCode.unknown);
      expect(ErrorUtils.categoryOf(exception), PlayerErrorCategory.unknown);
    });

    test('contextOf hands the context back only for PlayerFailure', () {
      final context = ErrorContext.of(operation: 'open');
      final failure = PlayerFailure.of(code: PlayerErrorCode.network, context: context);

      expect(ErrorUtils.contextOf(failure), same(context));
      expect(ErrorUtils.contextOf(PlayerException(code: PlayerErrorCode.network)), isNull);
    });

    test('the predicate helpers answer false for foreign errors', () {
      expect(ErrorUtils.isPlayerFailure(PlayerFailure.unknown()), isTrue);
      expect(ErrorUtils.isPlayerFailure(StateError('x')), isFalse);
      expect(ErrorUtils.isCancellation(StateError('x')), isFalse);
      expect(ErrorUtils.isUnsupported(StateError('x')), isFalse);
      expect(ErrorUtils.isTimeout(StateError('x')), isFalse);
      expect(ErrorUtils.isNetworkRelated(StateError('x')), isFalse);
      expect(ErrorUtils.isSourceRelated(StateError('x')), isFalse);
      expect(ErrorUtils.isBackendRelated(StateError('x')), isFalse);
      expect(ErrorUtils.isPotentiallyRecoverable(StateError('x')), isFalse);
      expect(ErrorUtils.hasDiagnostics(StateError('x')), isFalse);
    });

    test('normalize keeps a failure and wraps everything else', () {
      final original = PlayerFailure.of(code: PlayerErrorCode.timeout);

      expect(ErrorUtils.normalize(original, code: PlayerErrorCode.network), original);

      final wrapped = ErrorUtils.normalize(StateError('boom'), code: PlayerErrorCode.internal);
      expect(wrapped.code, PlayerErrorCode.internal);
      expect(wrapped.cause, isA<StateError>());
    });
  });

  group('ErrorUtils failure factories', () {
    test('the named factories pair each code with its category', () {
      expect(ErrorUtils.unknown(StateError('x')).effectiveCategory, PlayerErrorCategory.unknown);
      expect(ErrorUtils.unsupported().code, PlayerErrorCode.unsupported);
      expect(ErrorUtils.unsupported().effectiveCategory, PlayerErrorCategory.unsupported);
      expect(ErrorUtils.cancelled().effectiveCategory, PlayerErrorCategory.cancellation);
      expect(ErrorUtils.timeout().effectiveCategory, PlayerErrorCategory.timeout);
      expect(ErrorUtils.network().effectiveCategory, PlayerErrorCategory.network);
      expect(ErrorUtils.source().effectiveCategory, PlayerErrorCategory.source);
      expect(ErrorUtils.backend().effectiveCategory, PlayerErrorCategory.backend);
      expect(ErrorUtils.playback().effectiveCategory, PlayerErrorCategory.playback);
    });

    test('the typed factories accept a narrower code of their own family', () {
      final resolve = ErrorUtils.source(code: PlayerErrorCode.sourceResolveFailed);

      expect(resolve.code, PlayerErrorCode.sourceResolveFailed);
      expect(resolve.effectiveCategory, PlayerErrorCategory.source);
    });

    test('the factories keep the diagnostics they are handed', () {
      final cause = StateError('boom');
      final context = ErrorContext.of(playerId: PlayerId('p1'));

      final failure = ErrorUtils.network(cause: cause, context: context, stackTrace: StackTrace.current);

      expect(failure.cause, same(cause));
      expect(failure.context, same(context));
      expect(failure.hasDiagnostics, isTrue);
    });
  });
}
