import 'dart:math';

/// Retry related utilities.
abstract final class RetryUtils {
  RetryUtils._();

  /// Executes [action] with retry support.
  ///
  /// Example:
  /// ```dart
  /// await RetryUtils.run(
  ///   () async => loadStream(),
  ///   maxAttempts: 3,
  /// );
  /// ```
  static Future<T> run<T>(
    Future<T> Function() action, {
    int maxAttempts = 3,
    Duration delay = Duration.zero,
    bool Function(Object error, StackTrace stackTrace, int attempt)? shouldRetry,
  }) async {
    if (maxAttempts <= 0) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts', 'must be greater than zero');
    }

    Object? lastError;
    StackTrace? lastStackTrace;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        return await action();
      } on Object catch (error, stackTrace) {
        lastError = error;
        lastStackTrace = stackTrace;

        final canRetry = attempt < maxAttempts && (shouldRetry?.call(error, stackTrace, attempt) ?? true);

        if (!canRetry) {
          break;
        }

        if (delay != Duration.zero) {
          await Future<void>.delayed(delay);
        }
      }
    }

    Error.throwWithStackTrace(lastError!, lastStackTrace!);
  }

  /// Executes [action] with exponential backoff.
  static Future<T> exponential<T>(
    Future<T> Function() action, {
    int maxAttempts = 3,
    Duration initialDelay = const Duration(milliseconds: 200),
    Duration maxDelay = const Duration(seconds: 10),
    double multiplier = 2,
  }) async {
    if (maxAttempts <= 0) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts', 'must be greater than zero');
    }

    if (multiplier <= 0) {
      throw ArgumentError.value(multiplier, 'multiplier', 'must be greater than zero');
    }

    // The delay parameters used to be dead: this delegated to [run] with no
    // delay, so "exponential backoff" retried at full speed. Each failed
    // attempt now waits its own geometric share before the next one.
    var delay = initialDelay;

    Object? lastError;
    StackTrace? lastStackTrace;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        return await action();
      } on Object catch (error, stackTrace) {
        lastError = error;
        lastStackTrace = stackTrace;

        if (attempt >= maxAttempts) {
          break;
        }

        await Future<void>.delayed(delay);

        final next = Duration(milliseconds: (delay.inMilliseconds * multiplier).toInt());

        delay = next > maxDelay ? maxDelay : next;
      }
    }

    Error.throwWithStackTrace(lastError!, lastStackTrace!);
  }

  /// Calculates exponential retry delay.
  static Duration backoff(
    int attempt, {
    Duration base = const Duration(milliseconds: 200),
    Duration max = const Duration(seconds: 10),
    double multiplier = 2,
    bool jitter = true,
  }) {
    final milliseconds = base.inMilliseconds * pow(multiplier, attempt - 1);

    var duration = Duration(milliseconds: milliseconds.toInt());

    if (jitter) {
      final random = Random();

      final offset = random.nextInt(duration.inMilliseconds ~/ 2 + 1);

      duration += Duration(milliseconds: offset);
    }

    // The cap is applied after the jitter: jitter used to be added on top of
    // the clamped value, letting `backoff` answer up to 1.5x `max` — a cap
    // that only capped the unjittered part is not a cap.
    if (duration > max) {
      duration = max;
    }

    return duration;
  }

  /// Retry predicate that retries everything.
  static bool always(Object error, StackTrace stackTrace, int attempt) {
    return true;
  }

  /// Retry predicate that never retries.
  static bool never(Object error, StackTrace stackTrace, int attempt) {
    return false;
  }

  /// Retry only while attempt is less than [maxRetryAttempt].
  static bool Function(Object, StackTrace, int) until(int maxRetryAttempt) {
    return (Object error, StackTrace stackTrace, int attempt) {
      return attempt < maxRetryAttempt;
    };
  }

  /// Creates a retry predicate based on exception type.
  static bool Function(Object, StackTrace, int) on<T extends Object>() {
    return (Object error, StackTrace stackTrace, int attempt) {
      return error is T;
    };
  }
}
