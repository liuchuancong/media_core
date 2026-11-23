import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/resource/library.dart';

void main() {
  group('ResourcePressure', () {
    test('the four levels answer their own names', () {
      expect(ResourcePressure.none.label, 'none');
      expect(ResourcePressure.warning.label, 'warning');
      expect(ResourcePressure.critical.label, 'critical');
      expect(ResourcePressure.emergency.label, 'emergency');
      expect(ResourcePressure.critical.toString(), 'critical');
    });

    test('hasPressure starts at warning', () {
      expect(ResourcePressure.none.hasPressure, isFalse);
      expect(ResourcePressure.warning.hasPressure, isTrue);
      expect(ResourcePressure.critical.hasPressure, isTrue);
      expect(ResourcePressure.emergency.hasPressure, isTrue);
    });

    test('quality reduction is considered from warning up', () {
      expect(ResourcePressure.none.shouldReduceQuality, isFalse);
      expect(ResourcePressure.warning.shouldReduceQuality, isTrue);
      expect(ResourcePressure.critical.shouldReduceQuality, isTrue);
      expect(ResourcePressure.emergency.shouldReduceQuality, isTrue);
    });

    test('preload stops from critical up', () {
      expect(ResourcePressure.none.shouldStopPreload, isFalse);
      expect(ResourcePressure.warning.shouldStopPreload, isFalse);
      expect(ResourcePressure.critical.shouldStopPreload, isTrue);
      expect(ResourcePressure.emergency.shouldStopPreload, isTrue);
    });

    test('only emergency releases resources', () {
      expect(ResourcePressure.none.shouldReleaseResources, isFalse);
      expect(ResourcePressure.warning.shouldReleaseResources, isFalse);
      expect(ResourcePressure.critical.shouldReleaseResources, isFalse);
      expect(ResourcePressure.emergency.shouldReleaseResources, isTrue);
    });

    test('the priority ladder climbs one rung per level', () {
      expect(ResourcePressure.none.priority, 0);
      expect(ResourcePressure.warning.priority, 1);
      expect(ResourcePressure.critical.priority, 2);
      expect(ResourcePressure.emergency.priority, 3);

      expect(ResourcePressure.warning.isHigherThan(ResourcePressure.none), isTrue);
      expect(ResourcePressure.none.isHigherThan(ResourcePressure.warning), isFalse);
      expect(ResourcePressure.emergency.isHigherThan(ResourcePressure.emergency), isFalse);
    });

    test('max answers the stronger side and breaks ties by keeping the first', () {
      expect(ResourcePressure.max(ResourcePressure.none, ResourcePressure.emergency), ResourcePressure.emergency);
      expect(ResourcePressure.max(ResourcePressure.critical, ResourcePressure.none), ResourcePressure.critical);
      // Equal levels: the first argument wins — the caller's order decides
      // which vocabulary names the shared severity.
      expect(ResourcePressure.max(ResourcePressure.warning, ResourcePressure.warning), ResourcePressure.warning);
    });
  });

  group('ThermalState', () {
    test('the four states answer their own names', () {
      expect(ThermalState.normal.label, 'normal');
      expect(ThermalState.warm.label, 'warm');
      expect(ThermalState.hot.label, 'hot');
      expect(ThermalState.critical.label, 'critical');
      expect(ThermalState.hot.toString(), 'hot');
    });

    test('the limitation rows climb the ladder', () {
      expect(ThermalState.normal.isLimited, isFalse);
      expect(ThermalState.warm.isLimited, isTrue);
      expect(ThermalState.hot.isLimited, isTrue);

      expect(ThermalState.warm.requiresReduction, isFalse);
      expect(ThermalState.hot.requiresReduction, isTrue);
      expect(ThermalState.critical.requiresReduction, isTrue);

      expect(ThermalState.hot.isCritical, isFalse);
      expect(ThermalState.critical.isCritical, isTrue);
    });
  });

  group('MemoryPressureResourceBridge', () {
    test('the four memory levels map onto the resource ladder one for one', () {
      expect(MemoryPressure.normal.asResourcePressure, ResourcePressure.none);
      expect(MemoryPressure.elevated.asResourcePressure, ResourcePressure.warning);
      expect(MemoryPressure.critical.asResourcePressure, ResourcePressure.critical);
      expect(MemoryPressure.emergency.asResourcePressure, ResourcePressure.emergency);
    });

    test('a memory manager reads through the bridge as resource pressure', () {
      final manager = MemoryManager(
        budget: const MemoryBudget(maxBytes: 1000, warningThreshold: 0.5, criticalThreshold: 0.8),
      );

      expect(manager.resourcePressure, ResourcePressure.none);

      manager.updateUsage(600);

      expect(manager.resourcePressure, ResourcePressure.warning);

      manager.updateUsage(900);

      expect(manager.resourcePressure, ResourcePressure.critical);

      manager.updateUsage(1000);

      expect(manager.resourcePressure, ResourcePressure.emergency);
    });
  });

  group('ResourcePriority', () {
    test('the enum covers the four attention levels', () {
      expect(ResourcePriority.values, hasLength(4));
      expect(ResourcePriority.values.first, ResourcePriority.background);
      expect(ResourcePriority.values.last, ResourcePriority.interactive);
    });
  });
}
