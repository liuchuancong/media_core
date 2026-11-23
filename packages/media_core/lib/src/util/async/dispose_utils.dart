import 'dart:async';

/// Dispose related utilities.
abstract final class DisposeUtils {
  DisposeUtils._();

  /// Safely cancels a stream subscription.
  static Future<void> cancel(StreamSubscription<dynamic>? subscription) async {
    if (subscription == null) {
      return;
    }

    await subscription.cancel();
  }

  /// Safely closes a stream controller.
  ///
  /// A single-subscription controller nobody ever listened to never
  /// completes its `close()` future — awaiting it hung the caller forever.
  /// With no listener there is nobody waiting for the done event, so the
  /// close is fired and not awaited; with a listener, the await keeps its
  /// drain-until-done meaning.
  static Future<void> close(StreamController<dynamic>? controller) async {
    if (controller == null) {
      return;
    }

    if (controller.isClosed) {
      return;
    }

    if (controller.hasListener) {
      await controller.close();
    } else {
      unawaited(controller.close());
    }
  }

  /// Safely closes a sink.
  static Future<void> closeSink(StreamSink<dynamic>? sink) async {
    if (sink == null) {
      return;
    }

    await sink.close();
  }

  /// Safely cancels a timer.
  static void cancelTimer(Timer? timer) {
    timer?.cancel();
  }

  /// Disposes multiple subscriptions.
  static Future<void> cancelAll(Iterable<StreamSubscription<dynamic>?> subscriptions) async {
    for (final subscription in subscriptions) {
      await cancel(subscription);
    }
  }

  /// Disposes multiple timers.
  static void cancelTimers(Iterable<Timer?> timers) {
    timers.forEach(cancelTimer);
  }

  /// Runs dispose callback safely.
  static Future<void> dispose(FutureOr<void> Function()? callback) async {
    if (callback == null) {
      return;
    }

    await callback();
  }

  /// Executes cleanup actions in order.
  ///
  /// Every action runs even when an earlier one throws; the first error is
  /// rethrown after the rest finished, so one bad cleanup never orphans the
  /// resources after it.
  static Future<void> disposeAll(Iterable<FutureOr<void> Function()> actions) async {
    Object? firstError;
    StackTrace? firstStackTrace;

    for (final action in actions) {
      try {
        await action();
      } on Object catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }

    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }

  /// Creates a disposable callback holder.
  static Disposable create() {
    return Disposable();
  }
}

/// Simple disposable container.
///
/// Example:
/// ```dart
/// final disposable = Disposable();
///
/// disposable.add(
///   () => subscription.cancel(),
/// );
///
/// await disposable.dispose();
/// ```
final class Disposable {
  final List<FutureOr<void> Function()> _actions = [];

  bool _disposed = false;

  /// Whether already disposed.
  bool get isDisposed => _disposed;

  /// Adds a dispose action.
  void add(FutureOr<void> Function() action) {
    if (_disposed) {
      // `add` is a synchronous API, so the caller cannot await an action that
      // runs on the already-disposed path; let the future complete on its own.
      final result = action();
      if (result is Future<void>) unawaited(result);
      return;
    }

    _actions.add(action);
  }

  /// Disposes all resources.
  ///
  /// Every action runs even when an earlier one throws; the first error is
  /// rethrown after the rest finished. Before the continue-on-error loop, a
  /// throwing action left the remaining actions stuck on a disposed holder
  /// that refused to retry.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }

    _disposed = true;

    Object? firstError;
    StackTrace? firstStackTrace;

    for (final action in _actions.reversed) {
      try {
        await action();
      } on Object catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }

    _actions.clear();

    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }
}
