import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/identity/generation_id.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/session/library.dart';
import 'package:media_core/src/models/source/library.dart';
import 'package:media_core/src/session/control/player_session.dart';
import 'package:media_core/src/session/control/session_controller.dart';
import 'package:media_core/src/session/model/session_state.dart';

PlayerSession _session() {
  return PlayerSession(
    context: SessionContext.of(
      playerId: PlayerId('p1'),
      sessionId: SessionId('s1'),
      generationId: GenerationId('g1'),
      sourceId: SourceId('src1'),
      source: PlayerSource.of(id: SourceId('src1'), uri: Uri.parse('https://example.com/live.m3u8')),
    ),
  );
}

SessionController _controller(SessionState initial) {
  final session = _session();
  addTearDown(session.dispose);
  session.updateState(initial);

  return SessionController(session);
}

void main() {
  group('SessionController open', () {
    test('open clears the previous error and walks opening into ready', () async {
      final controller = _controller(const SessionState.error())..error('previous failure');

      await controller.open();

      expect(controller.state, const SessionState.ready());
      expect(controller.session.errorMessage, isNull); // the failure belonged to the previous source
    });

    test('open is refused on a disposed session by the state guards', () async {
      final session = _session();
      addTearDown(session.dispose);
      await session.dispose();
      final controller = SessionController(session);

      await controller.open();

      expect(session.state, const SessionState.disposed()); // opening cannot resurrect it
      expect(controller.session.errorMessage, isNull);
    });
  });

  group('SessionController play', () {
    test('a ready session plays', () async {
      final controller = _controller(const SessionState.ready());

      await controller.play();

      expect(controller.state, const SessionState.playing());
    });

    test('the finished and failed statuses play again by explicit intent', () async {
      for (final initial in [
        const SessionState.stopped(),
        const SessionState.completed(),
        const SessionState.error(),
      ]) {
        final controller = _controller(initial);

        await controller.play();

        expect(controller.state, const SessionState.playing());
      }
    });

    test('idle, opening and disposed refuse to play', () async {
      for (final initial in [const SessionState.idle(), const SessionState.opening()]) {
        final controller = _controller(initial);

        await controller.play();

        expect(controller.state, initial); // no source, no playback
      }

      final session = _session();
      addTearDown(session.dispose);
      await session.dispose();
      final controller = SessionController(session);

      await controller.play();

      expect(controller.state, const SessionState.disposed());
    });
  });

  group('SessionController pause', () {
    test('the playable statuses pause', () async {
      for (final initial in [
        const SessionState.ready(),
        const SessionState.playing(),
        const SessionState.buffering(),
      ]) {
        final controller = _controller(initial);

        await controller.pause();

        expect(controller.state, const SessionState.paused());
      }
    });

    test('a terminal status is not resurrected by a pause', () async {
      // A stray pause used to turn stopped/completed/error into paused - a
      // terminal status rewritten into an active one, and a recorded error
      // erased without a trace.
      for (final initial in [
        const SessionState.stopped(),
        const SessionState.completed(),
        const SessionState.error(),
      ]) {
        final controller = _controller(initial);

        await controller.pause();

        expect(controller.state, initial);
      }
    });

    test('opening, idle and disposed refuse to pause', () async {
      for (final initial in [const SessionState.opening(), const SessionState.idle()]) {
        final controller = _controller(initial);

        await controller.pause();

        expect(controller.state, initial);
      }

      final session = _session();
      addTearDown(session.dispose);
      await session.dispose();
      final controller = SessionController(session);

      await controller.pause();

      expect(controller.state, const SessionState.disposed());
    });
  });

  group('SessionController stop', () {
    test('an active session stops', () async {
      final controller = _controller(const SessionState.playing());

      await controller.stop();

      expect(controller.state, const SessionState.stopped());
    });

    test('a disposed session stays disposed', () async {
      final session = _session();
      addTearDown(session.dispose);
      await session.dispose();
      final controller = SessionController(session);

      await controller.stop();

      expect(session.state, const SessionState.disposed()); // released means released
    });
  });

  group('SessionController buffering', () {
    test('a ready session enters buffering and returns to ready, not to playing', () {
      final controller = _controller(const SessionState.ready())..setBuffering(buffering: true);

      expect(controller.state, const SessionState.buffering());

      controller.setBuffering(buffering: false);

      expect(controller.state, const SessionState.ready()); // the saved status is what comes back
    });

    test('a paused session returns to paused after buffering', () {
      final controller = _controller(const SessionState.paused())
        ..setBuffering(buffering: true)
        ..setBuffering(buffering: false);

      expect(controller.state, const SessionState.paused()); // the viewer's pause survives the stretch
    });

    test('a terminal status never enters buffering', () {
      final controller = _controller(const SessionState.stopped())..setBuffering(buffering: true);

      expect(controller.state, const SessionState.stopped()); // nothing is streaming, nothing is buffering
      expect(controller.state.loading, isFalse);
    });

    test('a repeated buffering begin does not overwrite the saved status', () {
      final controller = _controller(const SessionState.paused())
        ..setBuffering(buffering: true)
        ..setBuffering(buffering: true) // the engine re-announces
        ..setBuffering(buffering: false);

      expect(controller.state, const SessionState.paused());
    });

    test('ending buffering outside a buffering session does nothing', () {
      final controller = _controller(const SessionState.playing())..setBuffering(buffering: false);

      expect(controller.state, const SessionState.playing());
    });
  });

  group('SessionController facts', () {
    test('error records the message, clearError drops it', () {
      final controller = _controller(const SessionState.playing())..error('decoder died');

      expect(controller.state, const SessionState.error());
      expect(controller.session.errorMessage, 'decoder died');
      expect(controller.session.snapshot.hasError, isTrue);

      controller.clearError();

      expect(controller.session.errorMessage, isNull);
      expect(controller.state, const SessionState.error()); // clearing the message is not clearing the status
    });

    test('updateTimeline forwards the playback facts', () {
      final controller = _controller(const SessionState.playing())
        ..updateTimeline(position: const Duration(seconds: 7), duration: const Duration(minutes: 3));

      expect(controller.session.snapshot.position, const Duration(seconds: 7));
      expect(controller.session.snapshot.duration, const Duration(minutes: 3));
    });

    test('generation operations delegate to the session', () {
      final controller = _controller(const SessionState.playing());

      final before = controller.generation.id;
      final recreated = controller.recreateGeneration();

      expect(recreated, isNot(before));
      expect(controller.generation.id, recreated);
      expect(controller.isCurrentGeneration(recreated), isTrue);
      expect(controller.isCurrentGeneration(before), isFalse);
    });

    test('dispose releases the managed session', () async {
      final session = _session();
      final controller = SessionController(session);

      await controller.dispose();

      expect(session.state, const SessionState.disposed());
    });
  });
}
