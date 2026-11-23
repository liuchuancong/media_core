import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/diagnostics/network_snapshot.dart';
import 'package:media_core/src/diagnostics/performance_sample.dart';
import 'package:media_core/src/diagnostics/player_debug_snapshot.dart';

/// The player debug snapshot: one immutable bag that aggregates the
/// monitoring subsystems. The pins cover the presence flags and the map
/// shape; the subsystems themselves have their own suites.
void main() {
  final timestamp = DateTime(2026, 11, 23, 12);

  test('a bare snapshot answers no subsystem and serializes its emptiness', () {
    final snapshot = PlayerDebugSnapshot(timestamp: timestamp);

    expect(snapshot.hasMemory, isFalse);
    expect(snapshot.hasNetwork, isFalse);
    expect(snapshot.hasPerformance, isFalse);

    final map = snapshot.toMap();
    expect(map['timestamp'], timestamp.toIso8601String());
    expect(map['memory'], isNull);
    expect(map['network'], isNull);
    expect(map['performanceSamples'], isEmpty);
    expect(map['values'], isEmpty);
  });

  test('the presence flags follow what was supplied', () {
    final sample = PerformanceSample(timestamp: timestamp, duration: const Duration(milliseconds: 5), name: 'seek');
    final snapshot = PlayerDebugSnapshot(
      timestamp: timestamp,
      performanceSamples: [sample],
      values: const <String, Object?>{'bitrateKbps': 4200},
    );

    expect(snapshot.hasMemory, isFalse);
    expect(snapshot.hasNetwork, isFalse);
    expect(snapshot.hasPerformance, isTrue);
    expect(snapshot.values['bitrateKbps'], 4200);

    final map = snapshot.toMap();
    expect(map['performanceSamples']! as List<Object?>, hasLength(1));
  });

  test('snapshots with the same contents are equal', () {
    final first = PlayerDebugSnapshot(timestamp: timestamp, values: const <String, Object?>{'k': 'v'});
    final second = PlayerDebugSnapshot(timestamp: timestamp, values: const <String, Object?>{'k': 'v'});

    expect(first, equals(second));
    expect(first.toString(), contains('hasMemory: false'));
  });

  test('a network snapshot rides along untouched', () {
    // The network shape belongs to its own module; here it only has to
    // survive being carried.
    final snapshot = PlayerDebugSnapshot(timestamp: timestamp);
    final carried = PlayerDebugSnapshot(
      timestamp: timestamp,
      network: NetworkSnapshot(timestamp: timestamp, connected: true),
    );

    expect(carried.hasNetwork, isTrue);
    expect(snapshot.hasNetwork, isFalse);
  });
}
