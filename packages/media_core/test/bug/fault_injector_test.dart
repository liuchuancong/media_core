import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/bug/bug_hooks.dart';
import 'package:media_core/src/bug/bug_mode_config.dart';
import 'package:media_core/src/bug/bug_mode_controller.dart';
import 'package:media_core/src/bug/fault_injector.dart';
import 'package:media_core/src/bug/fault_type.dart';
import 'package:media_core/src/models/bug/library.dart';

/// A hook whose fault execution is held open until the test lets it go.
class _GatedHook implements BugHook {
  final completers = <Completer<void>>[];

  @override
  String get name => 'gate';

  @override
  bool supports(FaultConfig config) => true;

  @override
  Future<void> onFault(FaultConfig config, {String? target, Object? metadata}) {
    final completer = Completer<void>();
    completers.add(completer);
    return completer.future;
  }
}

BugModeController _controller([BugModeConfig? config]) {
  return BugModeController(config: config ?? BugModeConfig.normal);
}

FaultConfig _config([FaultType? type]) {
  return FaultConfig.of(type: type ?? FaultType.delay);
}

void main() {
  group('FaultInjector.canInject', () {
    test('a healthy setup answers true', () {
      final injector = FaultInjector(
        modeController: _controller(),
        hooks: BugHooks(hooks: [_RecordingHookStub()]),
      );

      expect(injector.canInject(_config()), isTrue);
    });

    test('a disposed injector answers false', () {
      final controller = _controller();
      final injector = FaultInjector(modeController: controller)..dispose();

      expect(injector.canInject(_config()), isFalse);
    });

    test('an inactive bug mode answers false', () {
      final injector = FaultInjector(modeController: _controller(BugModeConfig.disabled));

      expect(injector.canInject(_config()), isFalse);
    });

    test('a disabled or invalid configuration answers false', () {
      final injector = FaultInjector(modeController: _controller());

      expect(injector.canInject(FaultConfig.of(type: FaultType.delay, enabled: false)), isFalse);
      // A configuration that fails its own validation would make inject()
      // throw, so the pre-check must already say no.
      expect(injector.canInject(FaultConfig.of(type: FaultType.delay, delay: const Duration(seconds: -1))), isFalse);
    });

    test('a configuration the mode refuses answers false', () {
      // safe mode refuses disruptive faults.
      final injector = FaultInjector(
        modeController: _controller(BugModeConfig.safe),
        hooks: BugHooks(hooks: [_RecordingHookStub()]),
      );

      expect(injector.canInject(_config()), isTrue); // deterministic survives safe mode
      expect(injector.canInject(_config(FaultType.backendFailure)), isFalse);
      expect(injector.isTypeAllowed(FaultType.backendFailure), isFalse);
    });

    test('a configuration with no supporting hook answers false', () {
      final injector = FaultInjector(modeController: _controller(), hooks: BugHooks());

      expect(injector.canInject(_config()), isFalse);
    });

    test('a saturated fault lane answers false', () async {
      final hook = _GatedHook();
      final injector = FaultInjector(
        modeController: _controller(BugModeConfig.normal),
        hooks: BugHooks(hooks: [hook]),
      );
      addTearDown(injector.dispose);

      final first = injector.inject(_config());
      final second = injector.inject(_config());

      expect(injector.activeFaultCount, 2);
      expect(injector.canInject(_config()), isFalse); // normal allows 2 concurrent faults

      hook.completers[0].complete();
      hook.completers[1].complete();
      await first;
      await second;
    });
  });

  group('FaultInjector.inject', () {
    test('a completed injection hands back an event with bookkeeping done', () async {
      final hook = _RecordingHookStub();
      final injector = FaultInjector(
        modeController: _controller(),
        hooks: BugHooks(hooks: [hook]),
      );
      addTearDown(injector.dispose);

      final event = await injector.inject(_config(), source: 'test', target: 'player-1', metadata: 'hint');

      expect(event.type, FaultType.delay);
      expect(event.source, 'test');
      expect(event.target, 'player-1');
      expect(event.metadata, 'hint');
      expect(event.faultId, startsWith('fault_delay_'));
      expect(injector.hasActiveFaults, isFalse);
      expect(injector.activeFaultCount, 0);
      expect(hook.calls, hasLength(1));
    });

    test('each injection mints its own id even in the same instant', () async {
      final hook = _RecordingHookStub();
      final injector = FaultInjector(
        modeController: _controller(BugModeConfig.aggressive),
        hooks: BugHooks(hooks: [hook]),
      );
      addTearDown(injector.dispose);

      final first = await injector.inject(_config());
      final second = await injector.inject(_config());

      expect(first.faultId, isNot(second.faultId));
      expect(injector.activeFaultIds, isEmpty);
    });

    test('the fault stays active while its hook runs', () async {
      final hook = _GatedHook();
      final injector = FaultInjector(
        modeController: _controller(),
        hooks: BugHooks(hooks: [hook]),
      );
      addTearDown(injector.dispose);

      final running = injector.inject(_config());

      expect(injector.hasActiveFaults, isTrue);
      expect(injector.activeFaultCount, 1);
      expect(injector.activeFaultIds, hasLength(1));

      hook.completers.single.complete();
      await running;

      expect(injector.hasActiveFaults, isFalse);
    });

    test('a saturated lane refuses to start a new fault', () async {
      final hook = _GatedHook();
      final injector = FaultInjector(
        modeController: _controller(BugModeConfig.normal),
        hooks: BugHooks(hooks: [hook]),
      );
      addTearDown(injector.dispose);

      final first = injector.inject(_config());
      final second = injector.inject(_config());

      expect(() => injector.inject(_config()), throwsStateError);

      hook.completers[0].complete();
      hook.completers[1].complete();
      await first;
      await second;
    });

    test('a disabled or invalid configuration is refused', () async {
      final injector = FaultInjector(modeController: _controller());
      addTearDown(injector.dispose);

      expect(() => injector.inject(FaultConfig.of(type: FaultType.delay, enabled: false)), throwsStateError);
      expect(
        () => injector.inject(FaultConfig.of(type: FaultType.delay, delay: const Duration(seconds: -1))),
        throwsStateError,
      );
    });

    test('an inactive bug mode is refused', () async {
      final injector = FaultInjector(modeController: _controller(BugModeConfig.disabled));
      addTearDown(injector.dispose);

      expect(() => injector.inject(_config()), throwsStateError);
    });

    test('a fault the mode refuses is refused with its type named', () async {
      final injector = FaultInjector(modeController: _controller(BugModeConfig.safe));
      addTearDown(injector.dispose);

      expect(() => injector.inject(_config(FaultType.backendFailure)), throwsStateError);
    });

    test('a fault with no supporting hook is refused', () async {
      final injector = FaultInjector(modeController: _controller(), hooks: BugHooks());
      addTearDown(injector.dispose);

      expect(() => injector.inject(_config()), throwsStateError);
    });

    test('tryInject answers null instead of throwing and an event on success', () async {
      final emptyInjector = FaultInjector(modeController: _controller(), hooks: BugHooks());
      addTearDown(emptyInjector.dispose);
      final workingInjector = FaultInjector(
        modeController: _controller(),
        hooks: BugHooks(hooks: [_RecordingHookStub()]),
      );
      addTearDown(workingInjector.dispose);

      expect(await emptyInjector.tryInject(_config()), isNull);
      expect((await workingInjector.tryInject(_config()))?.type, FaultType.delay);
    });

    test('injectSync stays asynchronous and answers the same event', () async {
      final injector = FaultInjector(
        modeController: _controller(),
        hooks: BugHooks(hooks: [_RecordingHookStub()]),
      );
      addTearDown(injector.dispose);

      final event = await injector.injectSync(_config());

      expect(event.type, FaultType.delay);
    });
  });

  group('FaultInjector.isTypeAllowed', () {
    test('each family asks its own permission row', () {
      final controller = BugModeController(config: BugModeConfig.aggressive);
      final injector = FaultInjector(modeController: controller);
      addTearDown(injector.dispose);

      expect(injector.isTypeAllowed(FaultType.delay), isTrue); // deterministic
      expect(injector.isTypeAllowed(FaultType.random), isTrue);
      expect(injector.isTypeAllowed(FaultType.backendFailure), isTrue); // disruptive
      expect(injector.isTypeAllowed(FaultType.memoryPressure), isTrue); // stress
      expect(injector.isTypeAllowed(FaultType.chaos), isFalse); // aggressive refuses chaos
    });

    test('a disposed injector allows nothing', () {
      final controller = _controller();
      final injector = FaultInjector(modeController: controller)..dispose();

      expect(injector.isTypeAllowed(FaultType.delay), isFalse);
      expect(injector.isTypeAllowed(FaultType.random), isFalse);
    });
  });

  group('FaultInjector events and lifecycle', () {
    test('createEvent records an event without running any hook', () {
      final hook = _RecordingHookStub();
      final injector = FaultInjector(
        modeController: _controller(),
        hooks: BugHooks(hooks: [hook]),
      );
      addTearDown(injector.dispose);

      final event = injector.createEvent(faultId: ' manual-1 ', config: _config(), source: 'manual');

      expect(event.faultId, 'manual-1'); // trimmed
      expect(hook.calls, isEmpty); // nothing executed
      expect(injector.hasActiveFaults, isFalse);
      expect(() => injector.createEvent(faultId: ' ', config: _config()), throwsArgumentError);
    });

    test('clearActiveFaults forgets the bookkeeping without touching hooks', () async {
      final hook = _GatedHook();
      final injector = FaultInjector(
        modeController: _controller(),
        hooks: BugHooks(hooks: [hook]),
      );
      addTearDown(injector.dispose);

      final running = injector.inject(_config());

      injector.clearActiveFaults();

      expect(injector.hasActiveFaults, isFalse);
      expect(injector.canInject(_config()), isTrue); // the lane is free again

      hook.completers.single.complete();
      await running;
    });

    test('dispose is idempotent and refuses further injections', () async {
      final injector = FaultInjector(modeController: _controller())
        ..dispose()
        ..dispose();

      expect(injector.isDisposed, isTrue);
      expect(() => injector.inject(_config()), throwsStateError);
      expect(() => injector.createEvent(faultId: 'f1', config: _config()), throwsStateError);
    });

    test('the mode controller and hooks stay reachable', () {
      final hooks = BugHooks();
      final controller = _controller();
      final injector = FaultInjector(modeController: controller, hooks: hooks);

      expect(injector.modeController, same(controller));
      expect(injector.hooks, same(hooks));
    });
  });
}

/// A hook that accepts everything and records the configs it served.
class _RecordingHookStub implements BugHook {
  final calls = <FaultConfig>[];

  @override
  String get name => 'stub';

  @override
  bool supports(FaultConfig config) => true;

  @override
  FutureOr<void> onFault(FaultConfig config, {String? target, Object? metadata}) {
    calls.add(config);
  }
}
