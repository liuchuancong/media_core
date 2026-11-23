import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/bug/bug_mode.dart';
import 'package:media_core/src/bug/bug_mode_config.dart';
import 'package:media_core/src/bug/bug_mode_controller.dart';

void main() {
  group('BugModeController lifecycle', () {
    test('a fresh controller starts disabled and harmless', () {
      final controller = BugModeController();
      addTearDown(controller.dispose);

      expect(controller.isDisposed, isFalse);
      expect(controller.isActive, isFalse);
      expect(controller.isDisabled, isTrue);
      expect(controller.canSchedule, isFalse);
      expect(controller.canInjectDeterministicFaults, isFalse);
    });

    test('construction refuses a configuration that fails validation', () {
      final invalid = const BugModeConfig(mode: BugMode.normal, enabled: true).copyWith(maxConcurrentFaults: -1);

      expect(() => BugModeController(config: invalid), throwsStateError);
    });

    test('an enabled configuration refuses the disabled mode at construction', () {
      const invalid = BugModeConfig(enabled: true);

      expect(() => BugModeController(config: invalid), throwsStateError);
    });

    test('dispose closes the change stream and idempotes', () async {
      final controller = BugModeController();
      final changes = <BugModeConfig>[];
      final subscription = controller.onConfigChanged.listen(changes.add);
      addTearDown(subscription.cancel);

      await controller.dispose();
      await controller.dispose(); // idempotent

      expect(controller.isDisposed, isTrue);
      expect(controller.isActive, isFalse);
      expect(controller.maxConcurrentFaults, BugModeConfig.disabled.maxConcurrentFaults);
      await expectLater(controller.onConfigChanged, emitsDone);
    });
  });

  group('BugModeController configuration', () {
    test('setConfig replaces, validates and reports only real changes', () async {
      final controller = BugModeController();
      addTearDown(controller.dispose);

      final changes = <BugModeConfig>[];
      final subscription = controller.onConfigChanged.listen(changes.add);
      addTearDown(subscription.cancel);

      const next = BugModeConfig.safe;

      expect(controller.setConfig(next), same(next));
      expect(controller.config, same(next));
      expect(controller.isActive, isTrue);
      expect(controller.mode, BugMode.safe);

      // Give the broadcast stream a beat: an identical write must not emit.
      controller.setConfig(BugModeConfig.safe);
      await Future<void>.delayed(Duration.zero);

      expect(changes, [next]);
    });

    test('setConfig refuses an invalid configuration', () {
      final controller = BugModeController();
      addTearDown(controller.dispose);

      final invalid = BugModeConfig.normal.copyWith(maxConcurrentFaults: -1);

      expect(() => controller.setConfig(invalid), throwsStateError);
    });

    test('the mode helpers hand back the presets', () {
      final controller = BugModeController();
      addTearDown(controller.dispose);

      expect(controller.setSafeMode(), BugModeConfig.safe);
      expect(controller.setNormalMode(), BugModeConfig.normal);
      expect(controller.setAggressiveMode(), BugModeConfig.aggressive);
      expect(controller.setChaosMode(), BugModeConfig.chaos);
      expect(controller.isChaosConfiguration, isTrue);
    });

    test('enable refuses an enabled disabled-mode configuration', () {
      // The default config has mode disabled, so enabling the switch alone
      // would produce an invalid configuration and setConfig must refuse it.
      final controller = BugModeController();
      addTearDown(controller.dispose);

      expect(controller.enable, throwsStateError);
    });

    test('a non-disabled mode enables and disables cleanly', () {
      final controller = BugModeController(config: BugModeConfig.normal);
      addTearDown(controller.dispose);

      expect(controller.enable(), same(BugModeConfig.normal)); // already enabled
      expect(controller.disable().enabled, isFalse);
      expect(controller.isActive, isFalse);
      expect(controller.enable().enabled, isTrue);
      expect(controller.reset(), BugModeConfig.disabled);
      expect(controller.isDisabled, isTrue);
    });

    test('setMode swaps just the mode', () {
      final controller = BugModeController(config: BugModeConfig.normal);
      addTearDown(controller.dispose);

      expect(controller.setMode(BugMode.aggressive).mode, BugMode.aggressive);
      expect(controller.mode, BugMode.aggressive);
    });

    test('update rewrites through a callback', () {
      final controller = BugModeController();
      addTearDown(controller.dispose);

      final updated = controller.update((current) => current.copyWith(maxScheduledFaults: 7));

      expect(updated.maxScheduledFaults, 7);
      expect(controller.snapshot().maxScheduledFaults, 7);
    });

    test('the per-family switches flip their own row', () {
      final controller = BugModeController(config: BugModeConfig.normal);
      addTearDown(controller.dispose);

      expect(controller.setAllowDeterministicFaults(value: false).allowDeterministicFaults, isFalse);
      expect(controller.canInjectDeterministicFaults, isFalse);
      expect(controller.setAllowRandomFaults(value: false).canInjectRandomFaults, isFalse);
      expect(controller.setAllowDisruptiveFaults(value: true).allowDisruptiveFaults, isTrue);
      // The switch flips, but normal mode still refuses stress, so the
      // injectable answer stays no.
      expect(controller.setAllowStressFaults(value: true).allowStressFaults, isTrue);
      expect(controller.canInjectStressFaults, isFalse);
      expect(controller.setAllowChaosFaults(value: true).canInjectChaosFaults, isFalse); // mode is normal
    });

    test('the limits answer their own setters and refuse negatives', () {
      final controller = BugModeController();
      addTearDown(controller.dispose);

      expect(controller.setMaxConcurrentFaults(5).maxConcurrentFaults, 5);
      expect(controller.setMaxScheduledFaults(9).maxScheduledFaults, 9);
      expect(() => controller.setMaxConcurrentFaults(-1), throwsArgumentError);
      expect(() => controller.setMaxScheduledFaults(-1), throwsArgumentError);
    });

    test('reads and writes refuse a disposed controller', () async {
      final controller = BugModeController();

      await controller.dispose();

      expect(() => controller.setConfig(BugModeConfig.normal), throwsStateError);
      expect(controller.enable, throwsStateError);
      expect(controller.snapshot, throwsStateError);
      expect(() => controller.update((current) => current), throwsStateError);
      expect(controller.isActive, isFalse);
      expect(controller.canInjectDisruptiveFaults, isFalse);
      expect(controller.isSafeConfiguration, isFalse);
    });
  });
}
