import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/error/error_policy.dart';
import 'package:media_core/src/error/player_error_category.dart';
import 'package:media_core/src/error/player_error_code.dart';
import 'package:media_core/src/models/error/library.dart';

PlayerFailure _failure(PlayerErrorCode code) {
  return PlayerFailure.of(code: code);
}

void main() {
  group('ErrorPolicy.shouldRetry', () {
    test('a retryable code retries while the budget lasts', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldRetry(_failure(PlayerErrorCode.timeout)), isTrue);
      expect(policy.shouldRetry(_failure(PlayerErrorCode.networkDnsFailed)), isTrue);
      expect(policy.shouldRetry(_failure(PlayerErrorCode.timeout), retryCount: 2), isTrue);
    });

    test('the retry budget runs out at maxRetries', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldRetry(_failure(PlayerErrorCode.timeout), retryCount: policy.maxRetries), isFalse);
      expect(policy.shouldRetry(_failure(PlayerErrorCode.timeout), retryCount: policy.maxRetries + 1), isFalse);
    });

    test('invalidation never retries however the sets are tuned', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldRetry(_failure(PlayerErrorCode.cancelled)), isFalse);
      expect(policy.shouldRetry(_failure(PlayerErrorCode.staleGeneration)), isFalse);
      expect(policy.shouldRetry(_failure(PlayerErrorCode.superseded)), isFalse);
      expect(policy.shouldRetry(_failure(PlayerErrorCode.disposed)), isFalse);
    });

    test('the non-retryable set wins over the retryable set', () {
      final policy = ErrorPolicy(
        retryable: {PlayerErrorCode.playbackFailed},
        nonRetryable: {PlayerErrorCode.playbackFailed},
      );

      expect(policy.shouldRetry(_failure(PlayerErrorCode.playbackFailed)), isFalse);
    });

    test('defaults mark every explicitly non-retryable code as such', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldRetry(_failure(PlayerErrorCode.invalidArgument)), isFalse);
      expect(policy.shouldRetry(_failure(PlayerErrorCode.authenticationFailed)), isFalse);
      expect(policy.shouldRetry(_failure(PlayerErrorCode.codecUnsupported)), isFalse);
      expect(policy.shouldRetry(_failure(PlayerErrorCode.disposed)), isFalse);
    });

    test('a code in no set still retries when the code itself says it may', () {
      // NETWORK_ERROR is not in the default retryable set, but the code
      // carries the potentially-recoverable hint on its own.
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldRetry(_failure(PlayerErrorCode.network)), isTrue);
    });

    test('a code in no set and without the hint does not retry', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldRetry(_failure(PlayerErrorCode.playbackInvalidState)), isFalse);
    });

    test('the retry switch silences the whole decision', () {
      final policy = ErrorPolicy.defaults().copyWith(enableRetry: false);

      expect(policy.shouldRetry(_failure(PlayerErrorCode.timeout)), isFalse);
    });
  });

  group('ErrorPolicy.shouldFallback', () {
    test('unsupported, source, backend and network failures all fall back', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldFallback(_failure(PlayerErrorCode.unsupported)), isTrue);
      expect(policy.shouldFallback(_failure(PlayerErrorCode.sourceValidationFailed)), isTrue);
      expect(policy.shouldFallback(_failure(PlayerErrorCode.backendOpenFailed)), isTrue);
      expect(policy.shouldFallback(_failure(PlayerErrorCode.networkConnectionFailed)), isTrue);
      expect(policy.shouldFallback(_failure(PlayerErrorCode.httpError)), isTrue);
    });

    test('an adapter problem falls back to another adapter', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldFallback(_failure(PlayerErrorCode.adapterDisposed)), isTrue);
    });

    test('decoder problems fall back, but local playback and resource problems do not', () {
      final policy = ErrorPolicy.defaults();

      // The decoder row is inside the fallback ladder: a broken decoder is
      // worth another backend or decoder, unlike a local playback defect.
      expect(policy.shouldFallback(_failure(PlayerErrorCode.decoderError)), isTrue);
      expect(policy.shouldFallback(_failure(PlayerErrorCode.codecUnsupported)), isTrue);
      expect(policy.shouldFallback(_failure(PlayerErrorCode.playbackFailed)), isFalse);
      expect(policy.shouldFallback(_failure(PlayerErrorCode.memoryPressure)), isFalse);
    });

    test('invalidation and the fallback switch both veto the fallback', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldFallback(_failure(PlayerErrorCode.cancelled)), isFalse);
      expect(policy.shouldFallback(_failure(PlayerErrorCode.superseded)), isFalse);
      expect(policy.copyWith(enableFallback: false).shouldFallback(_failure(PlayerErrorCode.unsupported)), isFalse);
    });
  });

  group('ErrorPolicy.shouldRecover', () {
    test('local playback-path failures all recover', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldRecover(_failure(PlayerErrorCode.playbackFailed)), isTrue);
      expect(policy.shouldRecover(_failure(PlayerErrorCode.rendererSurfaceFailed)), isTrue);
      expect(policy.shouldRecover(_failure(PlayerErrorCode.geometryInvalid)), isTrue);
      expect(policy.shouldRecover(_failure(PlayerErrorCode.audioFocusFailed)), isTrue);
      expect(policy.shouldRecover(_failure(PlayerErrorCode.memoryPressure)), isTrue);
      expect(policy.shouldRecover(_failure(PlayerErrorCode.thermalPressure)), isTrue);
    });

    test('environment failures are for fallback, not recovery', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldRecover(_failure(PlayerErrorCode.sourceInvalid)), isFalse);
      expect(policy.shouldRecover(_failure(PlayerErrorCode.networkDnsFailed)), isFalse);
      expect(policy.shouldRecover(_failure(PlayerErrorCode.authenticationFailed)), isFalse);
    });

    test('invalidation and the recovery switch both veto the recovery', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.shouldRecover(_failure(PlayerErrorCode.disposed)), isFalse);
      expect(policy.shouldRecover(_failure(PlayerErrorCode.staleGeneration)), isFalse);
      expect(policy.copyWith(enableRecovery: false).shouldRecover(_failure(PlayerErrorCode.memoryPressure)), isFalse);
    });
  });

  group('ErrorPolicy.isTerminal and hasAutomaticAction', () {
    test('cancellation, invalidation and non-retryable codes are terminal', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.isTerminal(_failure(PlayerErrorCode.cancelled)), isTrue);
      expect(policy.isTerminal(_failure(PlayerErrorCode.staleGeneration)), isTrue);
      expect(policy.isTerminal(_failure(PlayerErrorCode.superseded)), isTrue);
      expect(policy.isTerminal(_failure(PlayerErrorCode.disposed)), isTrue);
      expect(policy.isTerminal(_failure(PlayerErrorCode.invalidArgument)), isTrue);
    });

    test('a retryable code is not terminal on its own', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.isTerminal(_failure(PlayerErrorCode.timeout)), isFalse);
      expect(policy.isTerminal(_failure(PlayerErrorCode.networkConnectionFailed)), isFalse);
    });

    test('an exhausted retry budget leaves no automatic action for timeouts', () {
      final policy = ErrorPolicy.defaults();
      final failure = _failure(PlayerErrorCode.timeout);

      expect(policy.hasAutomaticAction(failure, retryCount: policy.maxRetries), isFalse);
      expect(policy.hasAutomaticAction(failure), isTrue); // the fresh budget still has the retry rung
    });
  });

  group('ErrorPolicy.decide', () {
    test('invalidations decide before any retry ladder runs', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.decide(_failure(PlayerErrorCode.cancelled)), ErrorPolicyAction.cancel);
      expect(policy.decide(_failure(PlayerErrorCode.staleGeneration)), ErrorPolicyAction.ignore);
      expect(policy.decide(_failure(PlayerErrorCode.superseded)), ErrorPolicyAction.ignore);
      expect(policy.decide(_failure(PlayerErrorCode.disposed)), ErrorPolicyAction.ignore);
    });

    test('the decision ladder answers retry, then recover, then fallback', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.decide(_failure(PlayerErrorCode.timeout)), ErrorPolicyAction.retry);
      // memoryPressure still carries the recoverable hint, so it answers
      // retry; an audio failure has no retry row at all and lands on the
      // recovery rung.
      expect(policy.decide(_failure(PlayerErrorCode.memoryPressure)), ErrorPolicyAction.retry);
      expect(policy.decide(_failure(PlayerErrorCode.audioFocusFailed)), ErrorPolicyAction.recover);
      expect(policy.decide(_failure(PlayerErrorCode.unsupported)), ErrorPolicyAction.fallback);
    });

    test('failures with no ladder row at all end in fail', () {
      final policy = ErrorPolicy.defaults();

      // codecUnsupported still has the fallback rung through the decoder row.
      expect(policy.decide(_failure(PlayerErrorCode.codecUnsupported)), ErrorPolicyAction.fallback);
      expect(policy.decide(_failure(PlayerErrorCode.playbackInvalidState)), ErrorPolicyAction.fail);
    });

    test('an exhausted budget turns a retryable failure into a recover-or-fallback or fail', () {
      final policy = ErrorPolicy.defaults();

      // timeout has no recovery or fallback row, so an exhausted budget
      // leaves plain failure.
      expect(policy.decide(_failure(PlayerErrorCode.timeout), retryCount: policy.maxRetries), ErrorPolicyAction.fail);

      // networkConnectionFailed keeps a fallback row after retry gives up.
      expect(
        policy.decide(_failure(PlayerErrorCode.networkConnectionFailed), retryCount: policy.maxRetries),
        ErrorPolicyAction.fallback,
      );
    });
  });

  group('ErrorPolicy.retryDelayFor', () {
    test('the first two attempts wait the base delay', () {
      final policy = ErrorPolicy(retryDelay: const Duration(seconds: 2));

      expect(policy.retryDelayFor(0), const Duration(seconds: 2));
      expect(policy.retryDelayFor(1), const Duration(seconds: 2));
    });

    test('later attempts double each time', () {
      final policy = ErrorPolicy(retryDelay: const Duration(seconds: 2));

      expect(policy.retryDelayFor(2), const Duration(seconds: 4));
      expect(policy.retryDelayFor(3), const Duration(seconds: 8));
      expect(policy.retryDelayFor(4), const Duration(seconds: 16));
    });

    test('the delay caps at one minute instead of doubling past it', () {
      final policy = ErrorPolicy(retryDelay: const Duration(seconds: 45));

      expect(policy.retryDelayFor(2), const Duration(minutes: 1));
      expect(policy.retryDelayFor(3), const Duration(minutes: 1));
    });

    test('a final result that only slightly passes the cap clamps to it', () {
      final policy = ErrorPolicy(retryDelay: const Duration(seconds: 30));

      // multiplier 2 gives exactly a minute (caps inside the loop); a base
      // of 40s gives 80s at multiplier 2, clamped by the loop too.
      expect(policy.retryDelayFor(2), const Duration(minutes: 1));
    });

    test('a negative attempt count simply answers the base delay', () {
      final policy = ErrorPolicy(retryDelay: const Duration(seconds: 3));

      expect(policy.retryDelayFor(-1), const Duration(seconds: 3));
    });
  });

  group('ErrorPolicy set surgery', () {
    test('with and without rebuild the sets without touching the original', () {
      final base = ErrorPolicy(retryable: {PlayerErrorCode.timeout, PlayerErrorCode.memoryPressure});

      final added = base.withNonRetryable(PlayerErrorCode.internal);
      expect(added.shouldRetry(_failure(PlayerErrorCode.internal)), isFalse); // the veto outranks everything

      final removed = added.withoutRetryable(PlayerErrorCode.timeout);
      expect(removed.shouldRetry(_failure(PlayerErrorCode.timeout)), isFalse); // no explicit row, no recoverable hint
      // Only the timeout row was removed: memoryPressure keeps retrying
      // through the recoverable hint its code carries on its own.
      expect(removed.shouldRetry(_failure(PlayerErrorCode.memoryPressure)), isTrue);

      // The base policy never changed.
      expect(base.shouldRetry(_failure(PlayerErrorCode.timeout)), isTrue);
      expect(base.shouldRetry(_failure(PlayerErrorCode.internal)), isFalse);
    });

    test('copyWith replaces switches and limits without losing the sets', () {
      final base = ErrorPolicy(retryable: {PlayerErrorCode.timeout});

      final tuned = base.copyWith(maxRetries: 5, enableFallback: false, retryDelay: const Duration(milliseconds: 250));

      expect(tuned.maxRetries, 5);
      expect(tuned.enableFallback, isFalse);
      expect(tuned.retryDelay, const Duration(milliseconds: 250));
      expect(tuned.retryable, base.retryable);
    });

    test('a negative maxRetries is rejected at construction', () {
      expect(() => ErrorPolicy(maxRetries: -1), throwsA(isA<AssertionError>()));
    });

    test('categoryOf and describe report what the policy sees', () {
      final policy = ErrorPolicy.defaults();
      final failure = PlayerFailure.of(code: PlayerErrorCode.networkTimeout);

      expect(policy.categoryOf(failure), PlayerErrorCategory.timeout);
      expect(policy.describe(failure), 'code=NETWORK_TIMEOUT, category=timeout, action=retry');
    });

    test('isCategory delegates to the classifier', () {
      final policy = ErrorPolicy.defaults();

      expect(policy.isCategory(PlayerErrorCode.tlsError, PlayerErrorCategory.security), isTrue);
    });
  });
}
