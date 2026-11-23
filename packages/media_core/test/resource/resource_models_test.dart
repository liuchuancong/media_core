import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/models/resource/library.dart';
import 'package:media_core/src/resource/state/resource_pressure.dart';

void main() {
  group('ResourceMetrics', () {
    test('a fresh sample is an idle runtime, not an absent one', () {
      final metrics = ResourceMetrics.of();

      expect(metrics.decoderCount, 0);
      expect(metrics.hardwareDecoderCount, 0);
      expect(metrics.memoryBytes, 0);
      expect(metrics.bandwidthMbps, 0);
      expect(metrics.activePlayers, 0);
      expect(metrics.preloadingPlayers, 0);
      expect(metrics.thermalState, 'normal');
      expect(metrics.timestamp, isNull);
      expect(ResourceMetrics.empty, ResourceMetrics.of());
    });

    test('of carries the rows it is given and keeps the zeros it is not', () {
      final metrics = ResourceMetrics.of(
        decoderCount: 2,
        hardwareDecoderCount: 1,
        memoryBytes: 1048576,
        bandwidthMbps: 3.5,
        activePlayers: 3,
        preloadingPlayers: 1,
        thermalState: 'hot',
      );

      expect(metrics.decoderCount, 2);
      expect(metrics.hardwareDecoderCount, 1);
      expect(metrics.memoryBytes, 1048576);
      expect(metrics.bandwidthMbps, 3.5);
      expect(metrics.activePlayers, 3);
      expect(metrics.preloadingPlayers, 1);
      expect(metrics.thermalState, 'hot');
    });

    test('of stamps the caller timestamp and of(null) clears it', () {
      final moment = DateTime(2026, 6);

      final stamped = ResourceMetrics.of(timestamp: moment);

      expect(stamped.timestamp, moment);
      // of owns the timestamp row outright: naming null clears it.
      expect(ResourceMetrics.of(timestamp: moment).rebuild((b) => b..timestamp = null).timestamp, isNull);
    });

    test('the derived rows read their counters', () {
      expect(ResourceMetrics.of(memoryBytes: 1048576).memoryMB, 1.0);
      expect(ResourceMetrics.of(decoderCount: 1).hasDecoder, isTrue);
      expect(ResourceMetrics.of().hasDecoder, isFalse);
      expect(ResourceMetrics.of(hardwareDecoderCount: 1).hasHardwareDecoder, isTrue);
      expect(ResourceMetrics.of(hardwareDecoderCount: 2).hasHardwareDecoder, isTrue);
      expect(ResourceMetrics.of(activePlayers: 1).hasActivePlayers, isTrue);
      expect(ResourceMetrics.of(preloadingPlayers: 2).hasPreload, isTrue);
      expect(ResourceMetrics.of().hasPreload, isFalse);
    });

    test('two samples with the same rows are one value', () {
      expect(
        ResourceMetrics.of(decoderCount: 2, memoryBytes: 10),
        ResourceMetrics.of(decoderCount: 2, memoryBytes: 10),
      );
      expect(ResourceMetrics.of(decoderCount: 2), isNot(ResourceMetrics.of(decoderCount: 3)));
    });
  });

  group('ResourceState', () {
    test('the initial state is enabled and idle', () {
      final state = ResourceState.initial;

      expect(state.metrics, ResourceMetrics.empty);
      expect(state.pressure, ResourcePressure.none);
      expect(state.enabled, isTrue);
      expect(state.releasing, isFalse);
      expect(state.degraded, isFalse);
      expect(state.timestamp, isNull);
      expect(state.isIdle, isTrue);
      expect(state.hasPressure, isFalse);
      expect(state.isEmergency, isFalse);
    });

    test('of replaces only the rows it names', () {
      final state = ResourceState.of(pressure: ResourcePressure.warning, degraded: true);

      expect(state.pressure, ResourcePressure.warning);
      expect(state.degraded, isTrue);
      expect(state.enabled, isTrue); // kept from defaults
      expect(state.releasing, isFalse);
      expect(state.metrics, ResourceMetrics.empty);
    });

    test('the derived rows borrow the pressure ladder', () {
      final warning = ResourceState.of(pressure: ResourcePressure.warning);

      expect(warning.hasPressure, isTrue);
      expect(warning.shouldRelease, isFalse);
      expect(warning.shouldStopPreload, isFalse);
      expect(warning.shouldReduceQuality, isTrue);

      final critical = ResourceState.of(pressure: ResourcePressure.critical);

      expect(critical.shouldStopPreload, isTrue);
      expect(critical.shouldRelease, isFalse);

      final emergency = ResourceState.of(pressure: ResourcePressure.emergency);

      expect(emergency.isEmergency, isTrue);
      expect(emergency.shouldRelease, isTrue);
    });

    test('release walks on and off', () {
      final releasing = ResourceState.initial.startRelease();

      expect(releasing.releasing, isTrue);
      expect(releasing.isIdle, isFalse);

      expect(releasing.finishRelease().releasing, isFalse);
    });

    test('degraded mode toggles without touching release', () {
      final degraded = ResourceState.initial.enableDegradedMode();

      expect(degraded.degraded, isTrue);
      expect(degraded.releasing, isFalse);
      expect(degraded.disableDegradedMode().degraded, isFalse);
    });

    test('copyWith replaces the rows it names and cannot clear the stamp', () {
      final moment = DateTime(2026, 6);
      final state = ResourceState.of(pressure: ResourcePressure.critical, timestamp: moment);

      final moved = state.copyWith(pressure: ResourcePressure.none, releasing: true);

      expect(moved.pressure, ResourcePressure.none);
      expect(moved.releasing, isTrue);
      expect(moved.timestamp, moment); // kept
      expect(state.copyWith(), state);

      // Declaration shape: copyWith has no clearing path for the stamp —
      // a fresh ResourceState.of(timestamp: null) is how a state resets it.
      expect(moved.timestamp, isNotNull);
    });

    test('two states with the same rows are one value', () {
      expect(ResourceState.of(degraded: true), ResourceState.of(degraded: true));
      expect(ResourceState.of(degraded: true), isNot(ResourceState.of()));
    });
  });

  group('BandwidthBudget', () {
    test('the default thresholds stack warning under critical under max', () {
      final budget = BandwidthBudget.of();

      expect(budget.maxMbps, 20.0);
      expect(budget.warningMbps, 15.0);
      expect(budget.criticalMbps, 18.0);
      expect(budget.enabled, isTrue);
    });

    test('the ladder answers at its thresholds inclusive', () {
      final budget = BandwidthBudget.of();

      expect(budget.isWarning(14.9), isFalse);
      expect(budget.isWarning(15), isTrue);
      expect(budget.isCritical(17.9), isFalse);
      expect(budget.isCritical(18), isTrue);
      expect(budget.isExceeded(19.9), isFalse);
      expect(budget.isExceeded(20), isTrue);
    });

    test('a disabled budget answers false to every gate', () {
      final budget = BandwidthBudget.of(enabled: false);

      expect(budget.isWarning(100), isFalse);
      expect(budget.isCritical(100), isFalse);
      expect(budget.isExceeded(100), isFalse);
    });

    test('remaining floors at zero and never reads the enabled flag', () {
      final budget = BandwidthBudget.of();

      expect(budget.remainingMbps(12), 8.0);
      expect(budget.remainingMbps(20), 0.0);
      expect(budget.remainingMbps(25), 0.0);
      // Declaration shape: remaining is arithmetic — the enforcement gates
      // consult enabled, this helper does not, and the manager exposing it
      // delegates the same arithmetic.
      expect(BandwidthBudget.of(enabled: false).remainingMbps(5), 15.0);
    });

    test('two budgets with the same rows are one value', () {
      expect(BandwidthBudget.of(maxMbps: 50), BandwidthBudget.of(maxMbps: 50));
      expect(BandwidthBudget.of(maxMbps: 50), isNot(BandwidthBudget.of()));
    });
  });

  group('ResourceSnapshot', () {
    test('empty snapshots the initial state now', () {
      final moment = DateTime(2026, 6);

      final snapshot = withClock(Clock.fixed(moment), ResourceSnapshot.empty);

      expect(snapshot.state, ResourceState.initial);
      expect(snapshot.createdAt, moment);
    });

    test('fromState stamps the clock time', () {
      final moment = DateTime(2026, 3);
      final state = ResourceState.of(pressure: ResourcePressure.critical);

      final snapshot = withClock(Clock.fixed(moment), () => ResourceSnapshot.fromState(state));

      expect(snapshot.state, state);
      expect(snapshot.createdAt, moment);
    });

    test('the delegates read their state', () {
      final metrics = ResourceMetrics.of(decoderCount: 2, memoryBytes: 2048, bandwidthMbps: 4);
      final snapshot = ResourceSnapshot.of(
        state: ResourceState.of(
          metrics: metrics,
          pressure: ResourcePressure.emergency,
          degraded: true,
          releasing: true,
        ),
        createdAt: DateTime(2026),
      );

      expect(snapshot.metrics, metrics);
      expect(snapshot.pressure, ResourcePressure.emergency);
      expect(snapshot.hasPressure, isTrue);
      expect(snapshot.isEmergency, isTrue);
      expect(snapshot.isDegraded, isTrue);
      expect(snapshot.isReleasing, isTrue);
      expect(snapshot.decoderCount, 2);
      expect(snapshot.memoryBytes, 2048);
      expect(snapshot.bandwidthMbps, 4.0);
    });

    test('samePressure compares levels and usageChanged compares counters', () {
      final a = ResourceSnapshot.of(
        state: ResourceState.of(pressure: ResourcePressure.warning),
        createdAt: DateTime(2026),
      );
      final sameLevel = ResourceSnapshot.of(
        state: ResourceState.of(pressure: ResourcePressure.warning, degraded: true),
        createdAt: DateTime(2027),
      );
      final otherMetrics = ResourceSnapshot.of(
        state: ResourceState.of(pressure: ResourcePressure.warning, metrics: ResourceMetrics.of(activePlayers: 1)),
        createdAt: DateTime(2026),
      );

      expect(a.samePressure(sameLevel), isTrue);
      expect(a.samePressure(otherMetrics), isTrue);
      expect(a.usageChanged(sameLevel), isFalse); // same empty metrics
      expect(a.usageChanged(otherMetrics), isTrue);
    });

    test('two snapshots with the same rows are one value', () {
      expect(
        ResourceSnapshot.of(state: ResourceState.initial, createdAt: DateTime(2026)),
        ResourceSnapshot.of(state: ResourceState.initial, createdAt: DateTime(2026)),
      );
      expect(
        ResourceSnapshot.of(state: ResourceState.initial, createdAt: DateTime(2026)),
        isNot(ResourceSnapshot.of(state: ResourceState.initial, createdAt: DateTime(2027))),
      );
    });
  });

  group('ResourcePressureSnapshot', () {
    test('of carries the level and the stamp', () {
      final moment = DateTime(2026, 6);
      final snapshot = ResourcePressureSnapshot.of(pressure: ResourcePressure.emergency, timestamp: moment);

      expect(snapshot.pressure, ResourcePressure.emergency);
      expect(snapshot.timestamp, moment);
      expect(snapshot.hasPressure, isTrue);
      expect(snapshot.isEmergency, isTrue);

      final calm = ResourcePressureSnapshot.of(pressure: ResourcePressure.none, timestamp: moment);

      expect(calm.hasPressure, isFalse);
      expect(calm.isEmergency, isFalse);
    });

    test('two snapshots with the same rows are one value', () {
      expect(
        ResourcePressureSnapshot.of(pressure: ResourcePressure.none, timestamp: DateTime(2026)),
        ResourcePressureSnapshot.of(pressure: ResourcePressure.none, timestamp: DateTime(2026)),
      );
    });
  });
}
