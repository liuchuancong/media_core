import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/bug/bug_hooks.dart';
import 'package:media_core/src/bug/fault_type.dart';
import 'package:media_core/src/models/bug/library.dart';

/// A hook that answers whether it supports a fault and records the calls it served.
class _RecordingHook implements BugHook {
  _RecordingHook(this.name, {this.accepts = true, this.onExecute});

  @override
  final String name;
  final bool accepts;
  final FutureOr<void> Function(FaultConfig config, String? target, Object? metadata)? onExecute;

  final calls = <FaultConfig>[];

  @override
  bool supports(FaultConfig config) => accepts;

  @override
  FutureOr<void> onFault(FaultConfig config, {String? target, Object? metadata}) {
    calls.add(config);
    return onExecute?.call(config, target, metadata);
  }
}

FaultConfig _config([FaultType? type]) {
  return FaultConfig.of(type: type ?? FaultType.delay);
}

void main() {
  group('BugHooks registry', () {
    test('a fresh registry holds nothing', () {
      final hooks = BugHooks();

      expect(hooks.isEmpty, isTrue);
      expect(hooks.isNotEmpty, isFalse);
      expect(hooks.length, 0);
    });

    test('register keeps insertion order and rejects duplicates', () {
      final hooks = BugHooks();
      final first = _RecordingHook('delay');
      final second = _RecordingHook('timeout');

      hooks
        ..register(first)
        ..register(second);

      expect(hooks.length, 2);
      expect(hooks.names, ['delay', 'timeout']);
      expect(hooks.values, [first, second]);
      expect(() => hooks.register(_RecordingHook('delay')), throwsStateError);
    });

    test('register refuses an empty name', () {
      final hooks = BugHooks();

      expect(() => hooks.register(_RecordingHook('  ')), throwsArgumentError);
    });

    test('names are matched after trimming', () {
      final hooks = BugHooks(hooks: [_RecordingHook('delay')]);

      expect(hooks.find('  delay '), same(hooks.find('delay')));
      expect(hooks.unregister('  delay '), isNotNull);
    });

    test('values and names answer unmodifiable collections', () {
      final hooks = BugHooks(hooks: [_RecordingHook('delay')]);

      expect(() => (hooks.values as List<BugHook>).add(_RecordingHook('x')), throwsUnsupportedError);
      expect(() => (hooks.names as List<String>).add('x'), throwsUnsupportedError);
    });

    test('unregister answers what it removed and null for strangers', () {
      final hook = _RecordingHook('delay');
      final hooks = BugHooks(hooks: [hook]);

      expect(hooks.unregister('delay'), same(hook));
      expect(hooks.unregister('delay'), isNull);
      expect(hooks.unregister(''), isNull);
    });
  });

  group('BugHooks registerOrReplace', () {
    test('a new name answers null because nothing was replaced', () {
      final hooks = BugHooks();

      expect(hooks.registerOrReplace(_RecordingHook('delay')), isNull);
      expect(hooks.length, 1);
    });

    test('a known name answers the hook it pushed out', () {
      final first = _RecordingHook('delay');
      final second = _RecordingHook('delay');
      final hooks = BugHooks(hooks: [first]);

      final replaced = hooks.registerOrReplace(second);

      expect(replaced, same(first));
      expect(hooks.find('delay'), same(second));
      expect(hooks.length, 1);
    });
  });

  group('BugHooks support lookup', () {
    test('findSupporting answers the first hook that takes the fault', () {
      final decline = _RecordingHook('decline', accepts: false);
      final accept = _RecordingHook('accept');
      final hooks = BugHooks(hooks: [decline, accept]);

      expect(hooks.findSupporting(_config()), same(accept));
      expect(hooks.findAllSupporting(_config()), [accept]);
      expect(hooks.canInject(_config()), isTrue);
    });

    test('an empty registry supports nothing', () {
      final hooks = BugHooks();

      expect(hooks.findSupporting(_config()), isNull);
      expect(hooks.canInject(_config()), isFalse);
      expect(hooks.findAllSupporting(_config()), isEmpty);
    });

    test('supports asks the named hook only', () {
      final hooks = BugHooks(hooks: [_RecordingHook('decline', accepts: false), _RecordingHook('accept')]);

      expect(hooks.supports('accept', _config()), isTrue);
      expect(hooks.supports('decline', _config()), isFalse);
      expect(hooks.supports('ghost', _config()), isFalse);
    });
  });

  group('BugHooks execution', () {
    test('inject serves the first supporting hook and reports it', () async {
      final decline = _RecordingHook('decline', accepts: false);
      final accept = _RecordingHook('accept');
      final hooks = BugHooks(hooks: [decline, accept]);
      final config = _config();

      final served = await hooks.inject(config, target: 'player-1', metadata: 'hint');

      expect(served, isTrue);
      expect(accept.calls, [config]);
      expect(decline.calls, isEmpty);
    });

    test('inject reports false instead of throwing when nobody supports', () async {
      final hooks = BugHooks();

      expect(await hooks.inject(_config()), isFalse);
    });

    test('injectFirst hands back the hook that ran', () async {
      final hook = _RecordingHook('accept');
      final hooks = BugHooks(hooks: [hook]);

      expect(await hooks.injectFirst(_config()), same(hook));
      expect(await BugHooks().injectFirst(_config()), isNull); // nobody registered
    });

    test('tryInject swallows a hook failure and answers false', () async {
      final broken = _RecordingHook('broken', onExecute: (_, _, _) => throw StateError('boom'));
      final hooks = BugHooks(hooks: [broken]);

      expect(await hooks.tryInject(_config()), isFalse);
    });

    test('tryInject answers true when the hook completes', () async {
      final hooks = BugHooks(hooks: [_RecordingHook('ok')]);

      expect(await hooks.tryInject(_config()), isTrue);
    });
  });

  group('BugHooks lifecycle', () {
    test('clear empties the registry', () {
      final hooks = BugHooks(hooks: [_RecordingHook('delay')])..clear();

      expect(hooks.isEmpty, isTrue);
    });

    test('dispose guards the mutating operations and forgets the hooks', () async {
      final hooks = BugHooks(hooks: [_RecordingHook('delay')])
        ..dispose() // disposal is synchronous and idempotent
        ..dispose();

      expect(hooks.isDisposed, isTrue);
      expect(hooks.isEmpty, isTrue); // the registry forgets, it does not own the hooks
      expect(hooks.find('delay'), isNull);
      expect(() => hooks.register(_RecordingHook('x')), throwsStateError);
      expect(hooks.clear, throwsStateError);
      expect(hooks.inject(_config()), throwsStateError); // execution is refused too
    });
  });
}
