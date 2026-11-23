import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/bug/bug_mode.dart';

void main() {
  group('BugMode lookup', () {
    test('every built-in mode resolves back to itself by value', () {
      for (final mode in BugMode.builtIns) {
        expect(BugMode.fromValue(mode.value), mode, reason: '${mode.value} must round-trip');
        expect(mode.isBuiltIn, isTrue);
      }
    });

    test('an unknown value becomes a custom mode that names itself', () {
      final mode = BugMode.fromValue('  soak  ');

      expect(mode.value, 'soak');
      expect(mode.name, 'soak');
      expect(mode.isCustom, isTrue);
    });

    test('a blank value has no mode at all', () {
      expect(() => BugMode.fromValue(' '), throwsArgumentError);
      expect(BugMode.tryParse(null), isNull);
      expect(BugMode.tryParse('  '), isNull);
    });

    test('tryParse turns any real value into a mode', () {
      expect(BugMode.tryParse('chaos'), BugMode.chaos);
      expect(BugMode.tryParse('soak')?.value, 'soak');
    });

    test('a custom mode refuses to shadow a built-in value', () {
      expect(() => BugMode.custom('safe'), throwsArgumentError);
    });

    test('a custom mode accepts its own name', () {
      final mode = BugMode.custom('soak', name: ' Soak ');

      expect(mode.value, 'soak');
      expect(mode.name, 'Soak');
    });

    test('fromJson accepts strings and rejects everything else', () {
      expect(BugMode.fromJson('aggressive'), BugMode.aggressive);
      expect(() => BugMode.fromJson(true), throwsFormatException);
    });

    test('isBuiltInValue trims before answering', () {
      expect(BugMode.isBuiltInValue(' chaos '), isTrue);
      expect(BugMode.isBuiltInValue('soak'), isFalse);
    });

    test('builtIn answers the built-in mode or nothing', () {
      expect(BugMode.builtIn('safe'), BugMode.safe);
      expect(BugMode.builtIn('soak'), isNull);
    });
  });

  group('BugMode behavior rows', () {
    test('only the disabled mode is off', () {
      expect(BugMode.disabled.isDisabled, isTrue);
      expect(BugMode.disabled.isEnabled, isFalse);
      expect(BugMode.safe.isEnabled, isTrue);
      expect(BugMode.safe.isDisabled, isFalse);
    });

    test('deterministic faults survive every enabled mode', () {
      expect(BugMode.disabled.allowsDeterministicFaults, isFalse);
      expect(BugMode.safe.allowsDeterministicFaults, isTrue);
      expect(BugMode.normal.allowsDeterministicFaults, isTrue);
      expect(BugMode.aggressive.allowsDeterministicFaults, isTrue);
      expect(BugMode.chaos.allowsDeterministicFaults, isTrue);
    });

    test('disruptive faults wait for normal, aggressive or chaos', () {
      expect(BugMode.safe.allowsDisruptiveFaults, isFalse);
      expect(BugMode.normal.allowsDisruptiveFaults, isTrue);
      expect(BugMode.aggressive.allowsDisruptiveFaults, isTrue);
      expect(BugMode.chaos.allowsDisruptiveFaults, isTrue);
    });

    test('stress faults wait for aggressive or chaos and chaos for chaos', () {
      expect(BugMode.normal.allowsStressFaults, isFalse);
      expect(BugMode.aggressive.allowsStressFaults, isTrue);
      expect(BugMode.chaos.allowsStressFaults, isTrue);
      expect(BugMode.aggressive.allowsChaosFaults, isFalse);
      expect(BugMode.chaos.allowsChaosFaults, isTrue);
    });
  });

  group('BugMode value semantics', () {
    test('modes with the same value are equal whatever their name', () {
      final plain = BugMode.custom('soak');
      final named = plain.copyWith(name: 'Soak test');

      expect(named, plain);
      expect(named.isSameAs(plain), isTrue);
      expect(named.isDifferentFrom(BugMode.chaos), isTrue);
      expect(named.compareTo(plain), isZero);
    });

    test('modes order themselves by their stable value', () {
      expect(BugMode.chaos.compareTo(BugMode.safe), isNegative);
      expect(BugMode.normal.compareTo(BugMode.normal), isZero);
    });

    test('copyWith keeps the old name when the new one is blank', () {
      final mode = BugMode.custom('soak', name: 'Soak');

      expect(mode.copyWith(name: '  ').name, 'Soak');
    });

    test('copyWith rejects a blank value', () {
      expect(() => BugMode.safe.copyWith(value: '  '), throwsArgumentError);
    });

    test('serialization hands back the stable value', () {
      expect(BugMode.chaos.toValue, 'chaos');
      expect(BugMode.chaos.toJson(), 'chaos');
      expect(BugMode.chaos.rawValue, 'chaos');
    });

    test('toString spells custom names out', () {
      expect(BugMode.safe.toString(), 'BugMode(safe)');
      expect(BugMode.custom('soak', name: 'Soak').toString(), 'BugMode(soak, name: Soak)');
    });
  });
}
