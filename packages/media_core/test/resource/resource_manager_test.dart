import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/models/resource/library.dart';
import 'package:media_core/src/policy/resource/resource_policy.dart';
import 'package:media_core/src/resource/library.dart';

void main() {
  group('DecoderBudget', () {
    test('the default allows four decoders, two hardware, software fallback', () {
      const budget = DecoderBudget();

      expect(budget.enabled, isTrue);
      expect(budget.maxDecoderCount, 4);
      expect(budget.maxHardwareDecoderCount, 2);
      expect(budget.allowSoftwareFallback, isTrue);
    });

    test('a disabled budget allows everything', () {
      const budget = DecoderBudget(enabled: false);

      expect(budget.canAllocateDecoder(999), isTrue);
      expect(budget.canAllocateHardwareDecoder(999), isTrue);
      expect(budget.isExhausted(999), isFalse);
      expect(budget.isHardwareExhausted(999), isFalse);
    });

    test('the capacity checks answer at their caps', () {
      const budget = DecoderBudget();

      expect(budget.canAllocateDecoder(3), isTrue);
      expect(budget.canAllocateDecoder(4), isFalse);
      expect(budget.canAllocateHardwareDecoder(1), isTrue);
      expect(budget.canAllocateHardwareDecoder(2), isFalse);
      expect(budget.isExhausted(4), isTrue);
      expect(budget.isHardwareExhausted(2), isTrue);
    });

    test('remaining floors at zero', () {
      const budget = DecoderBudget();

      expect(budget.remainingDecoderCount(3), 1);
      expect(budget.remainingDecoderCount(5), 0);
      expect(budget.remainingHardwareDecoderCount(1), 1);
      expect(budget.remainingHardwareDecoderCount(3), 0);
    });

    test('copyWith replaces the rows it names', () {
      const budget = DecoderBudget();

      final raised = budget.copyWith(maxDecoderCount: 8);

      expect(raised.maxDecoderCount, 8);
      expect(raised.maxHardwareDecoderCount, 2);
      expect(raised.allowSoftwareFallback, isTrue);
      // Plain class: identity, not value equality.
      expect(raised, isNot(same(budget)));
    });
  });

  group('DecoderManager', () {
    test('a fresh manager is empty and pressureless', () {
      final manager = DecoderManager(budget: const DecoderBudget());

      expect(manager.decoderCount, 0);
      expect(manager.hardwareDecoderCount, 0);
      expect(manager.canAllocate, isTrue);
      expect(manager.canAllocateHardware, isTrue);
      expect(manager.pressure, ResourcePressure.none);
      expect(manager.hasPressure, isFalse);
      expect(manager.owners, isEmpty);
    });

    test('acquire seats hardware decoders while slots last', () {
      final manager = DecoderManager(budget: const DecoderBudget());

      expect(manager.acquire('a'), isTrue);
      expect(manager.acquire('b'), isTrue);
      expect(manager.hardwareDecoderCount, 2);
      expect(manager.decoderCount, 2);

      // Hardware exhausted: the third owner falls back to software.
      expect(manager.acquire('c'), isTrue);
      expect(manager.decoderCount, 3);
      expect(manager.hardwareDecoderCount, 2);
      expect(manager.contains('c'), isTrue);
    });

    test('acquire refuses when the decoder budget is full', () {
      final manager = DecoderManager(budget: const DecoderBudget(maxDecoderCount: 2));

      expect(manager.acquire('a'), isTrue);
      expect(manager.acquire('b'), isTrue);
      expect(manager.acquire('c'), isFalse);
      expect(manager.decoderCount, 2);
      expect(manager.pressure, ResourcePressure.critical);
    });

    test('a full hardware budget with fallback off refuses instead of downgrading', () {
      final manager = DecoderManager(
        budget: const DecoderBudget(maxHardwareDecoderCount: 1, allowSoftwareFallback: false),
      );

      expect(manager.acquire('a'), isTrue); // the one hardware seat
      expect(manager.acquire('b'), isFalse); // no seat, no fallback
      // The refused owner never entered the ledger, so the decoder budget
      // is not full — what is exhausted is the hardware tier, which maps
      // to warning.
      expect(manager.pressure, ResourcePressure.warning);
    });

    test('re-acquiring an owner is a quiet true that upgrades nothing', () {
      final manager = DecoderManager(budget: const DecoderBudget(maxHardwareDecoderCount: 1));

      expect(manager.acquire('a'), isTrue);
      expect(manager.acquire('b'), isTrue); // software fallback seat

      // 'b' re-acquires as hardware — but it holds a software seat, and the
      // idempotent early-return means no hardware upgrade and no double count.
      expect(manager.acquire('b'), isTrue);
      expect(manager.decoderCount, 2);
      expect(manager.hardwareDecoderCount, 1);
    });

    test('release removes the owner and its hardware marker', () {
      final manager = DecoderManager(budget: const DecoderBudget())
        ..acquire('a')
        ..acquire('b');

      expect(manager.release('a'), isTrue);
      expect(manager.release('a'), isFalse); // second release: nothing to remove
      expect(manager.release('ghost'), isFalse);
      expect(manager.decoderCount, 1);
      expect(manager.owners, {'b'});
    });

    test('clear empties both ledgers at once', () {
      final manager = DecoderManager(budget: const DecoderBudget())
        ..acquire('a')
        ..acquire('b')
        ..clear();

      expect(manager.decoderCount, 0);
      expect(manager.hardwareDecoderCount, 0);
    });

    test('owners is a read-only view over the live ledger', () {
      final manager = DecoderManager(budget: const DecoderBudget());
      final owners = manager.owners;

      manager.acquire('a');

      // Declaration shape: the view guards against caller mutation but rides
      // the live set — a snapshot it is not.
      expect(owners, {'a'});
      expect(() => owners.add('b'), throwsUnsupportedError);
    });

    test('pressure reads none, then warning, then critical', () {
      final manager = DecoderManager(budget: const DecoderBudget(maxDecoderCount: 3, maxHardwareDecoderCount: 1));

      expect(manager.pressure, ResourcePressure.none);

      manager
        ..acquire('a')
        ..acquire('b'); // fell back to software

      expect(manager.canAllocateHardware, isFalse);
      expect(manager.pressure, ResourcePressure.warning);

      manager.acquire('c'); // decoder budget now full (3/3)

      expect(manager.canAllocate, isFalse);
      expect(manager.pressure, ResourcePressure.critical);
    });

    test('a disabled budget silences pressure while allocations flow', () {
      final manager = DecoderManager(budget: const DecoderBudget(enabled: false));

      for (var i = 0; i < 5; i++) {
        expect(manager.acquire('p$i'), isTrue);
      }

      expect(manager.decoderCount, 5);
      expect(manager.pressure, ResourcePressure.none);
    });

    test('snapshot copies the counters', () {
      final manager = DecoderManager(budget: const DecoderBudget())..acquire('a');

      final snapshot = manager.snapshot();

      expect(snapshot.decoderCount, 1);
      expect(snapshot.hardwareDecoderCount, 1);
      expect(snapshot.hasDecoder, isTrue);
      expect(snapshot.hasHardwareDecoder, isTrue);
    });
  });

  group('BandwidthManager', () {
    test('a fresh manager sits at zero pressure', () {
      final manager = BandwidthManager(budget: BandwidthBudget.of());

      expect(manager.currentMbps, 0);
      expect(manager.pressure, ResourcePressure.none);
      expect(manager.hasPressure, isFalse);
      expect(manager.exceeded, isFalse);
      expect(manager.shouldReduceQuality, isFalse);
    });

    test('updateUsage clamps negatives to zero', () {
      final manager = BandwidthManager(budget: BandwidthBudget.of())..updateUsage(-5);

      expect(manager.currentMbps, 0);

      manager.updateUsage(16);

      expect(manager.currentMbps, 16);
    });

    test('addUsage ignores nothing-positive and accumulates the rest', () {
      final manager = BandwidthManager(budget: BandwidthBudget.of())
        ..addUsage(0)
        ..addUsage(-1);
      expect(manager.currentMbps, 0);

      manager
        ..addUsage(10)
        ..addUsage(6);

      expect(manager.currentMbps, 16);
    });

    test('removeUsage floors at zero', () {
      final manager = BandwidthManager(budget: BandwidthBudget.of())
        ..updateUsage(8)
        ..removeUsage(3);
      expect(manager.currentMbps, 5);

      manager.removeUsage(99);
      expect(manager.currentMbps, 0);

      manager.removeUsage(-1); // nothing-positive: ignored
      expect(manager.currentMbps, 0);
    });

    test('the pressure ladder climbs warning, critical, emergency', () {
      final manager = BandwidthManager(budget: BandwidthBudget.of())..updateUsage(15);
      expect(manager.pressure, ResourcePressure.warning);

      manager.updateUsage(18);
      expect(manager.pressure, ResourcePressure.critical);
      expect(manager.shouldReduceQuality, isTrue);

      manager.updateUsage(20);
      expect(manager.pressure, ResourcePressure.emergency);
      expect(manager.exceeded, isTrue);
      expect(manager.shouldReduceQuality, isTrue);
    });

    test('a disabled budget silences the ladder but not the accounting', () {
      final manager = BandwidthManager(budget: BandwidthBudget.of(enabled: false))..updateUsage(999);

      expect(manager.currentMbps, 999);
      expect(manager.pressure, ResourcePressure.none);
      expect(manager.exceeded, isFalse);
    });

    test('remaining delegates the budget arithmetic', () {
      final manager = BandwidthManager(budget: BandwidthBudget.of())..updateUsage(14);

      expect(manager.remainingMbps, 6.0);
    });

    test('clear resets the accounting and the pressure', () {
      final manager = BandwidthManager(budget: BandwidthBudget.of())
        ..updateUsage(25)
        ..clear();

      expect(manager.currentMbps, 0);
      expect(manager.pressure, ResourcePressure.none);
    });

    test('snapshot freezes the reading and the level', () {
      final manager = BandwidthManager(budget: BandwidthBudget.of())..updateUsage(16);

      final snapshot = manager.snapshot();

      expect(snapshot.bandwidthMbps, 16);
      expect(snapshot.pressure, ResourcePressure.warning);
      expect(snapshot.hasPressure, isTrue);

      manager.updateUsage(1);

      expect(snapshot.bandwidthMbps, 16); // frozen
    });
  });

  group('ThermalManager', () {
    test('a fresh manager is normal', () {
      final manager = ThermalManager();

      expect(manager.state, ThermalState.normal);
      expect(manager.pressure, ResourcePressure.none);
      expect(manager.hasPressure, isFalse);
      expect(manager.requiresReduction, isFalse);
      expect(manager.isCritical, isFalse);
    });

    test('the initial state can start warm', () {
      final manager = ThermalManager(initialState: ThermalState.warm);

      expect(manager.state, ThermalState.warm);
      expect(manager.hasPressure, isTrue);
    });

    test('the state maps one rung up the pressure ladder per step', () {
      final manager = ThermalManager()..state = ThermalState.warm;
      expect(manager.pressure, ResourcePressure.warning);

      manager.state = ThermalState.hot;
      expect(manager.pressure, ResourcePressure.critical);
      expect(manager.requiresReduction, isTrue);

      manager.state = ThermalState.critical;
      expect(manager.pressure, ResourcePressure.emergency);
      expect(manager.isCritical, isTrue);
    });

    test('reset returns to normal', () {
      final manager = ThermalManager(initialState: ThermalState.hot)..reset();

      expect(manager.state, ThermalState.normal);
      expect(manager.pressure, ResourcePressure.none);
    });

    test('snapshot freezes the reading and the level', () {
      final manager = ThermalManager()..state = ThermalState.hot;

      final snapshot = manager.snapshot();

      expect(snapshot.state, ThermalState.hot);
      expect(snapshot.pressure, ResourcePressure.critical);
      expect(snapshot.hasPressure, isTrue);
      expect(snapshot.isCritical, isFalse);

      manager.reset();

      expect(snapshot.state, ThermalState.hot); // frozen
    });
  });

  group('ResourceManager', () {
    DecoderManager makeDecoders() => DecoderManager(budget: const DecoderBudget());

    BandwidthManager makeBandwidth() => BandwidthManager(budget: BandwidthBudget.of());

    ThermalManager makeThermal([ThermalState state = ThermalState.normal]) => ThermalManager(initialState: state);

    ResourceManager makeManager({
      DecoderManager? decoders,
      MemoryManager? memory,
      BandwidthManager? bandwidth,
      ThermalManager? thermal,
      ResourcePolicy policy = const ResourcePolicy(),
    }) {
      return ResourceManager(
        policy: policy,
        decoderManager: decoders ?? makeDecoders(),
        memoryManager: memory ?? MemoryManager(),
        bandwidthManager: bandwidth ?? makeBandwidth(),
        thermalManager: thermal ?? makeThermal(),
      );
    }

    test('initialize publishes the initial idle snapshot', () async {
      final manager = makeManager();

      final snapshots = <ResourceSnapshot>[];
      final subscription = manager.snapshots.listen(snapshots.add);

      await manager.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(snapshots, hasLength(1));
      expect(snapshots.single.pressure, ResourcePressure.none);
      expect(snapshots.single.state.isIdle, isTrue);

      await subscription.cancel();
      await manager.dispose();
    });

    test('update folds the four managers into one state and one snapshot', () async {
      final decoders = makeDecoders();
      final memory = MemoryManager();
      final bandwidth = makeBandwidth();
      final thermal = makeThermal();
      final manager = makeManager(decoders: decoders, memory: memory, bandwidth: bandwidth, thermal: thermal);

      decoders.acquire('a');
      memory.updateUsage(100);
      bandwidth.updateUsage(16); // warning
      thermal.state = ThermalState.warm; // warning

      final snapshots = <ResourceSnapshot>[];
      final subscription = manager.snapshots.listen(snapshots.add);

      manager.update();
      await Future<void>.delayed(Duration.zero);

      final state = manager.state;

      expect(state.metrics.decoderCount, 1);
      expect(state.metrics.hardwareDecoderCount, 1);
      expect(state.metrics.memoryBytes, 100);
      expect(state.metrics.bandwidthMbps, 16);
      expect(state.metrics.thermalState, 'warm');
      expect(state.metrics.timestamp, isNotNull);
      // The strongest pressure wins: thermal and bandwidth both warn.
      expect(state.pressure, ResourcePressure.warning);
      expect(state.degraded, isTrue); // shouldReduceQuality

      expect(snapshots, hasLength(1));
      expect(snapshots.single.pressure, ResourcePressure.warning);

      await subscription.cancel();
      await manager.dispose();
    });

    test('the emergency channel escalates from any manager', () async {
      final bandwidth = makeBandwidth();
      final manager = makeManager(bandwidth: bandwidth);

      bandwidth.updateUsage(25); // over the 20 cap

      manager.update();

      expect(manager.state.pressure, ResourcePressure.emergency);
      expect(manager.state.shouldRelease, isTrue);
      expect(manager.state.shouldStopPreload, isTrue);
      expect(manager.snapshot.isEmergency, isTrue);
      await manager.dispose();
    });

    test('a disabled policy makes update a quiet no-op', () async {
      final bandwidth = makeBandwidth();
      final manager = makeManager(bandwidth: bandwidth, policy: const ResourcePolicy(enabled: false));

      final snapshots = <ResourceSnapshot>[];
      final subscription = manager.snapshots.listen(snapshots.add);

      bandwidth.updateUsage(16);
      manager.update();
      await Future<void>.delayed(Duration.zero);

      expect(manager.state.metrics.bandwidthMbps, 0); // never collected
      expect(manager.state.pressure, ResourcePressure.none);
      // update() was the only publisher call here and it was skipped: no
      // snapshot ever reached the stream.
      expect(snapshots, isEmpty);

      await subscription.cancel();
      await manager.dispose();
    });

    test('release walks releasing true then false and clears its children', () async {
      final decoders = makeDecoders();
      final memory = MemoryManager();
      final bandwidth = makeBandwidth();
      final manager = makeManager(decoders: decoders, memory: memory, bandwidth: bandwidth);

      decoders.acquire('a');
      memory.updateUsage(500);
      bandwidth.updateUsage(16);

      final snapshots = <ResourceSnapshot>[];
      final subscription = manager.snapshots.listen(snapshots.add);

      await manager.release();
      await Future<void>.delayed(Duration.zero);

      expect(decoders.decoderCount, 0);
      expect(memory.memoryBytes, 0);
      // Declaration shape: release clears the decoder and memory ledgers;
      // bandwidth and thermal readings survive — the network and the SoC
      // still hold those numbers, only the manager's own books are wiped.
      expect(bandwidth.currentMbps, 16);

      expect(snapshots, hasLength(2));
      expect(snapshots[0].isReleasing, isTrue);
      expect(snapshots[1].isReleasing, isFalse);
      expect(manager.state.releasing, isFalse);

      await subscription.cancel();
      await manager.dispose();
    });

    test('degraded mode toggles and publishes', () async {
      final manager = makeManager();

      final snapshots = <ResourceSnapshot>[];
      final subscription = manager.snapshots.listen(snapshots.add);

      manager.enterDegradedMode();
      expect(manager.state.degraded, isTrue);

      manager.leaveDegradedMode();
      expect(manager.state.degraded, isFalse);

      await Future<void>.delayed(Duration.zero);
      expect(snapshots, hasLength(2));
      expect(snapshots[0].isDegraded, isTrue);
      expect(snapshots[1].isDegraded, isFalse);

      await subscription.cancel();
      await manager.dispose();
    });

    test('reset restores the initial state and publishes it', () async {
      final manager = makeManager()
        ..enterDegradedMode()
        ..update();

      final snapshots = <ResourceSnapshot>[];
      final subscription = manager.snapshots.listen(snapshots.add);

      manager.reset();
      await Future<void>.delayed(Duration.zero);

      expect(manager.state, ResourceState.initial);
      expect(snapshots, hasLength(1));
      expect(snapshots.single.state.isIdle, isTrue);

      await subscription.cancel();
      await manager.dispose();
    });

    test('a disposed manager stops publishing but still answers its state', () async {
      final manager = makeManager();

      final snapshots = <ResourceSnapshot>[];
      final subscription = manager.snapshots.listen(snapshots.add);

      manager.update();
      await Future<void>.delayed(Duration.zero);
      await manager.dispose();

      manager.update(); // after dispose: state still folds, nothing is published

      await subscription.cancel(); // the pre-dispose listener

      expect(snapshots, hasLength(1)); // no publish past close
      expect(manager.state.metrics.timestamp, isNotNull); // the fold happened

      final lateSubscription = manager.snapshots.listen((_) {});
      await Future<void>.delayed(Duration.zero);
      await lateSubscription.cancel(); // subscribing to a closed broadcast: ends immediately
    });
  });
}
