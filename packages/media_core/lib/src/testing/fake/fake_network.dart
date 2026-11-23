import 'dart:async';

import 'package:media_core/src/models/network/library.dart';
import 'package:media_core/src/network/monitor/network_monitor.dart';

/// Scriptable [NetworkMonitor] for tests.
///
/// State changes are pushed manually through [updateState] and
/// replayed to subscribers of the broadcast streams.
final class FakeNetworkMonitor implements NetworkMonitor {
  final StreamController<NetworkState> _stateController = StreamController<NetworkState>.broadcast();
  final StreamController<NetworkCondition> _conditionController = StreamController<NetworkCondition>.broadcast();
  final StreamController<NetworkMetrics> _metricsController = StreamController<NetworkMetrics>.broadcast();

  NetworkState _state = NetworkState.initial();
  NetworkMetrics _metrics = NetworkMetrics.empty();
  bool _started = false;
  bool _disposed = false;

  @override
  NetworkState get state => _state;

  @override
  NetworkCondition get condition => _state.toCondition();

  @override
  NetworkMetrics get metrics => _metrics;

  @override
  Stream<NetworkState> get stateStream => _stateController.stream;

  @override
  Stream<NetworkCondition> get conditionStream => _conditionController.stream;

  @override
  Stream<NetworkMetrics> get metricsStream => _metricsController.stream;

  /// Whether [start] was called.
  bool get started => _started;

  /// Whether [dispose] was called.
  bool get disposed => _disposed;

  @override
  Future<void> start() async {
    // A disposed monitor must not re-arm: reporting started=true over a
    // stream set that dispose already closed would be a lie.
    if (_disposed) {
      return;
    }
    _started = true;
  }

  @override
  Future<void> stop() async {
    _started = false;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _started = false;
    await _stateController.close();
    await _conditionController.close();
    await _metricsController.close();
  }

  /// Pushes a new network state to subscribers.
  ///
  /// Safe after [dispose]: the recorded snapshot still updates, but the
  /// closed streams swallow the push instead of throwing — the same guard
  /// shape FakePlayerAdapter._emit uses, so a late push during teardown
  /// cannot crash the test.
  void updateState(NetworkState state) {
    _state = state;
    if (!_stateController.isClosed) {
      _stateController.add(state);
      _conditionController.add(state.toCondition());
    }
  }

  /// Pushes new metrics to subscribers. Safe after [dispose].
  void updateMetrics(NetworkMetrics metrics) {
    _metrics = metrics;
    if (!_metricsController.isClosed) {
      _metricsController.add(metrics);
    }
  }
}

extension on NetworkState {
  /// Derives a condition snapshot from the state.
  NetworkCondition toCondition() {
    return NetworkCondition.of(
      connected: connected,
      type: type,
      quality: quality,
      metered: metered,
      expensive: expensive,
    );
  }
}
