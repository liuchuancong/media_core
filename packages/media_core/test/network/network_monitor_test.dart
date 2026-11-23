import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/models/network/library.dart';
import 'package:media_core/src/network/monitor/network_manager.dart';
import 'package:media_core/src/network/monitor/network_monitor.dart';

/// A monitor whose start and stop steps are counted, so the base class's
/// idempotence rules have something to read.
final class _RecordingMonitor extends BaseNetworkMonitor {
  int starts = 0;
  int stops = 0;

  @override
  Future<void> onStart() async {
    starts += 1;
  }

  @override
  Future<void> onStop() async {
    stops += 1;
  }
}

/// An executor that remembers the request it was handed.
final class _RecordingExecutor implements NetworkRequestExecutor {
  _RecordingExecutor(this.answer);

  NetworkRequest? last;
  final NetworkResponse answer;

  @override
  Future<NetworkResponse> execute(NetworkRequest request) async {
    last = request;
    return answer;
  }
}

void main() {
  group('the base monitor', () {
    test('a fresh monitor answers the unknown triple', () {
      final monitor = _RecordingMonitor();

      expect(monitor.state.connected, isFalse);
      expect(monitor.condition.quality, NetworkQuality.unknown);
      expect(monitor.metrics.totalRequests, 0);
    });

    test('start and stop each run their step once', () async {
      final monitor = _RecordingMonitor();

      await monitor.start();
      await monitor.start(); // the second ask is a no-op
      expect(monitor.starts, 1);

      await monitor.stop();
      await monitor.stop(); // likewise here
      expect(monitor.stops, 1);

      await monitor.start();
      expect(monitor.starts, 2); // a restart runs again
    });

    test('an update moves the getter and its stream together', () async {
      final monitor = _RecordingMonitor();
      final states = <NetworkState>[];
      final conditions = <NetworkCondition>[];
      final metrics = <NetworkMetrics>[];
      final subscriptions = [
        monitor.stateStream.listen(states.add),
        monitor.conditionStream.listen(conditions.add),
        monitor.metricsStream.listen(metrics.add),
      ];
      addTearDown(() async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
      });

      monitor
        ..updateState(NetworkState.of(connected: true, type: NetworkType.wifi))
        ..updateCondition(NetworkCondition.of(connected: true, latency: 40))
        ..updateMetrics(NetworkMetrics.of(totalRequests: 3, successfulRequests: 2));

      expect(monitor.state.connected, isTrue);
      expect(monitor.state.type, NetworkType.wifi);
      expect(monitor.condition.latency, 40);
      expect(monitor.metrics.successfulRequests, 2);

      await Future<void>.delayed(Duration.zero); // the broadcast delivers in a microtask
      expect(states, hasLength(1));
      expect(conditions, hasLength(1));
      expect(metrics, hasLength(1));
    });

    test('a disposed monitor closes its streams', () async {
      final monitor = _RecordingMonitor();
      await monitor.start();

      var closed = false;
      monitor.stateStream.listen((_) {}, onDone: () => closed = true);

      await monitor.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(closed, isTrue);
      expect(monitor.stops, 1); // the dispose stops a started monitor

      expect(() => monitor.updateState(NetworkState.initial()), throwsStateError);
    });
  });

  group('the manager', () {
    test("it reads the monitor's answers and starts and stops it", () async {
      final monitor = _RecordingMonitor();
      final manager = NetworkManager(monitor: monitor);

      await manager.start();
      expect(monitor.starts, 1);

      monitor.updateState(NetworkState.of(connected: true));
      expect(manager.state.connected, isTrue);
      expect(manager.condition.quality, NetworkQuality.unknown);

      await manager.stop();
      expect(monitor.stops, 1);
    });

    test('a request without an executor is refused by name', () async {
      final manager = NetworkManager(monitor: _RecordingMonitor());

      expect(() => manager.request(NetworkRequest.of(uri: Uri.parse('https://example.test/a'))), throwsStateError);
    });

    test('a request rides the configured executor untouched', () async {
      final monitor = _RecordingMonitor();
      final answer = NetworkResponse.of(statusCode: 200, data: 'ok');
      final executor = _RecordingExecutor(answer);
      final manager = NetworkManager(monitor: monitor, executor: executor);

      final request = NetworkRequest.of(uri: Uri.parse('https://example.test/a'), method: 'POST');
      final response = await manager.request(request);

      expect(identical(response, answer), isTrue);
      expect(executor.last?.uri, request.uri);
      expect(executor.last?.method, 'POST');
    });
  });
}
