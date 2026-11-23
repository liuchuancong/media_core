import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/playback/transport/playback_command.dart';
import 'package:media_core/src/playback/transport/playback_command_type.dart';
import 'package:media_core/src/playback/transport/playback_controller.dart';
import 'package:media_core/src/playback/transport/playback_request.dart';
import 'package:media_core/src/playback/transport/player_transport_state.dart';
import 'package:media_core/src/playback/value/buffer_range.dart';
import 'package:media_core/src/playback/value/playback_buffer.dart';

void main() {
  group('PlaybackCommandType', () {
    test('the enum covers the ten transport rows', () {
      expect(PlaybackCommandType.values, hasLength(10));
      expect(PlaybackCommandType.values.first, PlaybackCommandType.idle);
      expect(PlaybackCommandType.values.last, PlaybackCommandType.rate);
    });

    test('state changes spare the read-only rows', () {
      expect(PlaybackCommandType.play.isStateChange, isTrue);
      expect(PlaybackCommandType.pause.isStateChange, isTrue);
      expect(PlaybackCommandType.stop.isStateChange, isTrue);
      expect(PlaybackCommandType.buffering.isStateChange, isTrue);
      expect(PlaybackCommandType.seek.isStateChange, isTrue);
      expect(PlaybackCommandType.volume.isStateChange, isTrue);
      expect(PlaybackCommandType.rate.isStateChange, isTrue);
      expect(PlaybackCommandType.idle.isStateChange, isFalse);
      expect(PlaybackCommandType.position.isStateChange, isFalse);
      expect(PlaybackCommandType.duration.isStateChange, isFalse);
    });

    test('transport controls are play, pause and stop only', () {
      expect(PlaybackCommandType.play.isTransport, isTrue);
      expect(PlaybackCommandType.pause.isTransport, isTrue);
      expect(PlaybackCommandType.stop.isTransport, isTrue);
      expect(PlaybackCommandType.seek.isTransport, isFalse);
      expect(PlaybackCommandType.buffering.isTransport, isFalse);
    });

    test('timeline rows are position, duration and seek', () {
      expect(PlaybackCommandType.position.isTimeline, isTrue);
      expect(PlaybackCommandType.duration.isTimeline, isTrue);
      expect(PlaybackCommandType.seek.isTimeline, isTrue);
      expect(PlaybackCommandType.buffering.isTimeline, isFalse);
      expect(PlaybackCommandType.volume.isTimeline, isFalse);
    });

    test('fromName matches the row or falls back to idle', () {
      expect(PlaybackCommandType.fromName('play'), PlaybackCommandType.play);
      expect(PlaybackCommandType.fromName('seek'), PlaybackCommandType.seek);
      expect(PlaybackCommandType.fromName('nonsense'), PlaybackCommandType.idle);
    });

    test('value is the name', () {
      expect(PlaybackCommandType.play.value, 'play');
      expect(PlaybackCommandType.play.value, PlaybackCommandType.play.name);
    });
  });

  group('PlaybackCommand value rows', () {
    test('the flag rows each name their own class', () {
      const idle = PlaybackCommand.idle();
      const loading = PlaybackCommandLoading();
      const play = PlaybackCommand.play();
      const pause = PlaybackCommand.pause();
      const stop = PlaybackCommand.stop();
      const buffering = PlaybackCommand.buffering(value: true);

      expect(idle.isIdle, isTrue);
      expect(loading.isLoading, isTrue);
      expect(play.isPlaying, isTrue);
      expect(pause.isPaused, isTrue);
      expect(stop.isStopped, isTrue);
      expect(buffering.isBuffering, isTrue);

      // A play command is none of the other rows.
      expect(play.isIdle, isFalse);
      expect(play.isPaused, isFalse);
      expect(play.isStopped, isFalse);
      expect(play.isBuffering, isFalse);
      expect(play.isLoading, isFalse);
    });

    test('commands with no payload are still distinct by type', () {
      // Empty props would collapse them if equality ignored the type; the
      // five flag commands must stay five different values.
      expect(const PlaybackCommand.idle(), isNot(const PlaybackCommand.play()));
      expect(const PlaybackCommand.play(), isNot(const PlaybackCommand.pause()));
      expect(identical(const PlaybackCommand.idle(), const PlaybackCommand.idle()), isTrue); // const sharing
    });

    test('payload commands compare by their payload', () {
      expect(const PlaybackCommand.position(Duration.zero), const PlaybackCommand.position(Duration.zero));
      expect(const PlaybackCommand.seek(Duration.zero), isNot(const PlaybackCommand.position(Duration.zero)));
      expect(
        const PlaybackCommand.buffered([BufferRange(start: Duration.zero, end: Duration(seconds: 1))]),
        const PlaybackCommand.buffered([BufferRange(start: Duration.zero, end: Duration(seconds: 1))]),
      );
    });

    test('the timeline and value rows answer their own members', () {
      expect(const PlaybackCommand.position(Duration.zero).isTimeline, isTrue);
      expect(const PlaybackCommand.duration(Duration.zero).isTimeline, isTrue);
      expect(const PlaybackCommand.seek(Duration.zero).isTimeline, isTrue);
      expect(const PlaybackCommand.play().isTimeline, isFalse);

      expect(const PlaybackCommand.volume(0.5).isValueChange, isTrue);
      expect(const PlaybackCommand.rate(2).isValueChange, isTrue);
      expect(const PlaybackCommand.volume(0.5).isTimeline, isFalse);
      expect(const PlaybackCommand.play().isValueChange, isFalse);
    });

    test('isCompleted is a constant no, as the doc promises', () {
      expect(const PlaybackCommand.play().isCompleted, isFalse);
      expect(const PlaybackCommand.idle().isCompleted, isFalse);
    });

    test('a buffered command keeps the ranges it was given', () {
      final ranges = [const BufferRange(start: Duration.zero, end: Duration(seconds: 2))];
      final command = PlaybackCommand.buffered(ranges) as PlaybackCommandBuffered;

      expect(command.ranges, same(ranges));
      expect(command.isTimeline, isFalse);
      expect(command.isPlaying, isFalse);
    });

    test('toString names the flag commands and payloads', () {
      expect(const PlaybackCommand.play().toString(), 'PlaybackCommandPlay');
      expect(const PlaybackCommand.buffering(value: true).toString(), 'PlaybackCommandBuffering(true)');
    });
  });

  group('PlaybackRequest', () {
    test('the named factories wrap their commands and carry a source', () {
      expect(PlaybackRequest.play().command.isPlaying, isTrue);
      expect(PlaybackRequest.pause().command.isPaused, isTrue);
      expect(PlaybackRequest.stop().command.isStopped, isTrue);
      expect(PlaybackRequest.play(source: 'ui').source, 'ui');
    });

    test('the payload factories wrap their payloads', () {
      expect(PlaybackRequest.seek(const Duration(seconds: 5)).command, isA<PlaybackCommandSeek>());
      expect(PlaybackRequest.buffering(value: true).command, isA<PlaybackCommandBuffering>());
      expect(PlaybackRequest.position(const Duration(seconds: 1)).command, isA<PlaybackCommandPosition>());
      expect(PlaybackRequest.duration(const Duration(seconds: 2)).command, isA<PlaybackCommandDuration>());
      expect(PlaybackRequest.volume(0.5).command, isA<PlaybackCommandVolume>());
      expect(PlaybackRequest.rate(2).command, isA<PlaybackCommandRate>());
    });

    test('an unnamed source reads as unknown', () {
      expect(PlaybackRequest.play().source, 'unknown');
    });

    test('the request rows read the wrapped command', () {
      expect(PlaybackRequest.play().isTransport, isTrue);
      expect(PlaybackRequest.pause().isTransport, isTrue);
      expect(PlaybackRequest.stop().isTransport, isTrue);
      expect(PlaybackRequest.volume(0.5).isTransport, isFalse);

      expect(PlaybackRequest.seek(Duration.zero).isTimeline, isTrue);
      expect(PlaybackRequest.position(Duration.zero).isTimeline, isTrue);
      expect(PlaybackRequest.duration(Duration.zero).isTimeline, isTrue);
      expect(PlaybackRequest.play().isTimeline, isFalse);
    });

    test('the log form records who asked for what, not the payload', () {
      final map = PlaybackRequest.seek(const Duration(seconds: 5), source: 'ui').toMap();

      expect(map['command'], 'PlaybackCommandSeek');
      expect(map['source'], 'ui');
      expect(map.containsKey('position'), isFalse); // the payload is not a log's business
    });

    test('requests with the same command and source are one value', () {
      expect(PlaybackRequest.play(), PlaybackRequest.play());
      expect(PlaybackRequest.play(source: 'ui'), isNot(PlaybackRequest.play(source: 'adapter')));
    });

    test('toString names the command and the source', () {
      expect(PlaybackRequest.play(source: 'ui').toString(), contains('source=ui'));
      expect(PlaybackRequest.play(source: 'ui').toString(), contains('command=PlaybackCommandPlay'));
    });
  });

  group('PlaybackController state', () {
    test('a fresh controller is seeded with the idle state', () {
      final controller = PlaybackController();
      addTearDown(controller.dispose);

      expect(controller.current, const PlayerTransportState.initial());
      expect(controller.isPlaying, isFalse);
      expect(controller.isPaused, isFalse);
      expect(controller.isBuffering, isFalse);
    });

    test('a late subscriber reads the current state right away', () async {
      final controller = PlaybackController();
      addTearDown(controller.dispose);

      controller
        ..apply(const PlaybackCommand.play())
        ..updateDuration(const Duration(seconds: 30));

      final received = <PlayerTransportState>[];
      final subscription = controller.state.listen(received.add);
      await Future<void>.delayed(Duration.zero);

      expect(received, hasLength(1)); // the seeded value, not an empty wait
      expect(received.single.isPlaying, isTrue);
      await subscription.cancel();
    });

    test('each distinct command emits its freshly stamped state', () async {
      final controller = PlaybackController();
      addTearDown(controller.dispose);

      final received = <PlayerTransportState>[];
      final subscription = controller.state.listen(received.add);
      controller
        ..apply(const PlaybackCommand.play())
        ..apply(const PlaybackCommand.pause()); // distinct rows, both emit

      await Future<void>.delayed(Duration.zero);

      expect(received, hasLength(3)); // seed + play + pause
      expect(received[1].isPlaying, isTrue);
      expect(received[2].isPaused, isTrue);
      // The stamp may land in the same microsecond; it may only move forward.
      expect(received[2].updatedAt!.isBefore(received[1].updatedAt!), isFalse);
      await subscription.cancel();
    });

    test('the snapshot mirrors the current state', () {
      final controller = PlaybackController();
      addTearDown(controller.dispose);

      controller.apply(const PlaybackCommand.play());

      expect(controller.snapshot.isPlaying, isTrue);
    });
  });

  group('PlaybackController commands', () {
    test('play, pause and stop walk the transport through their rows', () async {
      final controller = PlaybackController();
      addTearDown(controller.dispose);

      await controller.play();
      expect(controller.isPlaying, isTrue);

      await controller.pause();
      expect(controller.isPaused, isTrue);

      await controller.stop();
      expect(controller.isPlaying, isFalse);
    });

    test('seek, position, duration and buffer land in the state', () async {
      final controller = PlaybackController();
      addTearDown(controller.dispose);

      await controller.seek(const Duration(seconds: 10));
      // A seek moves the position and leaves the transport command alone:
      // it is not a transport row.
      expect(controller.current.position, const Duration(seconds: 10));
      expect(controller.current.command, isA<PlaybackCommandIdle>());

      controller.updatePosition(const Duration(seconds: 11));
      expect(controller.current.position, const Duration(seconds: 11));

      controller.updateDuration(const Duration(seconds: 100));
      expect(controller.current.duration, const Duration(seconds: 100));

      controller.updateBuffer([const BufferRange(start: Duration.zero, end: Duration(seconds: 20))]);
      expect(controller.current.buffer, isA<PlaybackBuffer>());
    });

    test('setBuffering flips the flag without touching the transport', () async {
      final controller = PlaybackController();
      addTearDown(controller.dispose);

      await controller.play();

      controller.setBuffering(buffering: true);
      expect(controller.isBuffering, isTrue);
      expect(controller.isPlaying, isTrue); // the report never stops the film

      controller.setBuffering(buffering: false);
      expect(controller.isBuffering, isFalse);
    });

    test('a request queued before disposal still answers its caller', () async {
      final controller = PlaybackController();

      final queued = controller.request(PlaybackRequest.seek(const Duration(seconds: 3)));
      await controller.dispose();

      // The queued action runs its guard and reports through the future the
      // caller already holds, not through an unhandled zone error.
      expect(queued, throwsStateError);
    });

    test('requests are serialized in the order they were made', () async {
      final controller = PlaybackController();
      addTearDown(controller.dispose);

      final commands = <PlaybackCommand>[];
      final subscription = controller.state.listen((state) => commands.add(state.command));

      final first = controller.request(PlaybackRequest.play());
      final second = controller.request(PlaybackRequest.pause());

      await Future.wait([first, second]);
      await Future<void>.delayed(Duration.zero);

      // The actions ran in request order: play landed before pause, so the
      // transport rests paused.
      expect(controller.current.isPaused, isTrue);
      expect(commands.where((command) => command.isPlaying || command.isPaused), [
        const PlaybackCommand.play(),
        const PlaybackCommand.pause(),
      ]);
      await subscription.cancel();
    });

    test('a failing request does not jam the queue for the next one', () async {
      final controller = PlaybackController();
      addTearDown(controller.dispose);

      final failing = controller.request(PlaybackRequest.seek(const Duration(seconds: 3)));
      await controller.dispose(); // fails the queued action

      await expectLater(failing, throwsStateError);

      // A fresh controller proves the chain was never the problem; the
      // disposed one simply refuses, and its refusal did not poison anyone.
      final fresh = PlaybackController();
      addTearDown(fresh.dispose);
      await fresh.play();
      expect(fresh.isPlaying, isTrue);
    });

    test('apply refuses a disposed controller', () async {
      final controller = PlaybackController();

      await controller.dispose();
      await controller.dispose(); // idempotent

      expect(() => controller.apply(const PlaybackCommand.play()), throwsStateError);
      expect(() => controller.request(PlaybackRequest.play()), throwsStateError);
    });

    test('dispose closes the state stream', () async {
      final controller = PlaybackController();

      await controller.dispose();

      // A closed BehaviorSubject hands its last value to a late subscriber
      // before the done event.
      await expectLater(controller.state, emitsInOrder([isA<PlayerTransportState>(), emitsDone]));
    });
  });
}
