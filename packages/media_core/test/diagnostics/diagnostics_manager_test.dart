import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/diagnostics/diagnostics_event.dart';
import 'package:media_core/src/diagnostics/diagnostics_manager.dart';
import 'package:media_core/src/diagnostics/network_snapshot.dart';
import 'package:media_core/src/diagnostics/performance_monitor.dart';
import 'package:media_core/src/diagnostics/performance_sample.dart';
import 'package:media_core_memory/media_core_memory.dart';

void main() {
  group('DiagnosticsManager', () {
    test('the snapshot composes memory, network and performance', () {
      final performance = PerformanceMonitor();
      final manager = DiagnosticsManager(performance: performance);

      performance.add(const Duration(milliseconds: 20), name: 'open');
      manager.memory.recordValues(usedBytes: 1000, availableBytes: 9000);
      manager.network.setConnected(connected: true);
      manager.network.recordReceived(250);

      final snapshot = manager.snapshot(values: {'state': 'casting'});

      expect(snapshot.hasMemory, isTrue);
      expect(snapshot.hasNetwork, isTrue);
      expect(snapshot.hasPerformance, isTrue);
      expect(snapshot.performanceSamples.single.name, 'open');
      expect(snapshot.network?.bytesReceived, 250);
      expect(snapshot.values, {'state': 'casting'});
    });

    test('memory stays empty until a measurement is recorded', () {
      final manager = DiagnosticsManager();

      final snapshot = manager.snapshot();

      expect(snapshot.hasMemory, isFalse); // nothing recorded yet: no lie
      expect(snapshot.hasNetwork, isTrue); // the network monitor always carries a snapshot
      expect(snapshot.hasPerformance, isFalse);
    });

    test('clear empties the monitors but keeps them usable', () {
      final manager = DiagnosticsManager();
      manager.performance.add(const Duration(milliseconds: 5));
      manager.memory.recordValues(usedBytes: 1, availableBytes: 2);
      manager.network.setConnected(connected: true);

      manager.clear();

      expect(manager.performance.sampleCount, 0);
      expect(manager.memory.snapshot, isNull);
      expect(manager.network.snapshot.connected, isTrue); // counters cleared, connection kept

      manager.performance.add(const Duration(milliseconds: 6)); // still usable
      expect(manager.performance.sampleCount, 1);
    });

    test('dispose blocks further use and is idempotent', () async {
      final manager = DiagnosticsManager();

      await manager.dispose();
      await manager.dispose();

      expect(manager.isDisposed, isTrue);
      expect(manager.snapshot, throwsStateError);
      expect(manager.clear, throwsStateError);
    });
  });

  group('DiagnosticsEvent paper trail', () {
    test('each event type serializes under its own tag', () {
      final stamp = DateTime.utc(2026, 5);
      final sample = PerformanceSample(timestamp: stamp, duration: const Duration(milliseconds: 1));
      final events = <DiagnosticsEvent>[PerformanceSampleEvent(timestamp: stamp, sample: sample)];

      final map = events.first.toMap();
      expect(map['type'], 'performanceSample');
      expect(map['timestamp'], '2026-05-01T00:00:00.000Z');
    });

    test('memory and network events tag their snapshots', () {
      final stamp = DateTime.utc(2026, 5);
      final networkEvent = NetworkSnapshotEvent(
        timestamp: stamp,
        snapshot: NetworkSnapshot(timestamp: stamp, bytesReceived: 7),
      );

      expect(networkEvent.toMap()['type'], 'networkSnapshot');
      expect((networkEvent.toMap()['snapshot']! as Map)['bytesReceived'], 7);

      final memoryEvent = MemorySnapshotEvent(
        timestamp: stamp,
        snapshot: MemorySnapshot(usedBytes: 10, availableBytes: 20, timestamp: stamp),
      );
      expect(memoryEvent.toMap()['type'], 'memorySnapshot');
    });

    test('a message event carries its values unmodifiable', () {
      final event = DiagnosticMessageEvent(timestamp: DateTime.utc(2026, 5), message: 'tick', values: const {'n': 1});

      expect(event.toMap()['message'], 'tick');
      expect(() => event.values['x'] = 2, throwsUnsupportedError);
    });
  });
}
