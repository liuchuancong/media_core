import 'dart:async';

import 'package:clock/clock.dart' as clock_pkg;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/adapter/contract/player_adapter.dart';
import 'package:media_core/src/adapter/select/player_adapter_factory.dart';
import 'package:media_core/src/adapter/select/player_adapter_registry.dart';
import 'package:media_core/src/error/error_classifier.dart';
import 'package:media_core/src/error/player_error_category.dart';
import 'package:media_core/src/error/player_error_code.dart';
import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/identity/operation_id.dart';
import 'package:media_core/src/identity/request_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/error/error_context.dart';
import 'package:media_core/src/models/error/player_failure.dart';
import 'package:media_core/src/models/source/player_source.dart';
import 'package:media_core/src/recovery/ladder/recovery_context.dart';
import 'package:media_core/src/recovery/ladder/recovery_ladder.dart';
import 'package:media_core/src/recovery/ladder/recovery_ladder_event.dart';
import 'package:media_core/src/recovery/ladder/recovery_session.dart';
import 'package:media_core/src/recovery/plan/recovery_action.dart';
import 'package:media_core/src/recovery/plan/recovery_candidate_provider.dart';
import 'package:media_core/src/recovery/plan/recovery_step.dart';
import 'package:media_core/src/recovery/plan/recovery_target.dart';
import 'package:media_core/src/recovery/state/recovery_failure.dart';
import 'package:media_core/src/recovery/state/recovery_reason.dart';
import 'package:media_core/src/recovery/state/recovery_snapshot.dart';
import 'package:media_core/src/recovery/state/recovery_state.dart';
import 'package:media_core/src/testing/fake/fake_player_adapter.dart';

/// The recovery module's residual seams: reason classification, failure
/// normalization, the state/snapshot diagnostics pair, and the ladder's
/// refusal and escalation decisions. The retry-delay timing itself is
/// covered by `recovery_ladder_retry_delay_test.dart` and is not repeated here.
final PlayerSource current = PlayerSource.of(
  id: SourceId('current'),
  uri: Uri.parse('https://example.com/current.m3u8'),
);
final PlayerSource lineA = PlayerSource.of(id: SourceId('line-a'), uri: Uri.parse('https://example.com/a.mp4'));
final PlayerSource lineB = PlayerSource.of(id: SourceId('line-b'), uri: Uri.parse('https://example.com/b.mp4'));

final PlayerAdapterRegistration engineB = PlayerAdapterRegistration(
  id: 'engine-b',
  factory: _NeverFactory(),
  capabilities: const FakePlayerAdapterBehavior().capabilities,
);

RecoveryFailure stallFailure({RecoveryFailureSource source = RecoveryFailureSource.adapter}) {
  return RecoveryFailure.fromMessage('the stream stalled', source: source, sourceId: SourceId('current'));
}

void main() {
  /// Broadcast delivery lags the awaiting of `settled` by one microtask beat;
  /// this loop drains it without depending on real timing.
  Future<void> drain() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  /// Waits until [predicate] holds, bounded so a broken ladder fails the
  /// test instead of hanging it.
  Future<void> waitFor(bool Function() predicate) async {
    for (var i = 0; i < 500 && !predicate(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  group('RecoveryReason', () {
    test('every hint family lands its own reason', () {
      const cases = <(String, Type)>[
        ('socket connection refused', RecoveryReasonNetwork),
        ('http status 503 from the edge', RecoveryReasonNetwork),
        ('the open timed out', RecoveryReasonTimeout),
        ('codec cannot decode this stream', RecoveryReasonDecoder),
        ('surface detached while rendering', RecoveryReasonRenderer),
        ('404 not found', RecoveryReasonSource),
        ('out of memory', RecoveryReasonResource),
        ('failed to create the pipeline', RecoveryReasonInitialization),
        ('playback was aborted', RecoveryReasonInterrupted),
      ];

      for (final (message, kind) in cases) {
        expect(RecoveryReason.classify(message).runtimeType, kind, reason: 'message: $message');
      }
    });

    test('a message matching two families answers the earlier family', () {
      // Network hints are checked before timeout hints, and decoder before
      // renderer, so the overlap order is the classification order.
      expect(RecoveryReason.classify('connection timed out'), isA<RecoveryReasonNetwork>());
      expect(RecoveryReason.classify('the decoder surface died'), isA<RecoveryReasonDecoder>());
    });

    test('a quoted https url is not automatically a network problem', () {
      // The hint list deliberately has no bare 'http': every failure that
      // quotes a url would classify as network, including this one, which
      // is a verdict on the source, not the transport.
      final reason = RecoveryReason.classify('unsupported source type: https://example.com/live.m3u8');

      expect(reason, isA<RecoveryReasonSource>());
    });

    test('the error type is evidence when the words are not', () {
      final reason = RecoveryReason.classify('the engine gave up for no stated reason', _TimeoutWrapper());

      expect(reason, isA<RecoveryReasonTimeout>());
    });

    test('words with no hints stay unknown and flag no family', () {
      final reason = RecoveryReason.classify('zzz qqq mysterious gibberish');

      expect(reason.isUnknown, isTrue);
      expect(reason.isNetwork, isFalse);
      expect(reason.isTimeout, isFalse);
      expect(reason.isDecoder, isFalse);
      expect(reason.isRenderer, isFalse);
      expect(reason.isSource, isFalse);
      expect(reason.isInitialization, isFalse);
      expect(reason.isInterrupted, isFalse);
      expect(reason.isResource, isFalse);
    });

    test('each reason owns exactly its own flag', () {
      final cases = <(RecoveryReason, bool Function(RecoveryReason))>[
        (const RecoveryReason.network(), (r) => r.isNetwork),
        (const RecoveryReason.timeout(), (r) => r.isTimeout),
        (const RecoveryReason.decoder(), (r) => r.isDecoder),
        (const RecoveryReason.renderer(), (r) => r.isRenderer),
        (const RecoveryReason.source(), (r) => r.isSource),
        (const RecoveryReason.initialization(), (r) => r.isInitialization),
        (const RecoveryReason.interrupted(), (r) => r.isInterrupted),
        (const RecoveryReason.resource(), (r) => r.isResource),
      ];

      for (final (reason, flag) in cases) {
        expect(flag(reason), isTrue, reason: '$reason must claim its own flag');
        expect(flag(const RecoveryReason.unknown()), isFalse, reason: 'unknown must not claim $reason');
      }
    });
  });

  group('RecoveryFailure', () {
    test('a classified reason picks its own error code', () {
      const cases = <(String, PlayerErrorCode)>[
        ('socket connection refused', PlayerErrorCode.networkUnavailable),
        ('the open timed out', PlayerErrorCode.timeout),
        ('codec cannot decode this stream', PlayerErrorCode.decoderError),
        ('surface detached while rendering', PlayerErrorCode.rendererInitializationFailed),
        ('404 not found', PlayerErrorCode.sourceResolveFailed),
        ('failed to create the pipeline', PlayerErrorCode.backendOpenFailed),
        ('playback was aborted', PlayerErrorCode.superseded),
        ('out of memory', PlayerErrorCode.resourceUnavailable),
        ('zzz qqq mysterious gibberish', PlayerErrorCode.playbackFailed),
      ];

      for (final (message, code) in cases) {
        expect(RecoveryFailure.fromMessage(message).code, code, reason: 'message: $message');
      }
    });

    test('an explicit code beats the classifier but keeps the sniffed reason', () {
      final failure = RecoveryFailure.fromMessage('network down', code: PlayerErrorCode.playbackFailed);

      expect(failure.code, PlayerErrorCode.playbackFailed);
      expect(failure.effectiveReason.isNetwork, isTrue);
    });

    test('a failure built from an error without a message answers its code value', () {
      final failure = RecoveryFailure.fromFailure(PlayerFailure.of(code: PlayerErrorCode.networkUnavailable));

      expect(failure.message, PlayerErrorCode.networkUnavailable.value);
    });

    test('the error context supplies the uri', () {
      final failure = RecoveryFailure.fromFailure(
        PlayerFailure.of(
          code: PlayerErrorCode.playbackFailed,
          context: ErrorContext.of(uri: 'https://example.com/x'),
        ),
      );

      expect(failure.uri, 'https://example.com/x');
    });

    test('an explicit category and reason win, derivation stays consistent', () {
      const explicit = RecoveryFailure(
        code: PlayerErrorCode.networkUnavailable,
        message: 'zzz qqq mysterious gibberish',
        category: PlayerErrorCategory.internal,
        reason: RecoveryReasonDecoder(),
      );

      expect(explicit.effectiveCategory, PlayerErrorCategory.internal);
      expect(explicit.effectiveReason, isA<RecoveryReasonDecoder>());

      // The derived answer is exactly what the classifier would say.
      const derived = RecoveryFailure(code: PlayerErrorCode.networkUnavailable, message: 'words');
      expect(derived.effectiveCategory, ErrorClassifier.classify(PlayerErrorCode.networkUnavailable));
      expect(derived.effectiveReason.isUnknown, isTrue);
    });

    test('the stable key names the failing unit with dashes for holes', () {
      final bySource = const RecoveryFailure(
        code: PlayerErrorCode.playbackFailed,
        message: 'x',
      ).enriched(sourceId: SourceId('s1'), backendId: 'engine-a');
      const byUri = RecoveryFailure(code: PlayerErrorCode.playbackFailed, message: 'x', uri: 'https://example.com/u');
      const bare = RecoveryFailure(code: PlayerErrorCode.playbackFailed, message: 'x');

      // `PlayerErrorCode.value` is the wire name ('PLAYBACK_FAILED'), not
      // the dart identifier — the key must stay stable across both spellings.
      expect(bySource.stableKey, '${PlayerErrorCode.playbackFailed.value}|s1|engine-a');
      expect(byUri.stableKey, '${PlayerErrorCode.playbackFailed.value}|https://example.com/u|-');
      expect(bare.stableKey, '${PlayerErrorCode.playbackFailed.value}|-|-');
    });

    test('enrichment fills holes and never overwrites', () {
      final reporter = RecoveryFailure(code: PlayerErrorCode.playbackFailed, message: 'x', sourceId: SourceId('s1'));

      final filled = reporter.enriched(sourceId: SourceId('other'), backendId: 'engine-b');

      expect(filled.sourceId, SourceId('s1'));
      expect(filled.backendId, 'engine-b');
    });

    test('the map records the classified vocabulary', () {
      final failure = RecoveryFailure.fromMessage('socket connection refused', source: RecoveryFailureSource.watchdog);

      final map = failure.toMap();

      expect(map['reason'], failure.effectiveReason.toString());
      expect(map['category'], failure.effectiveCategory.value);
      expect(map['source'], 'watchdog');
      expect(map['stableKey'], failure.stableKey);
    });

    test('the bridge rebuilds the error module failure with its context', () {
      final plain = RecoveryFailure(code: PlayerErrorCode.playbackFailed, message: 'boom', cause: StateError('boom'));
      const located = RecoveryFailure(
        code: PlayerErrorCode.playbackFailed,
        message: 'boom',
        uri: 'https://u',
        backendId: 'engine-a',
      );

      final rebuiltPlain = plain.toFailure();
      final rebuiltLocated = located.toFailure();

      expect(rebuiltPlain.code, PlayerErrorCode.playbackFailed);
      expect(rebuiltPlain.message, 'boom');
      expect(rebuiltPlain.context, isNull);
      expect(rebuiltLocated.context, isNotNull);
      expect(rebuiltLocated.context?.uri, 'https://u');
      expect(rebuiltLocated.context?.backend, 'engine-a');
    });

    test('two reports differing only in their cause are equal', () {
      // The props list carries the classified vocabulary and identity, not
      // the raw cause, stack trace or metadata: deduplication keys on the
      // failing unit, so a second report with a fresh stack trace still
      // matches the first.
      final first = RecoveryFailure(code: PlayerErrorCode.playbackFailed, message: 'x', cause: StateError('a'));
      final second = RecoveryFailure(code: PlayerErrorCode.playbackFailed, message: 'x', cause: StateError('b'));

      expect(first, equals(second));
    });

    test('a watchdog report knows itself', () {
      final watchdog = RecoveryFailure.fromMessage('stall', source: RecoveryFailureSource.watchdog);
      final adapter = RecoveryFailure.fromMessage('stall', source: RecoveryFailureSource.adapter);

      expect(watchdog.isWatchdog, isTrue);
      expect(adapter.isWatchdog, isFalse);
    });
  });

  group('RecoveryState', () {
    test('a fresh state is idle with no attempts', () {
      const state = RecoveryState.initial();

      expect(state.isIdle, isTrue);
      expect(state.isTerminal, isFalse);
      expect(state.attempt, 0);
      expect(state.updatedAt, isNull);
    });

    test('retrying needs an active state and a retry-family action', () {
      const idle = RecoveryState.initial();
      final started = idle.start(action: const RecoveryAction.retry());
      final stopped = idle.start(action: const RecoveryAction.stop());
      final completed = started.complete();

      expect(idle.isRetrying, isFalse);
      expect(started.isRetrying, isTrue);
      expect(stopped.isRetrying, isFalse); // stop is active but asks for no attempt
      expect(completed.isRetrying, isFalse); // retry action but no longer active
    });

    test('starting keeps the attempt count until an attempt is recorded', () {
      final state = const RecoveryState.initial().start(action: const RecoveryAction.restart());

      expect(state.attempt, 0);

      final first = state.recordAttempt();
      final second = first.recordAttempt();

      expect(first.attempt, 1);
      expect(second.attempt, 2);
    });

    test('complete and exhaust are the two terminals and exclude each other', () {
      final base = const RecoveryState.initial().start(action: const RecoveryAction.retry());

      final done = base.complete();
      final spent = base.exhaust();

      expect(done.isTerminal, isTrue);
      expect(done.completed, isTrue);
      expect(done.exhausted, isFalse);
      expect(spent.isTerminal, isTrue);
      expect(spent.exhausted, isTrue);
      expect(spent.completed, isFalse);
    });

    test('cancelling keeps its attempts, resetting forgets them', () {
      final working = const RecoveryState.initial()
          .start(action: const RecoveryAction.reinitialize())
          .recordAttempt()
          .recordAttempt();

      final cancelled = working.cancel();
      final reset = cancelled.reset();

      expect(cancelled.attempt, 2);
      expect(cancelled.action, const RecoveryAction.none());
      expect(cancelled.isIdle, isTrue);
      expect(reset.attempt, 0);
    });

    test('a restored map forgives malformed fields and always answers none', () {
      final bare = RecoveryState.fromMap(const <String, dynamic>{});
      final malformed = RecoveryState.fromMap(const <String, dynamic>{'attempt': 'seven', 'active': 'yes'});
      final restored = RecoveryState.fromMap(const <String, dynamic>{
        'attempt': 3,
        'active': true,
        'completed': false,
        'exhausted': false,
        'updatedAt': '2026-01-02T03:04:05.000',
      });

      expect(bare.isIdle, isTrue);
      expect(malformed.attempt, 0);
      expect(malformed.active, isFalse);
      expect(restored.attempt, 3);
      expect(restored.active, isTrue);
      expect(restored.updatedAt, DateTime.parse('2026-01-02T03:04:05.000'));

      // The action is not round-tripped: a restored state never claims a decision.
      expect(bare.action, const RecoveryAction.none());
      expect(restored.action, const RecoveryAction.none());
    });

    test('the timestamps ride the injected clock zone and the map round-trips', () {
      final fakeNow = DateTime(2026, 1, 2, 3, 4, 5);

      clock_pkg.withClock(clock_pkg.Clock.fixed(fakeNow), () {
        final state = const RecoveryState.initial().start(action: const RecoveryAction.retry()).recordAttempt();

        expect(state.updatedAt, fakeNow);

        final restored = RecoveryState.fromMap(state.toMap());

        expect(restored.attempt, 1);
        expect(restored.active, isTrue);
        expect(restored.updatedAt, fakeNow);
      });
    });
  });

  group('RecoveryAction', () {
    test('retry-family actions ask for another attempt, none and stop end recovery', () {
      const cases = <(RecoveryAction, bool, bool)>[
        (RecoveryAction.none(), false, true),
        (RecoveryAction.retry(), true, false),
        (RecoveryAction.restart(), true, false),
        (RecoveryAction.reinitialize(), true, false),
        (RecoveryAction.stop(), false, true),
      ];

      for (final (action, requiresRetry, terminal) in cases) {
        expect(action.requiresRetry, requiresRetry, reason: '$action');
        expect(action.isTerminal, terminal, reason: '$action');
      }
    });

    test('each action names itself', () {
      expect(const RecoveryAction.none().toString(), 'RecoveryActionNone');
      expect(const RecoveryAction.retry().toString(), 'RecoveryActionRetry');
      expect(const RecoveryAction.restart().toString(), 'RecoveryActionRestart');
      expect(const RecoveryAction.reinitialize().toString(), 'RecoveryActionReinitialize');
      expect(const RecoveryAction.stop().toString(), 'RecoveryActionStop');
    });
  });

  group('RecoveryStep', () {
    test('the named constructors fill their own fields', () {
      const reopen = RecoveryStep.reopen(index: 0);
      final line = RecoveryStep.nextLine(index: 1, source: lineA);
      const backend = RecoveryStep.nextBackend(index: 2, backendId: 'engine-b');
      const wait = RecoveryStep.backoff(index: 3, delay: Duration(seconds: 2));

      expect(reopen.kind, RecoveryStepKind.sameBackendReopen);
      expect(line.kind, RecoveryStepKind.nextLine);
      expect(backend.kind, RecoveryStepKind.nextBackend);
      expect(backend.backendId, 'engine-b');
      expect(wait.kind, RecoveryStepKind.backoff);
      expect(wait.delay, const Duration(seconds: 2));
    });

    test('the label spells the kind, its number and its subject', () {
      final reopen = RecoveryStep.reopen(index: 0, source: lineA);
      final line = RecoveryStep.nextLine(index: 1, source: lineB);
      const backend = RecoveryStep.nextBackend(index: 1, backendId: 'engine-b');
      const wait = RecoveryStep.backoff(index: 2, delay: Duration(milliseconds: 1500));

      expect(reopen.label, 'sameBackendReopen#1');
      expect(line.label, 'nextLine#2(https://example.com/b.mp4)');
      expect(backend.label, 'nextBackend#2(engine-b)');
      expect(wait.label, 'backoff#3(1500ms)');
    });

    test('backoff is the only step that touches nothing', () {
      expect(const RecoveryStep.reopen(index: 0).isPhysical, isTrue);
      expect(RecoveryStep.nextLine(index: 0, source: lineA).isPhysical, isTrue);
      expect(const RecoveryStep.nextBackend(index: 0, backendId: 'engine-b').isPhysical, isTrue);
      expect(const RecoveryStep.backoff(index: 0, delay: Duration(seconds: 1)).isPhysical, isFalse);
    });

    test('steps are equal by kind, rank and subject, not by url spelling', () {
      final first = PlayerSource.of(id: SourceId('line-a'), uri: Uri.parse('https://example.com/a.mp4'));
      final respelled = PlayerSource.of(id: SourceId('line-a'), uri: Uri.parse('https://mirror.example.com/a.mp4'));

      expect(RecoveryStep.nextLine(index: 0, source: first), RecoveryStep.nextLine(index: 0, source: respelled));
      expect(RecoveryStep.nextLine(index: 0, source: first), isNot(RecoveryStep.nextLine(index: 1, source: first)));
    });
  });

  group('RecoveryCandidates, target events and context', () {
    test('an empty candidate set answers empty and counts both shelves', () {
      expect(RecoveryCandidates.none.isEmpty, isTrue);

      final mixed = RecoveryCandidates(sources: [lineA, lineB], backends: [engineB]);

      expect(mixed.isEmpty, isFalse);
      expect(mixed.isNotEmpty, isTrue);
      expect(mixed.length, 3);
      expect(mixed.toString(), 'RecoveryCandidates(lines: 2, backends: 1)');
    });

    test('candidate sets are equal by identity lists', () {
      final first = RecoveryCandidates(sources: [lineA], backends: [engineB]);
      final second = RecoveryCandidates(sources: [lineA], backends: [engineB]);

      expect(first, equals(second));
    });

    test('a target event answers its own outcome', () {
      const step = RecoveryStep.reopen(index: 0);
      const started = RecoveryTargetEvent(kind: RecoveryTargetEventKind.stepStarted, step: step);
      const succeeded = RecoveryTargetEvent(kind: RecoveryTargetEventKind.stepSucceeded, step: step);
      const failed = RecoveryTargetEvent(kind: RecoveryTargetEventKind.stepFailed, step: step);
      const aborted = RecoveryTargetEvent(kind: RecoveryTargetEventKind.aborted, step: step);

      expect(succeeded.succeeded, isTrue);
      expect(failed.failed, isTrue);
      expect(aborted.aborted, isTrue);
      expect(started.succeeded, isFalse);
      expect(started.toString(), contains('stepStarted'));
    });

    test('a context answers what it identifies and spells its reason', () {
      const bare = RecoveryContext(reason: RecoveryReason.unknown());
      final full = RecoveryContext(
        reason: const RecoveryReason.network(),
        operationId: OperationId('op'),
        requestId: RequestId('req'),
        sourceId: SourceId('s1'),
        generationId: GenerationId('g1'),
        message: 'the wire went quiet',
      );

      expect(bare.hasOperation, isFalse);
      expect(bare.hasRequest, isFalse);
      expect(bare.hasSource, isFalse);
      expect(bare.hasGeneration, isFalse);
      expect(full.hasOperation, isTrue);
      expect(full.hasRequest, isTrue);
      expect(full.hasSource, isTrue);
      expect(full.hasGeneration, isTrue);
      expect(full.toMap()['reason'], 'RecoveryReasonNetwork');
    });
  });

  group('RecoverySession and snapshot', () {
    test('a session defaults to untouched playback state', () {
      final session = RecoverySession(failure: stallFailure());

      expect(session.hasSource, isFalse);
      expect(session.hasSourceCandidates, isFalse);
      expect(session.hasBackendCandidates, isFalse);
      expect(session.hasAlternatives, isFalse);
      expect(session.position, Duration.zero);
      expect(session.wasPlaying, isFalse);
      expect(session.volume, 1.0);
      expect(session.rate, 1.0);
      expect(session.attempt, 0);
    });

    test('alternatives exist when either shelf is stocked', () {
      expect(RecoverySession(failure: stallFailure()).hasAlternatives, isFalse);
      expect(RecoverySession(failure: stallFailure(), sourceCandidates: [lineA]).hasAlternatives, isTrue);
      expect(RecoverySession(failure: stallFailure(), backendCandidates: [engineB]).hasAlternatives, isTrue);
    });

    test('the label names the playing unit with dashes for holes', () {
      final playing = RecoverySession(failure: stallFailure(), source: current, backendId: 'engine-a');
      final fromFailure = RecoverySession(
        failure: RecoveryFailure.fromMessage('x', uri: 'https://fallback.example.com/v'),
      );
      final silent = RecoverySession(failure: RecoveryFailure.fromMessage('x'));

      expect(playing.label, 'https://example.com/current.m3u8@engine-a');
      expect(fromFailure.label, 'https://fallback.example.com/v@-');
      expect(silent.label, '-@-');
    });

    test('the session map stays log-sized and nests the failure', () {
      final session = RecoverySession(
        failure: stallFailure(),
        sourceCandidates: [lineA, lineB],
        backendCandidates: [engineB],
        position: const Duration(seconds: 12),
        wasPlaying: true,
      );

      final map = session.toMap();

      expect(map['sourceCandidates'], <String>['https://example.com/a.mp4', 'https://example.com/b.mp4']);
      expect(map['backendCandidates'], <String>['engine-b']);
      expect(map['positionMs'], 12000);
      expect(map['wasPlaying'], isTrue);
      expect((map['failure'] as Map<String, dynamic>)['message'], 'the stream stalled');
    });

    test('a snapshot delegates its state and answers its context', () {
      const idle = RecoveryState.initial();
      final busy = idle.start(action: const RecoveryAction.retry()).recordAttempt();
      final context = RecoveryContext(reason: const RecoveryReason.network(), sourceId: SourceId('s1'));

      final withContext = RecoverySnapshot.fromState(busy, context: context);
      final withoutContext = RecoverySnapshot.fromState(idle);

      expect(withContext.action, busy.action);
      expect(withContext.attempt, 1);
      expect(withContext.active, isTrue);
      expect(withContext.isIdle, isFalse);
      expect(withContext.hasContext, isTrue);
      expect(withoutContext.hasContext, isFalse);
      expect(withoutContext.isIdle, isTrue);
      expect(withoutContext.isTerminal, isFalse);
    });

    test('the snapshot map nests both halves and tolerates a missing context', () {
      final snapshot = RecoverySnapshot.fromState(const RecoveryState.initial());

      final map = snapshot.toMap();

      expect(map['state'], isA<Map<String, dynamic>>());
      expect(map['context'], isNull);
      expect(snapshot.copyWith(context: const RecoveryContext(reason: RecoveryReason.unknown())).hasContext, isTrue);
    });
  });

  group('the ladder refuses what it must not recover', () {
    test('a suspended ladder refuses reports until it resumes', () async {
      final target = _ScriptedTarget(reopenSucceeds: true);
      final ladder = _ladder(
        target: target,
        candidates: RecoveryCandidates(sources: [lineA]),
      );
      addTearDown(ladder.dispose);

      ladder.suspend();
      expect(ladder.report(stallFailure()), isFalse);
      expect(ladder.status, RecoveryLadderStatus.suspended);

      ladder.resume();
      expect(ladder.status, RecoveryLadderStatus.idle);
      expect(ladder.report(stallFailure()), isTrue);
      await ladder.settled;

      expect(ladder.status, RecoveryLadderStatus.completed);
    });

    test('a second reporter while a sweep runs is turned away', () async {
      final target = _ScriptedTarget(reopenSucceeds: true);
      final gate = Completer<void>();
      target.reopenGate = gate;
      final ladder = _ladder(target: target);
      addTearDown(ladder.dispose);

      expect(ladder.report(stallFailure()), isTrue);
      await waitFor(() => target.ran.isNotEmpty);
      expect(ladder.report(stallFailure()), isFalse, reason: 'one run at a time');

      gate.complete();
      await ladder.settled;

      expect(ladder.status, RecoveryLadderStatus.completed);
    });

    test('the four lifecycle codes are not recovery material', () {
      final target = _ScriptedTarget(reopenSucceeds: true);
      final ladder = _ladder(target: target);
      addTearDown(ladder.dispose);

      const terminal = <PlayerErrorCode>[
        PlayerErrorCode.cancelled,
        PlayerErrorCode.superseded,
        PlayerErrorCode.staleGeneration,
        PlayerErrorCode.disposed,
      ];

      for (final code in terminal) {
        expect(
          ladder.report(RecoveryFailure(code: code, message: 'lifecycle')),
          isFalse,
          reason: '$code',
        );
      }

      expect(ladder.status, RecoveryLadderStatus.idle);
      expect(target.ran, isEmpty);
    });

    test('a target with nothing open is refused before a sweep starts', () async {
      final target = _ScriptedTarget()..recoverable = false;
      final events = <RecoveryLadderEvent>[];
      final ladder = _ladder(target: target);
      addTearDown(ladder.dispose);
      final subscription = ladder.events.listen(events.add);
      addTearDown(subscription.cancel);

      expect(ladder.report(stallFailure()), isFalse);
      await drain();

      expect(ladder.status, RecoveryLadderStatus.idle);
      expect(events, isEmpty, reason: 'a refusal is not a run');
    });

    test('a disposed ladder answers every report and re-dispose is quiet', () async {
      final target = _ScriptedTarget(reopenSucceeds: true);
      final ladder = _ladder(target: target);

      await ladder.dispose();
      await ladder.dispose();

      expect(ladder.report(stallFailure()), isFalse);
      expect(ladder.status, RecoveryLadderStatus.disposed);
      await expectLater(ladder.events, emitsDone);
    });
  });

  group('the ladder escalates through its rungs', () {
    test('a source verdict skips the reopen rung', () async {
      // Reopen would succeed if asked — the ladder must not ask; the lines
      // refuse so the sweep escalates through both and exhausts.
      final target = _ScriptedTarget(reopenSucceeds: true, failingLines: {lineA.id.value, lineB.id.value});
      final events = <RecoveryLadderEvent>[];
      final ladder = _ladder(
        target: target,
        candidates: RecoveryCandidates(sources: [lineA, lineB]),
      );
      addTearDown(ladder.dispose);
      final subscription = ladder.events.listen(events.add);
      addTearDown(subscription.cancel);

      // Reopen would succeed if asked — the ladder must not ask.
      expect(ladder.report(RecoveryFailure.fromMessage('404 not found')), isTrue);
      await ladder.settled;
      await drain();

      expect(target.ran.map((step) => step.kind), <RecoveryStepKind>[
        RecoveryStepKind.nextLine,
        RecoveryStepKind.nextLine,
      ]);
      final started = events.whereType<RecoveryLadderStarted>().single;
      expect(started.plan, <RecoveryStepKind>[RecoveryStepKind.nextLine, RecoveryStepKind.nextBackend]);
      expect(ladder.status, RecoveryLadderStatus.exhausted);
    });

    test('a stall escalates reopen, then lines, then reports exhausted', () async {
      final target = _ScriptedTarget(failingLines: {lineA.id.value, lineB.id.value});
      final events = <RecoveryLadderEvent>[];
      final ladder = _ladder(
        target: target,
        candidates: RecoveryCandidates(sources: [lineA, lineB]),
      );
      addTearDown(ladder.dispose);
      final subscription = ladder.events.listen(events.add);
      addTearDown(subscription.cancel);

      expect(ladder.report(stallFailure()), isTrue);
      await ladder.settled;
      await drain();

      expect(target.ran.map((step) => step.kind).toList(), <RecoveryStepKind>[
        RecoveryStepKind.sameBackendReopen,
        RecoveryStepKind.nextLine,
        RecoveryStepKind.nextLine,
      ]);
      expect(ladder.attempt, 3);
      expect(ladder.status, RecoveryLadderStatus.exhausted);
      final exhausted = events.whereType<RecoveryLadderExhausted>().single;
      expect(exhausted.attempt, 3);
      expect(exhausted.message, contains('Every allowed source has been tried'));
    });

    test('a fresh line ends the run the moment it opens cleanly', () async {
      final target = _ScriptedTarget(failingLines: {lineA.id.value});
      final events = <RecoveryLadderEvent>[];
      final ladder = _ladder(
        target: target,
        candidates: RecoveryCandidates(sources: [lineA, lineB]),
      );
      addTearDown(ladder.dispose);
      final subscription = ladder.events.listen(events.add);
      addTearDown(subscription.cancel);

      expect(ladder.report(stallFailure()), isTrue);
      await ladder.settled;
      await drain();

      expect(ladder.status, RecoveryLadderStatus.completed);
      expect(target.ran, hasLength(3));
      final completed = events.whereType<RecoveryLadderCompleted>().single;
      expect(completed.step?.kind, RecoveryStepKind.nextLine);
      expect(completed.step?.sourceId, lineB.id);
    });

    test('a backend swap is the last rung of one run', () async {
      final target = _ScriptedTarget(failingLines: {lineA.id.value, lineB.id.value});
      final ladder = _ladder(
        target: target,
        candidates: RecoveryCandidates(sources: [lineA, lineB], backends: [engineB]),
      );
      addTearDown(ladder.dispose);

      expect(ladder.report(stallFailure()), isTrue);
      await ladder.settled;

      expect(ladder.status, RecoveryLadderStatus.completed);
      expect(target.ran, hasLength(4));
      final last = target.ran.last;
      expect(last.kind, RecoveryStepKind.nextBackend);
      expect(last.backendId, 'engine-b');
      expect(ladder.recoveries, 0, reason: 'a first-run completion owes no retry rounds');
    });

    test('each kind counts its own rungs from zero', () async {
      final target = _ScriptedTarget(failingLines: {lineA.id.value, lineB.id.value}, failingBackends: {'engine-b'});
      final ladder = _ladder(
        target: target,
        candidates: RecoveryCandidates(sources: [lineA, lineB], backends: [engineB]),
      );
      addTearDown(ladder.dispose);

      expect(ladder.report(stallFailure()), isTrue);
      await ladder.settled;

      // `RecoveryStep.index` promises a zero-based count *within its kind*:
      // reopen spent one attempt, yet the first line still starts at zero.
      expect(target.ran[0].kind, RecoveryStepKind.sameBackendReopen);
      expect(target.ran[0].index, 0);
      expect(target.ran[1].kind, RecoveryStepKind.nextLine);
      expect(target.ran[1].index, 0);
      expect(target.ran[2].kind, RecoveryStepKind.nextLine);
      expect(target.ran[2].index, 1);
      expect(target.ran[3].kind, RecoveryStepKind.nextBackend);
      expect(target.ran[3].index, 0);
      expect(ladder.attempt, 4, reason: 'the global attempt counter is a different number');
    });

    test('a throwing provider ends the run on the original failure', () async {
      final target = _ScriptedTarget();
      final events = <RecoveryLadderEvent>[];
      final ladder = RecoveryLadder(
        target: target,
        candidates: const _ThrowingCandidates(),
        retryRoundDelays: const <Duration>[],
      );
      addTearDown(ladder.dispose);
      final subscription = ladder.events.listen(events.add);
      addTearDown(subscription.cancel);

      final failure = stallFailure();
      expect(ladder.report(failure), isTrue);
      await ladder.settled;
      await drain();

      expect(ladder.status, RecoveryLadderStatus.exhausted);
      final exhausted = events.whereType<RecoveryLadderExhausted>().single;
      expect(exhausted.failure?.code, failure.code, reason: 'the provider crash must not relabel the cause');
      expect(exhausted.failure?.message, failure.message);
    });
  });

  group('the ladder answers the lifecycle', () {
    test('an exhausted sweep spends its retry rounds before giving up', () async {
      final target = _ScriptedTarget(failingLines: {lineA.id.value, lineB.id.value});
      final events = <RecoveryLadderEvent>[];
      final ladder = _ladder(
        target: target,
        candidates: RecoveryCandidates(sources: [lineA, lineB]),
        retryRoundDelays: const [Duration(milliseconds: 30)],
      );
      addTearDown(ladder.dispose);
      final subscription = ladder.events.listen(events.add);
      addTearDown(subscription.cancel);

      expect(ladder.report(stallFailure()), isTrue);
      await ladder.settled;
      await drain();

      // The first exhaustion schedules a round, so it is *not* the terminal
      // event yet — the status stands while the round is pending.
      expect(ladder.status, RecoveryLadderStatus.exhausted);
      expect(events.whereType<RecoveryLadderExhausted>(), isEmpty);

      await waitFor(() => events.whereType<RecoveryLadderExhausted>().isNotEmpty);
      await drain();

      expect(events.whereType<RecoveryLadderExhausted>(), hasLength(1), reason: 'rounds spent, now the run gives up');
      expect(ladder.recoveries, 1);
      expect(events.whereType<RecoveryLadderStarted>(), hasLength(2), reason: 'the round swept once more');
    });

    test('a reset while a round is pending cancels the round quietly', () async {
      final target = _ScriptedTarget(failingLines: {lineA.id.value, lineB.id.value});
      final events = <RecoveryLadderEvent>[];
      final ladder = _ladder(
        target: target,
        candidates: RecoveryCandidates(sources: [lineA, lineB]),
        retryRoundDelays: const [Duration(milliseconds: 200)],
      );
      addTearDown(ladder.dispose);
      final subscription = ladder.events.listen(events.add);
      addTearDown(subscription.cancel);

      expect(ladder.report(stallFailure()), isTrue);
      await ladder.settled;
      expect(ladder.status, RecoveryLadderStatus.exhausted);

      ladder.reset();
      await Future<void>.delayed(const Duration(milliseconds: 260));
      await drain();

      expect(target.ran, hasLength(3), reason: 'the pending round never ran its sweep');
      expect(ladder.status, RecoveryLadderStatus.idle);
      expect(events.whereType<RecoveryLadderExhausted>(), isEmpty);
    });

    test('suspending a running sweep lands it in suspended and refuses more', () async {
      final target = _ScriptedTarget(reopenSucceeds: true);
      final gate = Completer<void>();
      target.reopenGate = gate;
      final events = <RecoveryLadderEvent>[];
      final ladder = _ladder(target: target);
      addTearDown(ladder.dispose);
      final subscription = ladder.events.listen(events.add);
      addTearDown(subscription.cancel);

      expect(ladder.report(stallFailure()), isTrue);
      await waitFor(() => target.ran.isNotEmpty);

      ladder.suspend();
      gate.complete();
      await ladder.settled;
      await drain();

      expect(ladder.status, RecoveryLadderStatus.suspended);
      final cancelled = events.whereType<RecoveryLadderCancelled>().single;
      expect(cancelled.attempt, 1);
      expect(ladder.report(stallFailure()), isFalse, reason: 'a user takeover is a recovery boundary');

      ladder.resume();
      expect(ladder.report(stallFailure()), isTrue);
      await ladder.settled;

      expect(ladder.status, RecoveryLadderStatus.completed);
    });

    test('a target that aborts stops the sweep instead of thrashing', () async {
      final target = _ScriptedTarget();
      final gate = Completer<void>();
      target.reopenGate = gate;
      final events = <RecoveryLadderEvent>[];
      final ladder = _ladder(
        target: target,
        candidates: RecoveryCandidates(sources: [lineA, lineB]),
      );
      addTearDown(ladder.dispose);
      final subscription = ladder.events.listen(events.add);
      addTearDown(subscription.cancel);

      expect(ladder.report(stallFailure()), isTrue);
      await waitFor(() => target.ran.isNotEmpty);

      target.abortTarget(target.ran.last);
      gate.complete();
      await ladder.settled;
      await drain();

      expect(ladder.status, RecoveryLadderStatus.idle);
      final cancelled = events.whereType<RecoveryLadderCancelled>().single;
      expect(cancelled.message, contains('no longer recover'));
    });

    test('resetting an idle ladder emits nothing and stays idle', () async {
      final target = _ScriptedTarget(reopenSucceeds: true);
      final events = <RecoveryLadderEvent>[];
      final ladder = _ladder(target: target);
      addTearDown(ladder.dispose);
      final subscription = ladder.events.listen(events.add);
      addTearDown(subscription.cancel);

      ladder.reset();
      await drain();

      expect(ladder.status, RecoveryLadderStatus.idle);
      expect(events, isEmpty);
    });

    test('the snapshot tells the legacy state story', () async {
      final idleLadder = _ladder(target: _ScriptedTarget());
      addTearDown(idleLadder.dispose);
      expect(idleLadder.snapshot.isIdle, isTrue);
      expect(idleLadder.snapshot.action, const RecoveryAction.none());
      expect(idleLadder.snapshot.hasContext, isFalse);

      final doneLadder = _ladder(
        target: _ScriptedTarget(reopenSucceeds: true),
        candidates: RecoveryCandidates(sources: [lineA]),
      );
      addTearDown(doneLadder.dispose);
      doneLadder.report(stallFailure());
      await doneLadder.settled;
      // Legacy shape: a completed run still prescribes retry — completed is
      // not a decision the diagnostics snapshot makes, it only mirrors the
      // status the ladder landed in.
      expect(doneLadder.snapshot.completed, isTrue);
      expect(doneLadder.snapshot.action, const RecoveryAction.retry());
      expect(doneLadder.snapshot.hasContext, isTrue);
      expect(doneLadder.snapshot.context?.metadata['reporter'], 'adapter');
      expect(doneLadder.snapshot.context?.reason.isUnknown, isTrue);

      final spentLadder = _ladder(
        target: _ScriptedTarget(failingLines: {lineA.id.value}),
        candidates: RecoveryCandidates(sources: [lineA]),
      );
      addTearDown(spentLadder.dispose);
      spentLadder.report(stallFailure());
      await spentLadder.settled;

      expect(spentLadder.snapshot.exhausted, isTrue);
      expect(spentLadder.snapshot.action, const RecoveryAction.stop());
    });
  });
}

/// The failure message names no hint family, so classification only has the
/// error's runtime type to work with.
final class _TimeoutWrapper implements Exception {}

/// A backend factory no test ever builds from: it only stocks candidate lists.
final class _NeverFactory implements PlayerAdapterFactory {
  @override
  PlayerAdapter create(String id) => throw UnimplementedError('backend candidates are inert in these tests');

  @override
  bool supports(String id) => false;
}

/// A recovery target whose every answer is scripted, recording each step it
/// was asked to run.
final class _ScriptedTarget implements RecoveryTarget {
  _ScriptedTarget({
    this.reopenSucceeds = false,
    Set<String> failingLines = const <String>{},
    Set<String> failingBackends = const <String>{},
  }) : _failingLines = failingLines,
       _failingBackends = failingBackends;

  bool recoverable = true;
  bool reopenSucceeds;
  final Set<String> _failingLines;
  final Set<String> _failingBackends;
  final List<RecoveryStep> ran = <RecoveryStep>[];

  /// The first reopen call parks on this gate, so a test can suspend or
  /// abort while a step is in flight.
  Completer<void>? reopenGate;

  final StreamController<RecoveryTargetEvent> _execution = StreamController<RecoveryTargetEvent>.broadcast();

  void abortTarget(RecoveryStep step) {
    _execution.add(RecoveryTargetEvent(kind: RecoveryTargetEventKind.aborted, step: step));
  }

  @override
  bool get isRecoveryAvailable => recoverable;

  @override
  Stream<RecoveryTargetEvent> get executionEvents => _execution.stream;

  @override
  RecoverySession buildRecoverySession(RecoveryFailure failure, RecoveryCandidates candidates) {
    return RecoverySession(
      failure: failure,
      source: current,
      sourceCandidates: candidates.sources,
      backendCandidates: candidates.backends,
      position: const Duration(seconds: 12),
      wasPlaying: true,
      backendId: 'engine-a',
    );
  }

  @override
  Future<void> reopenForRecovery(RecoveryStep step, RecoverySession session) async {
    ran.add(step);

    final gate = reopenGate;
    if (gate != null) {
      await gate.future;
    }

    final succeeds = switch (step.kind) {
      RecoveryStepKind.sameBackendReopen => reopenSucceeds,
      RecoveryStepKind.nextLine => !_failingLines.contains(step.source?.id.value),
      _ => false,
    };

    if (!succeeds) {
      throw StateError('${step.label} refused');
    }
  }

  @override
  Future<void> swapToForRecovery(RecoveryStep step, RecoverySession session) async {
    ran.add(step);

    if (_failingBackends.contains(step.backendId)) {
      throw StateError('${step.label} refused');
    }
  }
}

/// Candidates that fall over before the ladder sees a single one: the sweep
/// itself has to survive and end on the failure it was handed.
final class _ThrowingCandidates implements RecoveryCandidateProvider {
  const _ThrowingCandidates();

  @override
  RecoveryCandidates candidatesFor(RecoveryFailure failure) {
    throw StateError('the candidate shelf collapsed');
  }
}

RecoveryLadder _ladder({
  required RecoveryTarget target,
  RecoveryCandidates candidates = RecoveryCandidates.none,
  List<Duration> retryRoundDelays = const <Duration>[],
}) {
  return RecoveryLadder(target: target, candidates: _FixedCandidates(candidates), retryRoundDelays: retryRoundDelays);
}

final class _FixedCandidates implements RecoveryCandidateProvider {
  const _FixedCandidates(this.answer);

  final RecoveryCandidates answer;

  @override
  RecoveryCandidates candidatesFor(RecoveryFailure failure) => answer;
}
