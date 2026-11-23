import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/state_machine/state.dart';
import 'package:media_core/src/state_machine/state_machine.dart';
import 'package:media_core/src/state_machine/state_machine_context.dart';
import 'package:media_core/src/state_machine/state_machine_controller.dart';
import 'package:media_core/src/state_machine/state_machine_event.dart';
import 'package:media_core/src/state_machine/state_transition.dart';
import 'package:media_core/src/state_machine/state_transition_result.dart';

class _State extends StateMachineState {
  const _State(this.id, {this.isTerminal = false, this.acceptsEvents = true});

  @override
  final String id;

  @override
  final bool isTerminal;

  @override
  final bool acceptsEvents;
}

class _Event extends StateMachineEvent {
  const _Event(this.id);

  @override
  final String id;
}

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

StateMachine<_State> _machine({_State initial = const _State('idle'), List<StateTransition<_State>>? transitions}) {
  return StateMachine<_State>(
    initialState: initial,
    transitions:
        transitions ??
        [
          const StateTransition<_State>(from: _State('idle'), to: _State('playing'), eventId: 'start'),
          const StateTransition<_State>(from: _State('playing'), to: _State('idle'), eventId: 'stop'),
        ],
  );
}

void main() {
  group('StateMachine dispatch', () {
    test('a matched transition runs its action and lands on the target', () async {
      final sideEffects = <String>[];

      final machine = StateMachine<_State>(
        initialState: const _State('idle'),
        transitions: [
          StateTransition<_State>(
            from: const _State('idle'),
            to: const _State('playing'),
            eventId: 'start',
            action: (context, state, event) async => sideEffects.add(event.id),
          ),
        ],
      );

      final result = await machine.dispatch(const _Event('start'));

      expect(result.isSuccess, isTrue);
      expect(result.previous, const _State('idle'));
      expect(result.current, const _State('playing'));
      expect(result.changed, isTrue);
      expect(machine.stateId, 'playing');
      expect(sideEffects, ['start']);
      expect(result.duration, isNotNull);
    });

    test('an event with no transition is rejected and moves nothing', () async {
      final machine = _machine();

      final result = await machine.dispatch(const _Event('rewind'));

      expect(result.isRejected, isTrue);
      expect(result.reason, 'No transition matches event');
      expect(machine.stateId, 'idle');
    });

    test('a terminal state refuses everything', () async {
      final machine = _machine(initial: const _State('dead', isTerminal: true));

      final result = await machine.dispatch(const _Event('start'));

      expect(result.isRejected, isTrue);
      expect(result.reason, 'State is terminal');
    });

    test('a frozen state refuses events before transitions are even read', () async {
      final machine = _machine(initial: const _State('frozen', acceptsEvents: false));

      final result = await machine.dispatch(const _Event('start'));

      expect(result.isRejected, isTrue);
      expect(result.reason, 'State does not accept events');
    });

    test('a higher priority transition is tried first, and a false guard falls through', () async {
      final landed = <String>[];
      final machine = StateMachine<_State>(
        initialState: const _State('idle'),
        transitions: [
          StateTransition<_State>(
            from: const _State('idle'),
            to: const _State('premium'),
            eventId: 'go',
            priority: 10,
            guard: (context, state, event) async => false, // the sharp door refuses
          ),
          StateTransition<_State>(
            from: const _State('idle'),
            to: const _State('basic'),
            eventId: 'go',
            action: (context, state, event) async => landed.add('basic'),
          ),
        ],
      );

      final result = await machine.dispatch(const _Event('go'));

      expect(result.isSuccess, isTrue);
      expect(machine.stateId, 'basic'); // the fall-through landed on the lower door
      expect(landed, ['basic']);
    });

    test('a throwing guard reads as a refusal, not an escape', () async {
      final machine = StateMachine<_State>(
        initialState: const _State('idle'),
        transitions: [
          StateTransition<_State>(
            from: const _State('idle'),
            to: const _State('playing'),
            eventId: 'start',
            guard: (context, state, event) async => throw StateError('guard exploded'),
          ),
        ],
      );

      final result = await machine.dispatch(const _Event('start'));

      // The engine promises an answer, never a throw: the exploded guard is a
      // refusal, and the honest verdict is that every guard said no.
      expect(result.isRejected, isTrue);
      expect(result.reason, 'All transition guards rejected');
      expect(machine.stateId, 'idle');

      expect(await machine.canHandle(const _Event('start')), isFalse); // canHandle survives too
    });

    test('every guard refusing ends in a rejection', () async {
      final machine = StateMachine<_State>(
        initialState: const _State('idle'),
        transitions: [
          StateTransition<_State>(
            from: const _State('idle'),
            to: const _State('playing'),
            eventId: 'start',
            guard: (context, state, event) async => false,
          ),
        ],
      );

      final result = await machine.dispatch(const _Event('start'));

      expect(result.isRejected, isTrue);
      expect(result.reason, 'All transition guards rejected');
    });

    test('a throwing action reports a failure and leaves the state standing', () async {
      final machine = StateMachine<_State>(
        initialState: const _State('idle'),
        transitions: [
          StateTransition<_State>(
            from: const _State('idle'),
            to: const _State('playing'),
            eventId: 'start',
            action: (context, state, event) async => throw StateError('action exploded'),
          ),
        ],
      );

      final result = await machine.dispatch(const _Event('start'));

      expect(result.isFailed, isTrue);
      expect(result.error, isA<StateError>());
      expect(result.previous, const _State('idle'));
      expect(machine.stateId, 'idle'); // the state never moved

      final recovered = await machine.dispatch(const _Event('nothing'));
      expect(recovered.isRejected, isTrue); // the machine is still alive
    });

    test('findTransitions orders by priority', () {
      final machine = StateMachine<_State>(
        initialState: const _State('idle'),
        transitions: [
          const StateTransition<_State>(from: _State('idle'), to: _State('low'), eventId: 'go', priority: 1),
          const StateTransition<_State>(from: _State('idle'), to: _State('high'), eventId: 'go', priority: 9),
          const StateTransition<_State>(from: _State('other'), to: _State('x'), eventId: 'go'),
        ],
      );

      final found = machine.findTransitions(const _Event('go'));

      expect(found, hasLength(2));
      expect(found.first.to, const _State('high'));
      expect(found.last.to, const _State('low'));
    });

    test('canHandle reads the guards, and a direct state push bypasses them', () async {
      final machine = _machine();

      expect(await machine.canHandle(const _Event('start')), isTrue);
      expect(await machine.canHandle(const _Event('rewind')), isFalse);

      machine.state = const _State('playing'); // restore/init push-in, documented
      expect(machine.stateId, 'playing');
      expect(await machine.canHandle(const _Event('stop')), isTrue);
    });

    test('copyWithState rebuilds with the same rules from another state', () async {
      final machine = _machine();

      final restored = machine.copyWithState(const _State('playing'));

      expect(restored.stateId, 'playing');
      expect(restored.transitions.length, machine.transitions.length);
      expect(restored.context, machine.context);
    });
  });

  group('StateMachineController', () {
    test('dispatches serialize and each caller hears about its own event', () async {
      final controller = StateMachineController(machine: _machine());
      addTearDown(controller.dispose);

      final gate = Completer<void>();
      final order = <String>[];

      final machine = StateMachine<_State>(
        initialState: const _State('idle'),
        transitions: [
          StateTransition<_State>(
            from: const _State('idle'),
            to: const _State('playing'),
            eventId: 'start',
            action: (context, state, event) async {
              order.add('a');
              await gate.future;
            },
          ),
          StateTransition<_State>(
            from: const _State('playing'),
            to: const _State('paused'),
            eventId: 'pause',
            action: (context, state, event) async => order.add('b'),
          ),
        ],
      );
      final serial = StateMachineController(machine: machine);
      addTearDown(serial.dispose);

      final first = serial.dispatch(const _Event('start'));
      await _settle();
      expect(serial.processing, isTrue);

      final second = serial.dispatch(const _Event('pause'));
      await _settle();
      expect(order, ['a']); // the second is queued, not interleaved
      expect(serial.queueLength, 1);

      gate.complete();
      await first;
      await second;

      expect(order, ['a', 'b']);
      expect(serial.stateId, 'paused');
      expect(serial.processing, isFalse);
    });

    test('one dispatched event produces exactly one published result', () async {
      final controller = StateMachineController(machine: _machine());
      final results = <StateTransitionResult<_State>>[];
      final subscription = controller.results.listen(results.add);
      addTearDown(controller.dispose);

      await controller.dispatch(const _Event('start'));
      await controller.dispatch(const _Event('rewind')); // rejected
      await _settle();

      expect(results, hasLength(2));
      expect(results.first.isSuccess, isTrue);
      expect(results.last.isRejected, isTrue);

      await subscription.cancel();
    });

    test('clearQueue answers the queued callers instead of stranding them', () async {
      final gate = Completer<void>();
      final machine = StateMachine<_State>(
        initialState: const _State('idle'),
        transitions: [
          StateTransition<_State>(
            from: const _State('idle'),
            to: const _State('playing'),
            eventId: 'start',
            action: (context, state, event) async {
              await gate.future;
            },
          ),
        ],
      );
      final controller = StateMachineController(machine: machine);
      addTearDown(controller.dispose);

      final first = controller.dispatch(const _Event('start'));
      await _settle();
      final queued = controller.dispatch(const _Event('pause'));
      await _settle();
      expect(controller.queueLength, 1);

      controller.clearQueue(); // the queued caller gets an answer, not a hang

      await queued;
      expect(controller.queueLength, 0);

      gate.complete();
      await first;
    });

    test('dispose ignores events, closes the stream and is idempotent', () async {
      final controller = StateMachineController(machine: _machine());

      await controller.dispose();
      await controller.dispose();

      expect(controller.disposed, isTrue);
      await controller.dispatch(const _Event('start')); // silently ignored
      controller.setState(const _State('playing')); // ignored too
      expect(controller.stateId, 'idle');
      await expectLater(controller.results, emitsDone);
    });
  });

  group('StateMachineContext', () {
    test('typed reads answer null for wrong types and missing keys', () {
      const context = StateMachineContext(metadata: {'player': 'p1', 'flag': true});

      expect(context.get<String>('player'), 'p1');
      expect(context.get<int>('player'), isNull); // wrong type
      expect(context.get<String>('missing'), isNull);
      expect(context.contains('flag'), isTrue);
      expect(context.contains('nope'), isFalse);
    });

    test('copyWithMetadata layers new values over the old', () {
      const context = StateMachineContext(metadata: {'a': 1});

      final merged = context.copyWithMetadata({'b': 2, 'a': 9});

      expect(merged.get<int>('a'), 9);
      expect(merged.get<int>('b'), 2);
      expect(context.get<int>('a'), 1); // the original stands untouched
    });
  });
}
