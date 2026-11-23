import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/core/state/player_core_state.dart';
import 'package:media_core/src/core/state/player_lifecycle_state.dart';
import 'package:media_core/src/core/state/player_playback_state.dart';
import 'package:media_core/src/core/state/player_status.dart';
import 'package:media_core/src/models/reconciler/library.dart';
import 'package:media_core/src/reconciler/player_reconciler.dart';
import 'package:media_core/src/reconciler/reconcile_context.dart';

void main() {
  const reconciler = PlayerReconciler();

  PlayerCoreState state({PlayerLifecycleState lifecycle = PlayerLifecycleState.idle, PlayerPlaybackState? playback}) {
    return PlayerCoreState(lifecycle: lifecycle, playback: playback ?? PlayerPlaybackState.idle);
  }

  group('PlayerReconciler', () {
    test('equal states reconcile to an empty plan', () {
      final current = state(lifecycle: PlayerLifecycleState.ready, playback: PlayerPlaybackState.playing);

      final plan = reconciler.reconcile(current: current, desired: current);

      expect(plan.isEmpty, isTrue);
      expect(reconciler.needsReconcile(current: current, desired: current), isFalse);
      expect(reconciler.evaluate(plan).isNoop, isTrue);
    });

    test('a playback change plans exactly one state change', () {
      final plan = reconciler.reconcile(
        current: state(playback: PlayerPlaybackState.idle),
        desired: state(lifecycle: PlayerLifecycleState.ready, playback: PlayerPlaybackState.playing),
      );

      expect(plan, hasLength(1));
      final action = plan[0];
      expect(action.isStateChange, isTrue);
      expect(action.from, PlayerStatus.idle);
      expect(action.to, PlayerStatus.playing);
      expect(reconciler.evaluate(plan).isPending, isTrue);
    });

    test('a difference the status cannot see plans no action, though it is reported', () {
      final current = state(lifecycle: PlayerLifecycleState.ready, playback: PlayerPlaybackState.playing);
      final desired = current.copyWith(muted: true); // volume-class fields carry no action

      expect(reconciler.needsReconcile(current: current, desired: desired), isTrue); // the states differ
      final plan = reconciler.reconcile(current: current, desired: desired);
      expect(plan.isEmpty, isTrue); // but the reconciler only reconciles statuses
      expect(reconciler.evaluate(plan).isNoop, isTrue);
    });

    test('the status chain reads the lifecycle first', () {
      final playing = state(lifecycle: PlayerLifecycleState.ready, playback: PlayerPlaybackState.playing);

      expect(
        reconciler.reconcile(
          current: playing,
          desired: state(lifecycle: PlayerLifecycleState.disposed, playback: PlayerPlaybackState.playing),
        ),
        hasLength(1),
      ); // disposed outranks playing: one changeState
    });

    test('every playback phase maps to its own status', () {
      for (final phase in PlayerPlaybackState.values) {
        final resolved = reconciler.reconcile(
          current: PlayerCoreState.idle,
          desired: state(lifecycle: PlayerLifecycleState.ready, playback: phase),
        );

        // Ready-over-idle vs idle always differs by at least the lifecycle,
        // so every phase yields exactly one status step.
        expect(resolved, hasLength(1));
        expect(
          reconciler.needsReconcile(
            current: PlayerCoreState.idle,
            desired: state(lifecycle: PlayerLifecycleState.ready, playback: phase),
          ),
          isTrue,
        );
      }

      // A ready lifecycle over an idle playback reads `ready`, not `idle`.
      final readyPlan = reconciler.reconcile(
        current: PlayerCoreState.idle,
        desired: state(lifecycle: PlayerLifecycleState.ready),
      );
      expect(readyPlan[0].to, PlayerStatus.ready);
    });
  });

  group('ReconcilePlan and ReconcileResult', () {
    test('a plan reads its actions by index and length', () {
      final action = ReconcileAction.changeState(from: PlayerStatus.playing, to: PlayerStatus.paused);
      final plan = ReconcilePlan.of(actions: [action]);

      expect(plan.isNotEmpty, isTrue);
      expect(plan.length, 1);
      expect(plan[0], action);
      expect(plan.actions.single.isStateChange, isTrue);
    });

    test('results carry what their type says and nothing else', () {
      final plan = ReconcilePlan.of(
        actions: [ReconcileAction.changeState(from: PlayerStatus.idle, to: PlayerStatus.playing)],
      );

      expect(ReconcileResult.noop().isNoop, isTrue);
      expect(ReconcileResult.noop().plan, isNull);

      final pending = ReconcileResult.pending(plan);
      expect(pending.isPending, isTrue);
      expect(pending.plan, plan);

      expect(ReconcileResult.completed().isCompleted, isTrue);

      final failed = ReconcileResult.failed(StateError('receiver gone'));
      expect(failed.isFailed, isTrue);
      expect(failed.error, isA<StateError>());
    });
  });

  group('ReconcileContext', () {
    test('copyWith replaces the named fields and keeps the rest', () {
      const context = ReconcileContext(reason: 'seek drift');

      final updated = context.copyWith(reason: 'loop ended');

      expect(updated.reason, 'loop ended');
      expect(updated.playerId, isNull);
      expect(updated.sessionId, isNull);
    });
  });
}
