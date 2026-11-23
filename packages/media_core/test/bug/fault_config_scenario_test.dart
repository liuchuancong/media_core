import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/bug/fault_type.dart';
import 'package:media_core/src/models/bug/library.dart';

void main() {
  group('FaultConfig construction', () {
    test('a bare config fires for certain and carries nothing extra', () {
      final config = FaultConfig.of(type: FaultType.timeout);

      expect(config.enabled, isTrue); // the hook seeds the switch on
      expect(config.probability, 1.0);
      expect(config.metadata, isEmpty); // the hook seeds an empty map
      expect(config.delay, isNull);
      expect(config.duration, isNull);
      expect(config.maxOccurrences, isNull);
      expect(config.message, isNull);
    });

    test('the deterministic and random factories only differ in probability', () {
      final deterministic = FaultConfig.deterministic(type: FaultType.timeout);
      final random = FaultConfig.random(type: FaultType.timeout);

      expect(deterministic.probability, 1.0);
      expect(random.probability, 0.5);
    });

    test('a probability outside the range is refused at construction', () {
      expect(() => FaultConfig.of(type: FaultType.delay, probability: 1.5), throwsA(isA<AssertionError>()));
      expect(() => FaultConfig.of(type: FaultType.delay, probability: -0.5), throwsA(isA<AssertionError>()));
    });

    test('a non-positive occurrence limit is refused at construction', () {
      expect(() => FaultConfig.of(type: FaultType.delay, maxOccurrences: 0), throwsA(isA<AssertionError>()));
    });

    test('two configs with the same fields are equal', () {
      final a = FaultConfig.of(type: FaultType.timeout, probability: 0.5);
      final b = FaultConfig.of(type: FaultType.timeout, probability: 0.5);

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('two configs holding equal metadata maps are equal too', () {
      // The generated == compared the plain Map field by identity; configs
      // with equal metadata must still be one value.
      final a = FaultConfig.of(type: FaultType.delay, metadata: {'a': 1});
      final b = FaultConfig.of(type: FaultType.delay, metadata: {'a': 1});

      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a.withMetadata('a', 2), isNot(b));
    });
  });

  group('FaultConfig activation', () {
    test('a fault is active when it is on and its odds are above zero', () {
      expect(FaultConfig.of(type: FaultType.timeout).isActive, isTrue);
      expect(FaultConfig.of(type: FaultType.timeout, enabled: false).isActive, isFalse);
      expect(FaultConfig.of(type: FaultType.timeout, probability: 0).isActive, isFalse);
    });

    test('guaranteed and probabilistic split at one', () {
      expect(FaultConfig.of(type: FaultType.timeout).isGuaranteed, isTrue);
      expect(FaultConfig.of(type: FaultType.timeout).isProbabilistic, isFalse);
      expect(FaultConfig.of(type: FaultType.timeout, probability: 0.5).isGuaranteed, isFalse);
      expect(FaultConfig.of(type: FaultType.timeout, probability: 0.5).isProbabilistic, isTrue);
    });

    test('deterministic asks for a deterministic type and certain odds', () {
      expect(FaultConfig.deterministic(type: FaultType.delay).isDeterministic, isTrue);
      expect(FaultConfig.deterministic(type: FaultType.random).isDeterministic, isFalse);
      expect(FaultConfig.random(type: FaultType.delay).isDeterministic, isFalse);
    });

    test('the mode-requirement rows follow the type and the odds', () {
      final plain = FaultConfig.of(type: FaultType.delay);
      final probabilistic = FaultConfig.random(type: FaultType.delay);
      final randomType = FaultConfig.of(type: FaultType.random);

      expect(plain.requiresRandomMode, isFalse);
      expect(plain.requiresDeterministicMode, isTrue);
      expect(probabilistic.requiresRandomMode, isTrue); // uncertain odds ask for random permission
      expect(probabilistic.requiresDeterministicMode, isFalse);
      expect(randomType.requiresRandomMode, isTrue); // the random type always asks
      expect(FaultConfig.of(type: FaultType.backendFailure).requiresDisruptiveMode, isTrue);
      expect(FaultConfig.of(type: FaultType.memoryPressure).requiresStressMode, isTrue);
      expect(FaultConfig.of(type: FaultType.chaos).requiresChaosMode, isTrue);
    });
  });

  group('FaultConfig surgery', () {
    test('enable and disable answer themselves when already set', () {
      final on = FaultConfig.of(type: FaultType.timeout);
      final off = on.disable();

      expect(on.enable(), same(on));
      expect(off.disable(), same(off));
      expect(off.enable().enabled, isTrue);
    });

    test('withType swaps the type', () {
      final moved = FaultConfig.of(type: FaultType.timeout).withType(FaultType.chaos);

      expect(moved.type, FaultType.chaos);
    });

    test('withProbability keeps the odds inside the range', () {
      final config = FaultConfig.of(type: FaultType.timeout);

      expect(config.withProbability(0.25).probability, 0.25);
      expect(() => config.withProbability(1.5), throwsArgumentError);
      expect(() => config.withProbability(-0.5), throwsArgumentError);
    });

    test('the delay rows accept, clear and refuse', () {
      final config = FaultConfig.of(type: FaultType.timeout);

      expect(config.withDelay(const Duration(seconds: 2)).hasDelay, isTrue);
      expect(config.withDelay(const Duration(seconds: 2)).withoutDelay().hasDelay, isFalse);
      expect(config.withDelay(null).hasDelay, isFalse);
      expect(() => config.withDelay(const Duration(seconds: -1)), throwsArgumentError);
    });

    test('the duration rows accept, clear and refuse', () {
      final config = FaultConfig.of(type: FaultType.timeout);

      expect(config.withDuration(const Duration(seconds: 3)).hasDuration, isTrue);
      expect(config.withoutDuration().hasDuration, isFalse);
      expect(() => config.withDuration(const Duration(seconds: -3)), throwsArgumentError);
    });

    test('the occurrence rows accept, clear and refuse', () {
      final config = FaultConfig.of(type: FaultType.timeout);

      expect(config.withMaxOccurrences(2).hasMaxOccurrences, isTrue);
      expect(config.withoutMaxOccurrences().hasMaxOccurrences, isFalse);
      expect(() => config.withMaxOccurrences(0), throwsArgumentError);
    });

    test('the message row trims what it stores', () {
      final config = FaultConfig.of(type: FaultType.timeout);

      expect(config.withMessage('  slowed  ').message, 'slowed');
      expect(config.withMessage('  ').hasMessage, isFalse);
      expect(config.withoutMessage().message, isNull);
    });

    test('metadata surgery merges, refuses blanks and returns itself when idle', () {
      final base = FaultConfig.of(type: FaultType.timeout, metadata: {'a': 1});

      expect(base.withMetadata('b', 2).metadata.toMap(), {'a': 1, 'b': 2});
      expect(() => base.withMetadata('  ', 3), throwsArgumentError);

      final merged = base.withMetadataMap({'b': 2, 'a': 3});
      expect(merged.metadata.toMap(), {'a': 3, 'b': 2});
      expect(() => merged.withMetadataMap({' ': 4}), throwsArgumentError);
      expect(base.withMetadataMap(const {}), same(base)); // nothing to merge

      expect(base.withoutMetadata('a').metadata, isEmpty);
      expect(base.withoutMetadata('ghost'), same(base));
      expect(base.clearMetadata().metadata, isEmpty); // base was not empty, so this rebuilds

      final full = base.withMetadata('a', 1);
      expect(full.clearMetadata().metadata, isEmpty);
    });

    test('metadata reads trim their key and type-check their answer', () {
      final config = FaultConfig.of(type: FaultType.timeout, metadata: {'attempt': 2});

      expect(config.containsMetadata(' attempt '), isTrue);
      expect(config.metadataValue(' attempt '), 2);
      expect(config.metadataAs<int>('attempt'), 2);
      expect(config.metadataAs<String>('attempt'), isNull);
      expect(config.metadataAs<String>('ghost'), isNull);
      expect(config.metadataView, isA<Map<String, Object?>>());
    });
  });

  group('FaultConfig validation', () {
    test('a well-formed config reports no errors', () {
      expect(FaultConfig.of(type: FaultType.timeout).validate(), isEmpty);
    });

    test('each broken field is reported on its own row', () {
      // Delay and duration are the rows a constructed instance can carry:
      // the probability and occurrence guards throw at construction time,
      // so their validate() rows are defense in depth.
      final broken = FaultConfig.of(
        type: FaultType.timeout,
        delay: const Duration(seconds: -1),
        duration: const Duration(seconds: -2),
      );

      final errors = broken.validate();

      expect(errors, hasLength(2));
      expect(errors.any((error) => error.contains('delay')), isTrue);
      expect(errors.any((error) => error.contains('duration')), isTrue);
    });

    test('validateOrThrow turns the errors into a StateError', () {
      // probability 1.5 is refused at construction by the builder hook, so
      // the reachable broken instance here is the negative delay.
      final broken = FaultConfig.of(type: FaultType.timeout, delay: const Duration(seconds: -1));

      expect(broken.validateOrThrow, throwsStateError);
    });
  });

  group('FaultScenario construction', () {
    test('a bare scenario is on and empty', () {
      final scenario = FaultScenario.of(id: 'soak', name: 'Soak');

      expect(scenario.id, 'soak');
      expect(scenario.name, 'Soak');
      expect(scenario.enabled, isTrue);
      expect(scenario.repeat, isFalse);
      expect(scenario.faults, isEmpty);
      expect(scenario.metadata, isEmpty);
      expect(scenario.isActive, isFalse); // no faults inside
      expect(scenario.isDisabled, isFalse);
      expect(scenario.isEmpty, isTrue);
      expect(scenario.isSingleRun, isTrue);
      expect(scenario.canRepeat, isFalse);
      expect(scenario.hasRunLimit, isFalse);
    });

    test('the identifying text is trimmed at construction', () {
      final scenario = FaultScenario.of(id: '  soak  ', name: '  Soak test  ');

      expect(scenario.id, 'soak');
      expect(scenario.name, 'Soak test');
    });

    test('a blank id or name is refused at construction', () {
      expect(() => FaultScenario.of(id: '  ', name: 'Soak'), throwsArgumentError);
      expect(() => FaultScenario.of(id: 'soak', name: ' '), throwsArgumentError);
    });

    test('a run limit that is not a limit is refused at construction', () {
      expect(() => FaultScenario.of(id: 'soak', name: 'Soak', maxRuns: 0), throwsArgumentError);
    });

    test('two scenarios with the same fields are equal', () {
      final a = FaultScenario.of(id: 'soak', name: 'Soak');
      final b = FaultScenario.of(id: 'soak', name: 'Soak');

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });
  });

  group('FaultScenario inspection', () {
    test('activity asks for the switch and at least one fault', () {
      expect(_scenario().isActive, isTrue);
      expect(_scenario(enabled: false).isActive, isFalse);
      expect(FaultScenario.of(id: 'x', name: 'X').isActive, isFalse);
    });

    test('the content rows fold their faults', () {
      final scenario = FaultScenario.of(
        id: 'mixed',
        name: 'Mixed',
        faults: [
          FaultConfig.of(type: FaultType.timeout),
          FaultConfig.of(type: FaultType.random, probability: 0.5),
          FaultConfig.of(type: FaultType.backendFailure),
          FaultConfig.of(type: FaultType.chaos),
          FaultConfig.of(type: FaultType.memoryPressure),
          FaultConfig.of(type: FaultType.delay).disable(),
        ],
      );

      expect(scenario.faultCount, 6);
      expect(scenario.isNotEmpty, isTrue);
      expect(scenario.containsDisabledFault, isTrue);
      expect(scenario.containsRandomFault, isTrue);
      expect(scenario.containsDeterministicFault, isTrue);
      expect(scenario.containsDisruptiveFault, isTrue);
      expect(scenario.containsStressFault, isTrue);
      expect(scenario.containsChaosFault, isTrue);
    });

    test('findByType answers the first match or nothing', () {
      final first = FaultConfig.deterministic(type: FaultType.timeout);
      final second = FaultConfig.deterministic(type: FaultType.timeout);
      final scenario = FaultScenario.of(id: 'x', name: 'X', faults: [first, second]);

      expect(scenario.findByType(FaultType.timeout), same(first));
      expect(scenario.containsType(FaultType.timeout), isTrue);
      expect(scenario.findByType(FaultType.chaos), isNull);
      expect(scenario.containsType(FaultType.chaos), isFalse);
    });

    test('run and description rows answer their own fields', () {
      final scenario = FaultScenario.of(
        id: 'soak',
        name: 'Soak',
        repeat: true,
        maxRuns: 4,
        description: '  soak the player  ',
        metadata: {'lane': 'cn1'},
      );

      expect(scenario.canRepeat, isTrue);
      expect(scenario.hasRunLimit, isTrue);
      expect(scenario.hasDescription, isTrue);
      expect(scenario.hasMetadata, isTrue);
      expect(scenario.withDescription('   ').hasDescription, isFalse);
    });
  });

  group('FaultScenario surgery', () {
    test('enable and disable answer themselves when already set', () {
      final on = _scenario();
      final off = on.disable();

      expect(on.enable(), same(on));
      expect(off.disable(), same(off));
      expect(off.enable().enabled, isTrue);
    });

    test('the fault rows append, replace and remove', () {
      final base = _scenario(); // one fault inside
      final extra = FaultConfig.deterministic(type: FaultType.chaos);

      final grown = base.withFault(extra);
      expect(grown.faultCount, 2);
      expect(grown.faults.last, same(extra));

      expect(base.withFaults(const []), same(base)); // nothing to add
      final doubled = base.withFaults([extra, extra]);
      expect(doubled.faultCount, 3);

      final replaced = base.replaceFaults([extra]);
      expect(replaced.faultCount, 1);

      final removedAt = grown.removeFaultAt(1);
      expect(removedAt.faultCount, 1);
      expect(() => base.removeFaultAt(9), throwsRangeError);

      final pruned = grown.removeFault(extra); // first match goes
      expect(pruned.faultCount, 1);
      expect(pruned.faults, base.faults); // back to the original set

      expect(base.removeFault(extra), same(base)); // not present, nothing changed

      final emptied = base.clearFaults();
      expect(emptied.faults, isEmpty);
      expect(emptied.clearFaults(), same(emptied)); // already empty
    });

    test('the run rows set, clear and switch repetition', () {
      final scenario = _scenario();

      expect(scenario.withMaxRuns(2).hasRunLimit, isTrue);
      expect(scenario.withMaxRuns(null).hasRunLimit, isFalse);
      expect(() => scenario.withMaxRuns(0), throwsArgumentError);

      expect(scenario.asRepeating().repeat, isTrue);
      expect(scenario.asRepeating().asSingleRun().repeat, isFalse);
    });

    test('metadata surgery mirrors the config rows', () {
      final base = _scenario().withMetadata('a', 1);

      expect(base.withMetadata('b', 2).metadata.toMap(), {'a': 1, 'b': 2});
      expect(() => base.withMetadata(' ', 3), throwsArgumentError);

      final merged = base.withMetadataMap({'b': 2, 'a': 3});
      expect(merged.metadata.toMap(), {'a': 3, 'b': 2});
      expect(() => merged.withMetadataMap({' ': 4}), throwsArgumentError);

      final plain = _scenario();
      expect(plain.withMetadataMap(const {}), same(plain)); // nothing to merge
      expect(plain.withoutMetadata('ghost'), same(plain));
      expect(plain.clearMetadata(), same(plain)); // already empty

      expect(base.withoutMetadata('a').hasMetadata, isFalse);
      expect(base.clearMetadata().metadata, isEmpty);
    });

    test('the metadata view refuses writes', () {
      final scenario = _scenario().withMetadata('a', 1);

      expect(() => scenario.metadataView['a'] = 2, throwsUnsupportedError);
    });

    test('metadata reads trim their key and type-check their answer', () {
      final scenario = _scenario().withMetadata('attempt', 2);

      expect(scenario.containsMetadata(' attempt '), isTrue);
      expect(scenario.metadataValue(' attempt '), 2);
      expect(scenario.metadataAs<int>('attempt'), 2);
      expect(scenario.metadataAs<String>('attempt'), isNull);
    });
  });

  group('FaultScenario validation', () {
    test('a well-formed scenario reports no errors', () {
      expect(_scenario().validate(), isEmpty);
    });

    test('fault errors are reported under their index', () {
      final scenario = FaultScenario.of(
        id: 'soak',
        name: 'Soak',
        faults: [FaultConfig.of(type: FaultType.timeout, delay: const Duration(seconds: -1))],
      );

      final errors = scenario.validate();

      expect(errors, hasLength(1));
      expect(errors.single, startsWith('fault[0]:'));
      expect(errors.single, contains('delay'));
    });

    test('validateOrThrow turns the errors into a StateError', () {
      final broken = FaultScenario.of(
        id: 'soak',
        name: 'Soak',
        faults: [FaultConfig.of(type: FaultType.timeout, delay: const Duration(seconds: -1))],
      );

      expect(broken.validateOrThrow, throwsStateError);
    });
  });
}

FaultScenario _scenario({String id = 'soak', bool repeat = false, int? maxRuns, bool enabled = true}) {
  return FaultScenario.of(
    id: id,
    name: 'Soak',
    faults: [FaultConfig.deterministic(type: FaultType.timeout)],
    repeat: repeat,
    maxRuns: maxRuns,
    enabled: enabled,
  );
}
