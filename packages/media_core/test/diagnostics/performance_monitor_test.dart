import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/diagnostics/performance_monitor.dart';
import 'package:media_core/src/diagnostics/performance_sample.dart';

void main() {
  group('PerformanceMonitor retention', () {
    test('samples accumulate with names and metadata', () {
      final monitor = PerformanceMonitor()
        ..add(const Duration(milliseconds: 10), name: 'open', metadata: {'uri': 'a.flv'})
        ..add(const Duration(milliseconds: 20), name: 'open')
        ..add(const Duration(milliseconds: 30), name: 'seek');

      expect(monitor.sampleCount, 3);
      expect(monitor.lastDuration, const Duration(milliseconds: 30));
      expect(monitor.samples.last.name, 'seek');
      expect(monitor.samples.first.metadata, {'uri': 'a.flv'});
    });

    test('the average reads the retained mix', () {
      final monitor = PerformanceMonitor()
        ..add(const Duration(milliseconds: 10))
        ..add(const Duration(milliseconds: 20))
        ..add(const Duration(milliseconds: 30));

      expect(monitor.averageDuration, const Duration(milliseconds: 20));
    });

    test('an empty monitor answers null instead of lying', () {
      final monitor = PerformanceMonitor();

      expect(monitor.lastDuration, isNull);
      expect(monitor.averageDuration, isNull);
    });

    test('the retention cap drops the oldest samples', () {
      final monitor = PerformanceMonitor(maxSamples: 3);

      for (var i = 1; i <= 5; i++) {
        monitor.add(Duration(milliseconds: i), name: 's$i');
      }

      expect(monitor.sampleCount, 3);
      expect(monitor.samples.map((s) => s.name), ['s3', 's4', 's5']); // s1, s2 aged out
    });

    test('the samples view cannot be modified by the caller', () {
      final monitor = PerformanceMonitor()..add(const Duration(milliseconds: 5));

      expect(
        () => monitor.samples.add(PerformanceSample(timestamp: DateTime(2026), duration: Duration.zero)),
        throwsUnsupportedError,
      );
    });
  });

  group('PerformanceMonitor measurement', () {
    test('measure records the operation even when it throws', () {
      final monitor = PerformanceMonitor();

      expect(
        () => monitor.measure('open', () => throw StateError('open failed'), metadata: {'try': 1}),
        throwsStateError,
      );

      expect(monitor.sampleCount, 1); // the attempt was still recorded
      expect(monitor.samples.single.name, 'open');
      expect(monitor.samples.single.metadata, {'try': 1});
    });

    test('measureAsync records the awaited duration even on error', () async {
      final monitor = PerformanceMonitor();

      await expectLater(monitor.measureAsync('load', () async => throw StateError('load failed')), throwsStateError);

      expect(monitor.sampleCount, 1);
      expect(monitor.samples.single.name, 'load');

      final value = await monitor.measureAsync('load-ok', () async => 'done');
      expect(value, 'done');
      expect(monitor.sampleCount, 2);
    });

    test('dispose blocks further measurements and is idempotent', () {
      final monitor = PerformanceMonitor()
        ..add(const Duration(milliseconds: 1))
        ..dispose()
        ..dispose();

      expect(monitor.sampleCount, 0); // retained samples released
      expect(() => monitor.add(const Duration(milliseconds: 1)), throwsStateError);
      expect(() => monitor.measure('x', () => 1), throwsStateError);
      expect(monitor.clear, throwsStateError);
    });
  });

  group('PerformanceSample', () {
    test('isSlow reads the 60 Hz frame budget', () {
      final fast = PerformanceSample(timestamp: DateTime(2026), duration: const Duration(milliseconds: 16));
      final slow = PerformanceSample(timestamp: DateTime(2026), duration: const Duration(milliseconds: 17));

      expect(fast.isSlow, isFalse); // exactly one frame budget is not slow
      expect(slow.isSlow, isTrue);
    });

    test('toMap and copyWith carry the fields', () {
      final stamp = DateTime.utc(2026, 4);
      final sample = PerformanceSample(timestamp: stamp, duration: const Duration(milliseconds: 5), name: 'open');

      final map = sample.toMap();
      expect(map['name'], 'open');
      expect(map['durationMicros'], 5000);

      final renamed = sample.copyWith(name: 'seek', duration: const Duration(milliseconds: 7));
      expect(renamed.name, 'seek');
      expect(renamed.duration, const Duration(milliseconds: 7));
      expect(renamed.timestamp, stamp); // untouched fields keep their value
      expect(renamed, isNot(sample));
    });
  });
}
