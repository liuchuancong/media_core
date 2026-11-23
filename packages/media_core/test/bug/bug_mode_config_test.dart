import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/bug/bug_mode.dart';
import 'package:media_core/src/bug/bug_mode_config.dart';

BugModeConfig _config({BugMode? mode, bool enabled = true, bool allowRandom = false}) {
  return BugModeConfig(mode: mode ?? BugMode.normal, enabled: enabled, allowRandomFaults: allowRandom);
}

void main() {
  group('BugModeConfig presets', () {
    test('the disabled preset injects nothing', () {
      const preset = BugModeConfig.disabled;

      expect(preset.isActive, isFalse);
      expect(preset.enabled, isFalse);
      expect(preset.canSchedule, isFalse);
      expect(preset.canStartConcurrentFault, isFalse);
      expect(preset.canInjectDeterministicFaults, isFalse);
    });

    test('the safe preset only allows deterministic faults one at a time', () {
      const preset = BugModeConfig.safe;

      expect(preset.isActive, isTrue);
      expect(preset.canInjectDeterministicFaults, isTrue);
      expect(preset.canInjectRandomFaults, isFalse);
      expect(preset.canInjectDisruptiveFaults, isFalse);
      expect(preset.canInjectStressFaults, isFalse);
      expect(preset.canInjectChaosFaults, isFalse);
      expect(preset.isSafeConfiguration, isTrue);
      expect(preset.maxConcurrentFaults, 1);
    });

    test('the normal preset adds random faults and one more lane', () {
      const preset = BugModeConfig.normal;

      expect(preset.canInjectRandomFaults, isTrue);
      expect(preset.canInjectDisruptiveFaults, isFalse);
      expect(preset.maxConcurrentFaults, 2);
      expect(preset.isSafeConfiguration, isFalse);
    });

    test('the aggressive preset adds disruptive and stress lanes', () {
      const preset = BugModeConfig.aggressive;

      expect(preset.canInjectDisruptiveFaults, isTrue);
      expect(preset.canInjectStressFaults, isTrue);
      expect(preset.canInjectChaosFaults, isFalse);
      expect(preset.maxConcurrentFaults, 4);
      expect(preset.maxScheduledFaults, 500);
      expect(preset.isStressConfiguration, isTrue);
    });

    test('the chaos preset opens every lane', () {
      const preset = BugModeConfig.chaos;

      expect(preset.canInjectChaosFaults, isTrue);
      expect(preset.maxConcurrentFaults, 8);
      expect(preset.maxScheduledFaults, 1000);
      expect(preset.isChaosConfiguration, isTrue);
    });
  });

  group('BugModeConfig activation', () {
    test('activation needs both the switch and a non-disabled mode', () {
      expect(_config(enabled: false).isActive, isFalse);
      expect(_config(mode: BugMode.disabled).isActive, isFalse);
      expect(_config(mode: BugMode.safe).isActive, isTrue);
    });

    test('the permission rows need the mode row as well as the switch', () {
      // allowRandomFaults on a safe mode stays dead: the mode refuses it.
      final safeWithSwitch = _config(mode: BugMode.safe, allowRandom: true);
      expect(safeWithSwitch.allowRandomFaults, isTrue);
      expect(safeWithSwitch.canInjectRandomFaults, isFalse);

      final normalWithSwitch = _config(allowRandom: true);
      expect(normalWithSwitch.canInjectRandomFaults, isTrue);
    });

    test('schedule and concurrent lanes answer their own limits', () {
      final config = _config().copyWith(maxScheduledFaults: 0, maxConcurrentFaults: 0);

      expect(config.canSchedule, isFalse);
      expect(config.canStartConcurrentFault, isFalse);

      expect(_config().copyWith(maxScheduledFaults: 5).canSchedule, isTrue);
      expect(_config().copyWith(maxConcurrentFaults: 5).canStartConcurrentFault, isTrue);
    });

    test('the stress and chaos descriptions read the switches and the mode', () {
      expect(_config(mode: BugMode.normal).isStressConfiguration, isFalse);
      expect(_config(mode: BugMode.aggressive).isStressConfiguration, isTrue);
      expect(_config(mode: BugMode.chaos).isChaosConfiguration, isTrue);
      // A dormant chaos switch still describes the configuration.
      expect(_config(enabled: false).copyWith(allowChaosFaults: true).isChaosConfiguration, isTrue);
    });
  });

  group('BugModeConfig surgery', () {
    test('enable and disable answer themselves when already set', () {
      final on = _config();
      final off = _config(enabled: false);

      expect(on.enable(), same(on));
      expect(off.disable(), same(off));
      expect(off.enable().enabled, isTrue);
      expect(on.disable().enabled, isFalse);
    });

    test('withMode only changes the mode', () {
      final config = _config(allowRandom: true);

      final switched = config.withMode(BugMode.chaos);

      expect(switched.mode, BugMode.chaos);
      expect(switched.allowRandomFaults, isTrue);
    });

    test('the as family hands back the presets, dropping local edits', () {
      final config = _config().copyWith(maxConcurrentFaults: 9);

      expect(config.asSafe(), BugModeConfig.safe);
      expect(config.asDisabled(), BugModeConfig.disabled);
      expect(config.asNormal(), BugModeConfig.normal);
      expect(config.asAggressive(), BugModeConfig.aggressive);
      expect(config.asChaos(), BugModeConfig.chaos);
    });

    test('copyWith replaces only the fields it names', () {
      final base = _config(allowRandom: true);

      final tuned = base.copyWith(allowStressFaults: true, maxConcurrentFaults: 3);

      expect(tuned.allowStressFaults, isTrue);
      expect(tuned.maxConcurrentFaults, 3);
      expect(tuned.allowRandomFaults, isTrue);
      expect(tuned.mode, base.mode);
    });

    test('two configurations with the same fields are equal', () {
      final a = _config(allowRandom: true);
      final b = _config(allowRandom: true);

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });
  });

  group('BugModeConfig validation', () {
    test('a well-formed configuration reports no errors', () {
      expect(_config().validate(), isEmpty);
      expect(BugModeConfig.safe.validate(), isEmpty);
    });

    test('negative limits are reported', () {
      final errors = _config().copyWith(maxConcurrentFaults: -1, maxScheduledFaults: -2).validate();

      expect(errors, hasLength(2));
      expect(errors[0], contains('maxConcurrentFaults'));
      expect(errors[1], contains('maxScheduledFaults'));
    });

    test('an enabled configuration refuses the disabled mode', () {
      final errors = _config(mode: BugMode.disabled).validate();

      expect(errors, hasLength(1));
      expect(errors.single, contains('BugMode.disabled'));
    });

    test('a safe configuration refuses more than one lane', () {
      final errors = BugModeConfig.safe.copyWith(maxConcurrentFaults: 2).validate();

      expect(errors, hasLength(1));
      expect(errors.single, contains('at most'));
    });

    test('validateOrThrow turns the errors into a StateError', () {
      expect(() => _config(mode: BugMode.disabled).validateOrThrow(), throwsStateError);
    });
  });

  group('BugModeConfig diagnostics', () {
    test('toString spells the whole configuration out', () {
      final text = _config(allowRandom: true).toString();

      expect(text, startsWith('BugModeConfig('));
      expect(text, contains('mode: BugMode(normal)'));
      expect(text, contains('allowRandomFaults: true'));
      expect(text, contains('maxConcurrentFaults: 1'));
    });
  });
}
