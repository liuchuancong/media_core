import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/diagnostics/network_diagnostics.dart';

/// A clock the test advances by hand, so timestamps move deterministically.
class _TickingClock extends Clock {
  DateTime _now = DateTime(2026);

  void advance(Duration delta) => _now = _now.add(delta);

  @override
  DateTime now() => _now;
}

void main() {
  group('NetworkDiagnostics', () {
    test('connection state updates stamp a fresh snapshot', () {
      final clock = _TickingClock();

      withClock(clock, () {
        final network = NetworkDiagnostics();
        final before = network.snapshot;

        clock.advance(const Duration(seconds: 1));
        network.setConnected(connected: true);

        expect(network.snapshot.connected, isTrue);
        expect(network.snapshot.timestamp.isAfter(before.timestamp), isTrue);
      });
    });

    test('active requests normalize negatives to zero', () {
      final network = NetworkDiagnostics()..setActiveRequests(3);

      expect(network.snapshot.activeRequests, 3);

      network.setActiveRequests(-2);
      expect(network.snapshot.activeRequests, 0); // the documented floor
    });

    test('bytes accumulate across records', () {
      final network = NetworkDiagnostics()
        ..recordReceived(100)
        ..recordReceived(50)
        ..recordSent(30);

      expect(network.snapshot.bytesReceived, 150);
      expect(network.snapshot.bytesSent, 30);
    });

    test('latency and rates store their latest measurement', () {
      final network = NetworkDiagnostics()
        ..recordLatency(const Duration(milliseconds: 12))
        ..recordLatency(const Duration(milliseconds: 8));
      expect(network.snapshot.latency, const Duration(milliseconds: 8)); // latest wins

      network.recordRates(downloadBytesPerSecond: 1024, uploadBytesPerSecond: 128);
      expect(network.snapshot.downloadRateBytesPerSecond, 1024);
      expect(network.snapshot.uploadRateBytesPerSecond, 128);

      network.recordRates(downloadBytesPerSecond: 2048);
      expect(network.snapshot.downloadRateBytesPerSecond, 2048);
      expect(network.snapshot.uploadRateBytesPerSecond, 128); // omitted fields keep their value
    });

    test('reset clears the counters but keeps the connection', () {
      final network = NetworkDiagnostics()
        ..setConnected(connected: true)
        ..recordReceived(500)
        ..recordSent(200)
        ..recordLatency(const Duration(milliseconds: 5))
        ..reset();

      final snapshot = network.snapshot;
      expect(snapshot.connected, isTrue); // resetting counters is not a disconnection
      expect(snapshot.bytesReceived, 0);
      expect(snapshot.bytesSent, 0);
      expect(snapshot.latency, isNull);
    });

    test('the snapshot serializes into a map', () {
      final network = NetworkDiagnostics()
        ..setConnected(connected: true)
        ..recordLatency(const Duration(milliseconds: 3));

      final map = network.snapshot.toMap();

      expect(map['connected'], isTrue);
      expect(map['latencyMicros'], 3000);
      expect(map['bytesReceived'], 0);
    });

    test('dispose blocks further recording and is idempotent', () {
      final network = NetworkDiagnostics()
        ..dispose()
        ..dispose();

      expect(() => network.recordReceived(1), throwsStateError);
      expect(() => network.setConnected(connected: false), throwsStateError);
      expect(network.reset, throwsStateError);
    });
  });
}
