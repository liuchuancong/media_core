import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/bug/fault_event.dart';
import 'package:media_core/src/bug/fault_scheduler.dart';
import 'package:media_core/src/bug/fault_type.dart';
import 'package:media_core/src/models/bug/library.dart';

FaultConfig _config({FaultType? type, Duration? delay, bool enabled = true, double probability = 1.0}) {
  return FaultConfig.of(type: type ?? FaultType.delay, delay: delay, enabled: enabled, probability: probability);
}

FaultScenario _scenario({String id = 'scenario', bool repeat = false, int? maxRuns, bool enabled = true}) {
  return FaultScenario.of(
    id: id,
    name: 'Scenario',
    faults: [
      _config(type: FaultType.timeout),
      _config(type: FaultType.networkTimeout),
    ],
    repeat: repeat,
    maxRuns: maxRuns,
    enabled: enabled,
  );
}

/// The fake-zone answer shape: capture what a future settles on, let the
/// elapse flush the microtasks, then assert on the captured value.
void _capture(Future<FaultEvent> future, void Function(Object? outcome) record) {
  unawaited(future.then((event) => record(event), onError: (Object error) => record(error)));
}

/// The same shape for a whole scenario future.
void _captureAll(Future<List<FaultEvent>> future, void Function(Object? outcome) record) {
  unawaited(future.then((events) => record(events), onError: (Object error) => record(error)));
}

void main() {
  group('FaultScheduler bookkeeping', () {
    test('a fresh scheduler holds nothing', () {
      final scheduler = FaultScheduler(
        onInject: ({required faultId, required config}) {
          return FaultEvent.injected(faultId: faultId, config: config);
        },
      );

      expect(scheduler.isDisposed, isFalse);
      expect(scheduler.scheduledCount, 0);
      expect(scheduler.hasScheduledFaults, isFalse);
      expect(scheduler.scheduledFaultIds, isEmpty);
      expect(scheduler.isScheduled('f1'), isFalse);
    });
  });

  group('FaultScheduler.schedule', () {
    test('an immediate fault runs its callback and answers its event', () async {
      final seen = <String>[];
      final scheduler = FaultScheduler(
        onInject: ({required faultId, required config}) async {
          seen.add(faultId);
          return FaultEvent.injected(faultId: faultId, config: config);
        },
      );

      final event = await scheduler.schedule(faultId: 'f1', config: _config());

      expect(seen, ['f1']);
      expect(event.faultId, 'f1');
      expect(event.type, FaultType.delay);
      expect(scheduler.scheduledCount, 0); // the finally row forgot it
      expect(scheduler.futureOf('f1'), isNull); // completed faults leave the map
    });

    test('the configuration delay is respected', () {
      fakeAsync((async) {
        final executed = <String>[];
        final scheduler = FaultScheduler(
          onInject: ({required faultId, required config}) async {
            executed.add(faultId);
            return FaultEvent.injected(faultId: faultId, config: config);
          },
        );

        final outcomes = <Object?>[];
        _capture(
          scheduler.schedule(
            faultId: 'f1',
            config: _config(delay: const Duration(seconds: 5)),
          ),
          outcomes.add,
        );

        expect(executed, isEmpty);
        expect(scheduler.isScheduled('f1'), isTrue);

        async.elapse(const Duration(seconds: 5));

        expect(executed, ['f1']);
        expect(outcomes.single, isA<FaultEvent>());
      });
    });

    test('scheduleDelayed replaces the delay the configuration carries', () {
      fakeAsync((async) {
        final executed = <String>[];
        final scheduler = FaultScheduler(
          onInject: ({required faultId, required config}) async {
            executed.add(faultId);
            return FaultEvent.injected(faultId: faultId, config: config);
          },
        );

        final outcomes = <Object?>[];
        // The config asks for five seconds; the explicit delay says one.
        _capture(
          scheduler.scheduleDelayed(
            faultId: 'f1',
            config: _config(delay: const Duration(seconds: 5)),
            delay: const Duration(seconds: 1),
          ),
          outcomes.add,
        );

        async.elapse(const Duration(seconds: 1));

        expect(executed, ['f1']);
        expect(outcomes.single, isA<FaultEvent>());
      });
    });

    test('a delayed fault that is cancelled never runs and its future says so', () {
      fakeAsync((async) {
        final executed = <String>[];
        final scheduler = FaultScheduler(
          onInject: ({required faultId, required config}) async {
            executed.add(faultId);
            return FaultEvent.injected(faultId: faultId, config: config);
          },
        );

        final outcomes = <Object?>[];
        _capture(
          scheduler.scheduleDelayed(faultId: 'f1', config: _config(), delay: const Duration(seconds: 5)),
          outcomes.add,
        );

        expect(scheduler.cancel('f1'), isTrue);
        expect(scheduler.isScheduled('f1'), isFalse);

        async.elapse(const Duration(seconds: 5));

        expect(executed, isEmpty); // the callback never ran
        expect(outcomes.single, isA<FaultScheduleCancelledException>());
      });
    });

    test('cancellation only prevents the callback, not a running one', () async {
      final scheduler = FaultScheduler(
        onInject: ({required faultId, required config}) => Future<FaultEvent>.delayed(
          const Duration(milliseconds: 10),
          () => FaultEvent.injected(faultId: faultId, config: config),
        ),
      );

      final future = scheduler.schedule(faultId: 'f1', config: _config());

      // The callback already started; cancel can only drop the bookkeeping.
      expect(scheduler.cancel('f1'), isTrue);
      expect(await future, isA<FaultEvent>());
    });

    test('the refusal rows each answer with their own error', () async {
      final scheduler = FaultScheduler(
        onInject: ({required faultId, required config}) {
          return FaultEvent.injected(faultId: faultId, config: config);
        },
      );

      expect(() => scheduler.schedule(faultId: '  ', config: _config()), throwsArgumentError);
      expect(
        () => scheduler.scheduleDelayed(faultId: 'f1', config: _config(), delay: const Duration(seconds: -1)),
        throwsArgumentError,
      );
      expect(() => scheduler.schedule(faultId: 'f1', config: _config(enabled: false)), throwsStateError);
      // A negative duration is the invalid row schedule() reaches
      // validateOrThrow with: a negative delay is caught earlier as its own
      // ArgumentError, and probability throws at construction time.
      expect(
        () => scheduler.schedule(
          faultId: 'f1',
          config: FaultConfig.of(type: FaultType.delay, duration: const Duration(seconds: -2)),
        ),
        throwsStateError,
      );
    });

    test('a pending id refuses a second scheduling and frees it when done', () {
      fakeAsync((async) {
        final scheduler = FaultScheduler(
          onInject: ({required faultId, required config}) async {
            return FaultEvent.injected(faultId: faultId, config: config);
          },
        );

        final outcomes = <Object?>[];
        _capture(
          scheduler.scheduleDelayed(faultId: 'f1', config: _config(), delay: const Duration(seconds: 1)),
          outcomes.add,
        );

        expect(() => scheduler.schedule(faultId: 'f1', config: _config()), throwsStateError); // duplicate id

        async.elapse(const Duration(seconds: 1));

        expect(outcomes.single, isA<FaultEvent>());

        // The completed row left the bookkeeping, so the id is free again.
        unawaited(scheduler.schedule(faultId: 'f1', config: _config()));
      });
    });

    test('wait answers the scheduled future or refuses strangers', () async {
      final scheduler = FaultScheduler(
        onInject: ({required faultId, required config}) {
          return FaultEvent.injected(faultId: faultId, config: config);
        },
      );

      expect(() => scheduler.wait('ghost'), throwsStateError);

      final future = scheduler.schedule(faultId: 'f1', config: _config());
      expect(await scheduler.wait('f1'), isA<FaultEvent>());
      await future;
    });

    test('cancelAll empties the bookkeeping and reports the count', () {
      fakeAsync((async) {
        final outcomes = <Object?>[];
        final scheduler = FaultScheduler(
          onInject: ({required faultId, required config}) async {
            return FaultEvent.injected(faultId: faultId, config: config);
          },
        );

        _capture(
          scheduler.scheduleDelayed(faultId: 'f1', config: _config(), delay: const Duration(minutes: 1)),
          outcomes.add,
        );
        _capture(
          scheduler.scheduleDelayed(faultId: 'f2', config: _config(), delay: const Duration(minutes: 1)),
          outcomes.add,
        );

        expect(scheduler.cancelAll(), 2);
        expect(scheduler.cancelAll(), 0);
        expect(scheduler.hasScheduledFaults, isFalse);
        expect(scheduler.scheduledFaultIds, isEmpty);

        async.elapse(const Duration(minutes: 1));

        expect(outcomes, everyElement(isA<FaultScheduleCancelledException>()));
      });
    });

    test('dispose refuses new work and cancels the pending rows', () {
      fakeAsync((async) {
        final outcomes = <Object?>[];
        final scheduler = FaultScheduler(
          onInject: ({required faultId, required config}) async {
            return FaultEvent.injected(faultId: faultId, config: config);
          },
        );

        _capture(
          scheduler.scheduleDelayed(faultId: 'f1', config: _config(), delay: const Duration(minutes: 1)),
          outcomes.add,
        );

        unawaited(scheduler.dispose());

        expect(scheduler.isDisposed, isTrue);
        expect(() => scheduler.schedule(faultId: 'f2', config: _config()), throwsStateError);

        async.elapse(const Duration(minutes: 1));

        expect(outcomes.single, isA<FaultScheduleCancelledException>());
      });
    });
  });

  group('FaultScheduler scenarios', () {
    test('a scenario runs every active fault under positional ids', () async {
      final seen = <String>[];
      final scheduler = FaultScheduler(
        onInject: ({required faultId, required config}) async {
          seen.add(faultId);
          return FaultEvent.injected(faultId: faultId, config: config);
        },
      );

      final events = await scheduler.scheduleScenario(_scenario(id: 'chaos-night'));

      expect(seen, ['chaos-night_0', 'chaos-night_1']);
      expect(events, hasLength(2));
      expect(events.map((event) => event.faultId), ['chaos-night_0', 'chaos-night_1']);
    });

    test('a disabled scenario or a scenario without active faults answers empty', () async {
      final seen = <String>[];
      final scheduler = FaultScheduler(
        onInject: ({required faultId, required config}) async {
          seen.add(faultId);
          return FaultEvent.injected(faultId: faultId, config: config);
        },
      );

      expect(await scheduler.scheduleScenario(_scenario(enabled: false)), isEmpty);
      expect(await scheduler.scheduleScenario(_scenario().disable()), isEmpty);
      expect(await scheduler.scheduleScenario(FaultScenario.of(id: 'empty', name: 'Empty')), isEmpty);

      // Every fault disabled inside an enabled scenario is empty too.
      final disabledFaults = FaultScenario.of(
        id: 'all-off',
        name: 'All off',
        faults: [FaultConfig.of(type: FaultType.delay, enabled: false)],
      );
      expect(await scheduler.scheduleScenario(disabledFaults), isEmpty);
      expect(seen, isEmpty);
    });

    test('an invalid scenario is refused before anything runs', () {
      final scheduler = FaultScheduler(
        onInject: ({required faultId, required config}) {
          return FaultEvent.injected(faultId: faultId, config: config);
        },
      );

      final invalid = FaultScenario.of(
        id: 'broken',
        name: 'Broken',
        faults: [FaultConfig.of(type: FaultType.delay, delay: const Duration(seconds: -1))],
      );

      expect(() => scheduler.scheduleScenario(invalid), throwsStateError);
    });

    test('a single-run scenario ignores repeat and answers one pass', () async {
      final scheduler = FaultScheduler(
        onInject: ({required faultId, required config}) async {
          return FaultEvent.injected(faultId: faultId, config: config);
        },
      );

      final events = await scheduler.scheduleRepeatedScenario(_scenario());

      expect(events, hasLength(2)); // one pass, two faults
    });

    test('maxRuns caps the repetition and ids stay unique across runs', () async {
      final seen = <String>[];
      final scheduler = FaultScheduler(
        onInject: ({required faultId, required config}) async {
          seen.add(faultId);
          return FaultEvent.injected(faultId: faultId, config: config);
        },
      );

      final events = await scheduler.scheduleRepeatedScenario(_scenario(repeat: true, maxRuns: 3));

      expect(seen, hasLength(6)); // 3 runs x 2 faults
      expect(seen.where((id) => id.contains('run_1')), hasLength(2));
      expect(seen.where((id) => id.contains('run_3')), hasLength(2));
      expect(seen.toSet(), hasLength(seen.length)); // no duplicated id ever
      expect(events, hasLength(6));
    });

    test('a repeating scenario with nothing to inject stops instead of spinning', () async {
      final scheduler = FaultScheduler(
        onInject: ({required faultId, required config}) async {
          return FaultEvent.injected(faultId: faultId, config: config);
        },
      );

      // repeat forever, but the scenario carries no fault that can run:
      // the loop must end instead of spinning through empty runs forever.
      final empty = FaultScenario.of(id: 'hollow', name: 'Hollow', repeat: true);
      expect(await scheduler.scheduleRepeatedScenario(empty), isEmpty);

      final allDisabled = FaultScenario.of(
        id: 'hollow-but-listed',
        name: 'Hollow but listed',
        faults: [FaultConfig.of(type: FaultType.delay, enabled: false)],
        repeat: true,
      );
      expect(await scheduler.scheduleRepeatedScenario(allDisabled), isEmpty);
    });

    test('disposal mid-repetition surfaces as a cancellation', () {
      fakeAsync((async) {
        final outcomes = <Object?>[];
        final scheduler = FaultScheduler(
          onInject: ({required faultId, required config}) async {
            return FaultEvent.injected(faultId: faultId, config: config);
          },
        );

        _captureAll(
          scheduler.scheduleRepeatedScenario(_scenario(id: 'loop', repeat: true, maxRuns: 1000)),
          outcomes.add,
        );

        unawaited(scheduler.dispose());
        async.elapse(const Duration(seconds: 1));

        expect(outcomes.single, isA<FaultScheduleCancelledException>());
      });
    });
  });

  group('FaultScheduler internal rows', () {
    test('remove drops the bookkeeping without cancelling the run', () {
      fakeAsync((async) {
        final executed = <String>[];
        final outcomes = <Object?>[];
        final scheduler = FaultScheduler(
          onInject: ({required faultId, required config}) async {
            executed.add(faultId);
            return FaultEvent.injected(faultId: faultId, config: config);
          },
        );

        _capture(
          scheduler.scheduleDelayed(faultId: 'f1', config: _config(), delay: const Duration(seconds: 1)),
          outcomes.add,
        );

        expect(scheduler.remove('f1'), isTrue);
        expect(scheduler.remove('f1'), isFalse);

        async.elapse(const Duration(seconds: 1));

        // The run itself was not cancelled.
        expect(executed, ['f1']);
        expect(outcomes.single, isA<FaultEvent>());
      });
    });

    test('a cancelled id may be scheduled again without losing the new row', () {
      fakeAsync((async) {
        final executed = <String>[];
        final scheduler = FaultScheduler(
          onInject: ({required faultId, required config}) async {
            executed.add(faultId);
            return FaultEvent.injected(faultId: faultId, config: config);
          },
        );

        final firstOutcomes = <Object?>[];
        final secondOutcomes = <Object?>[];
        _capture(
          scheduler.scheduleDelayed(faultId: 'f1', config: _config(), delay: const Duration(seconds: 1)),
          firstOutcomes.add,
        );
        scheduler.cancel('f1');
        _capture(
          scheduler.scheduleDelayed(faultId: 'f1', config: _config(), delay: const Duration(seconds: 1)),
          secondOutcomes.add,
        );

        async.elapse(const Duration(seconds: 1));

        expect(executed, ['f1']); // only the fresh row ran
        expect(firstOutcomes.single, isA<FaultScheduleCancelledException>());
        expect(secondOutcomes.single, isA<FaultEvent>());
      });
    });
  });
}
