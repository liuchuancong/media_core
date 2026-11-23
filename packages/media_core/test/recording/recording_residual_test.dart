import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/models/recording/library.dart';
import 'package:media_core/src/recording/recording_backend.dart';
import 'package:media_core/src/recording/recording_config.dart';
import 'package:media_core/src/recording/recording_format.dart';
import 'package:media_core/src/recording/recording_manager.dart';
import 'package:media_core/src/recording/recording_session.dart';
import 'package:media_core/src/recording/recording_source.dart';
import 'package:media_core/src/recording/recording_state.dart';
import 'package:media_core/src/testing/fake/fake_clock.dart';

/// One microtask pump so the BehaviorSubject deliveries land.
Future<void> settle() => Future<void>.delayed(Duration.zero);

/// Drains trailing deliveries on real timer hops, bounded like the house
/// settle loop.
Future<void> drain() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

final class _FakeRecordingBackend implements RecordingBackend {
  _FakeRecordingBackend({
    bool available = true,
    Exception? startError,
    Exception? stopError,
    Exception? cancelError,
    RecordingResult? stopAnswer,
  }) : _available = available,
       stopAnswer =
           stopAnswer ??
           RecordingResult.success(
             outputPath: '/tmp/rec.mp4',
             duration: const Duration(seconds: 10),
             bytesWritten: 1024,
           ),
       _startError = startError,
       _stopError = stopError,
       _cancelError = cancelError;

  final bool _available;
  final Exception? _startError;
  final Exception? _stopError;
  final Exception? _cancelError;

  final List<String> calls = <String>[];
  RecordingSource? openedSource;
  RecordingConfig? openedConfig;
  RecordingResult stopAnswer;
  bool disposed = false;

  @override
  bool get isAvailable => _available;

  @override
  RecordingState get state => const RecordingState();

  @override
  Future<void> start(RecordingSource source, RecordingConfig config) async {
    calls.add('start');
    openedSource = source;
    openedConfig = config;
    final error = _startError;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<RecordingResult> stop() async {
    calls.add('stop');
    final error = _stopError;
    if (error != null) {
      throw error;
    }
    return stopAnswer;
  }

  @override
  Future<void> cancel() async {
    calls.add('cancel');
    final error = _cancelError;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    disposed = true;
  }
}

RecordingSource _source() => const RecordingSource.network('https://example.com/live.m3u8');

void main() {
  group('RecordingFormat', () {
    test('the three container presets stamp their codecs', () {
      expect(const RecordingFormat.mp4().container, RecordingContainer.mp4);
      expect(const RecordingFormat.mp4().videoCodec, RecordingVideoCodec.h264);
      expect(const RecordingFormat.mp4().audioCodec, RecordingAudioCodec.aac);

      expect(const RecordingFormat.webm().container, RecordingContainer.webm);
      expect(const RecordingFormat.webm().videoCodec, RecordingVideoCodec.vp9);
      expect(const RecordingFormat.webm().audioCodec, RecordingAudioCodec.opus);

      expect(const RecordingFormat.mpegTs().container, RecordingContainer.mpegTs);
    });

    test('a custom format drops a codec by leaving it null', () {
      const audioOnly = RecordingFormat(container: RecordingContainer.mp4, audioCodec: RecordingAudioCodec.aac);

      expect(audioOnly.hasVideo, isFalse);
      expect(audioOnly.hasAudio, isTrue);

      const bare = RecordingFormat(container: RecordingContainer.webm);
      expect(bare.hasVideo, isFalse);
      expect(bare.hasAudio, isFalse);
    });

    test('the container extension spells wire names, extensions and mimes', () {
      expect(RecordingContainer.mp4.name, 'mp4');
      expect(RecordingContainer.webm.name, 'webm');
      expect(RecordingContainer.mpegTs.name, 'mpeg-ts');

      expect(RecordingContainer.mpegTs.extension, 'ts');
      expect(RecordingContainer.webm.mimeType, 'video/webm');
      expect(RecordingContainer.mp4.mimeType, 'video/mp4');
      expect(RecordingContainer.mpegTs.mimeType, 'video/mp2t');

      expect(const RecordingFormat.mp4().name, 'mp4');
    });

    test('equal formats are one value', () {
      expect(const RecordingFormat.mp4(), const RecordingFormat.mp4());
      expect(const RecordingFormat.mp4(), isNot(const RecordingFormat.webm()));
    });
  });

  group('RecordingSource', () {
    test('the four factories stamp their types', () {
      expect(const RecordingSource.file('/tmp/v.mp4').type, RecordingSourceType.file);
      expect(const RecordingSource.network('https://x/live.m3u8').type, RecordingSourceType.network);
      expect(const RecordingSource.stream('cam-1').type, RecordingSourceType.stream);
      expect(const RecordingSource.custom('bridge://x').type, RecordingSourceType.custom);
    });

    test('validity is just a non-empty value', () {
      expect(const RecordingSource.network('https://x').isValid, isTrue);
      expect(const RecordingSource.custom('').isValid, isFalse);
    });

    test('id presence rejects blanks and title presence trims', () {
      expect(const RecordingSource.file('/tmp/v.mp4', id: 'a').hasId, isTrue);
      expect(const RecordingSource.file('/tmp/v.mp4', id: '').hasId, isFalse);
      expect(const RecordingSource.file('/tmp/v.mp4').hasId, isFalse);

      expect(const RecordingSource.file('/tmp/v.mp4', title: ' cam ').hasTitle, isTrue);
      expect(const RecordingSource.file('/tmp/v.mp4', title: '   ').hasTitle, isFalse);
    });

    test('headers default empty and ride the value', () {
      const withHeaders = RecordingSource(
        type: RecordingSourceType.network,
        value: 'https://x',
        id: 'a',
        headers: {'referer': 'r'},
      );

      expect(withHeaders.headers, {'referer': 'r'});
      expect(const RecordingSource.network('https://x').headers, isEmpty);
      expect(withHeaders.hasId, isTrue);
    });
  });

  group('RecordingConfig', () {
    test('defaults record both tracks into mp4 with no time cap', () {
      const config = RecordingConfig();

      expect(config.format.container, RecordingContainer.mp4);
      expect(config.recordVideo, isTrue);
      expect(config.recordAudio, isTrue);
      expect(config.maxDuration, isNull);
      expect(config.hasDurationLimit, isFalse);
    });

    test('track answers are the conjunction of the switch and the format', () {
      const noVideoSwitch = RecordingConfig(recordVideo: false);
      const audioOnlyFormat = RecordingConfig(
        format: RecordingFormat(container: RecordingContainer.webm, audioCodec: RecordingAudioCodec.opus),
      );

      expect(noVideoSwitch.hasVideo, isFalse);
      expect(noVideoSwitch.hasAudio, isTrue);
      expect(audioOnlyFormat.hasVideo, isFalse); // the format has no video codec
      expect(audioOnlyFormat.hasAudio, isTrue);
    });

    test('a blank output path is not an output', () {
      expect(const RecordingConfig(outputPath: '/tmp/a.mp4').hasOutputPath, isTrue);
      expect(const RecordingConfig(outputPath: '').hasOutputPath, isFalse);
      expect(const RecordingConfig().hasOutputPath, isFalse);
    });

    test('a non-positive time cap is refused at construction', () {
      expect(() => RecordingConfig(maxDuration: Duration.zero), throwsA(isA<AssertionError>()));
      expect(() => RecordingConfig(maxDuration: const Duration(milliseconds: -1)), throwsA(isA<AssertionError>()));
      expect(RecordingConfig(maxDuration: const Duration(minutes: 5)).hasDurationLimit, isTrue);
    });

    test('copyWith keeps an existing cap and cannot clear it with null', () {
      // Not const: the ctor's duration assert is not const-evaluable.
      final capped = RecordingConfig(maxDuration: const Duration(minutes: 5));

      final longer = capped.copyWith(maxDuration: const Duration(minutes: 9));
      expect(longer.maxDuration, const Duration(minutes: 9));

      // copyWith has no unset sentinel: null keeps the old cap.
      expect(capped.copyWith().maxDuration, const Duration(minutes: 5));
      expect(capped.copyWith().maxDuration, const Duration(minutes: 5));
    });

    test('equal configs are one value', () {
      expect(const RecordingConfig(), const RecordingConfig());
      expect(const RecordingConfig(recordVideo: false), isNot(const RecordingConfig()));
    });
  });

  group('RecordingState and Status', () {
    test('a fresh state is idle with nothing written', () {
      const state = RecordingState();

      expect(state.status, RecordingStatus.idle);
      expect(state.duration, Duration.zero);
      expect(state.bytesWritten, 0);
      expect(state.hasError, isFalse);
    });

    test('status getters partition the lifecycle', () {
      const starting = RecordingState(status: RecordingStatus.starting);
      const recording = RecordingState(status: RecordingStatus.recording);
      const stopping = RecordingState(status: RecordingStatus.stopping);
      const completed = RecordingState(status: RecordingStatus.completed);

      expect(starting.isStarting, isTrue);
      expect(recording.isRecording, isTrue);
      expect(stopping.isStopping, isTrue);
      expect(completed.isCompleted, isTrue);
    });

    test('hasError answers from the status or a carried error object', () {
      const errored = RecordingState(status: RecordingStatus.error);
      const carrying = RecordingState(error: 'x');

      expect(errored.hasError, isTrue);
      expect(carrying.hasError, isTrue); // an error object alone is enough
      expect(const RecordingState().hasError, isFalse);
    });

    test('the status extension splits active from terminal', () {
      expect(RecordingStatus.starting.isActive, isTrue);
      expect(RecordingStatus.recording.isActive, isTrue);
      expect(RecordingStatus.stopping.isActive, isTrue);
      expect(RecordingStatus.idle.isActive, isFalse);
      expect(RecordingStatus.completed.isActive, isFalse);

      expect(RecordingStatus.completed.isTerminal, isTrue);
      expect(RecordingStatus.error.isTerminal, isTrue);
      expect(RecordingStatus.cancelled.isTerminal, isTrue);
      expect(RecordingStatus.recording.isTerminal, isFalse);
    });

    test('copyWith keeps an error once it is set', () {
      const errored = RecordingState(status: RecordingStatus.error, error: 'x');

      expect(errored.copyWith(status: RecordingStatus.idle).hasError, isTrue); // error survives
      expect(errored.copyWith().error, 'x'); // no unset sentinel either
    });
  });

  group('RecordingSession', () {
    test('a fresh session is idle and answers no active status', () {
      final session = RecordingSession(
        source: _source(),
        config: const RecordingConfig(),
        backend: _FakeRecordingBackend(),
      );

      expect(session.state.status, RecordingStatus.idle);
      expect(session.isActive, isFalse);
      expect(session.isCompleted, isFalse);
    });

    test('start drives starting then recording and hands source and config to the backend', () async {
      final backend = _FakeRecordingBackend();
      final session = RecordingSession(
        source: _source(),
        config: const RecordingConfig(outputPath: '/tmp/a.mp4'),
        backend: backend,
      );
      final statuses = <RecordingStatus>[];
      final subscription = session.states.listen((state) => statuses.add(state.status));

      await session.start();
      await settle();

      expect(statuses, [RecordingStatus.starting, RecordingStatus.recording]);
      expect(session.isActive, isTrue);
      expect(backend.openedSource, isNotNull);
      expect(backend.openedConfig?.outputPath, '/tmp/a.mp4');

      await subscription.cancel();
    });

    test('a late subscriber to states gets the latest snapshot', () async {
      final session = RecordingSession(
        source: _source(),
        config: const RecordingConfig(),
        backend: _FakeRecordingBackend(),
      );

      await session.start();
      await settle();

      final statuses = <RecordingStatus>[];
      final subscription = session.states.listen((state) => statuses.add(state.status));
      await settle();

      expect(statuses, [RecordingStatus.recording]); // the behavior replay

      await subscription.cancel();
    });

    test('an unavailable backend fails the start before reaching it', () async {
      final backend = _FakeRecordingBackend(available: false);
      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);

      await expectLater(session.start(), throwsStateError);

      expect(session.state.status, RecordingStatus.error);
      expect(session.state.error, isA<RecordingError>());
      expect((session.state.error! as RecordingError).code, RecordingErrorCode.backendUnavailable);
      expect(backend.calls, isNot(contains('start')));
    });

    test('a backend start failure wraps into a recording error and rethrows', () async {
      final backend = _FakeRecordingBackend(startError: Exception('device busy'));
      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);

      await expectLater(session.start(), throwsException);

      expect(session.state.status, RecordingStatus.error);
      final error = session.state.error! as RecordingError;
      expect(error.code, RecordingErrorCode.failed);
      expect(error.cause, isA<Exception>());
    });

    test('start refuses a session that already left idle', () async {
      final session = RecordingSession(
        source: _source(),
        config: const RecordingConfig(),
        backend: _FakeRecordingBackend(),
      );

      await session.start();

      await expectLater(session.start(), throwsStateError);
    });

    test('stop answers the backend result and lands the terminal state', () async {
      final backend = _FakeRecordingBackend();
      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);

      await session.start();
      final result = await session.stop();
      await settle();

      expect(result.bytesWritten, 1024);
      expect(session.isCompleted, isTrue);
      expect(session.state.duration, const Duration(seconds: 10));
      expect(session.state.bytesWritten, 1024);
      expect(backend.calls, containsAllInOrder(['start', 'stop']));
    });

    test('a failed backend stop lands the error status with the result error', () async {
      final backend = _FakeRecordingBackend(stopAnswer: RecordingResult.failure(error: StateError('flush failed')));
      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);

      await session.start();
      final result = await session.stop();

      expect(result.success, isFalse);
      expect(session.state.status, RecordingStatus.error);
      expect(session.state.hasError, isTrue);
    });

    test('a backend stop exception wraps into a recording error and rethrows', () async {
      final backend = _FakeRecordingBackend(stopError: Exception('mux died'));
      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);

      await session.start();

      await expectLater(session.stop(), throwsException);
      expect(session.state.status, RecordingStatus.error);
    });

    test('stop refuses everywhere outside the recording status', () async {
      final backend = _FakeRecordingBackend();
      final fresh = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);

      await expectLater(fresh.stop(), throwsStateError); // never started

      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);
      await session.start();
      await session.stop();
      await expectLater(session.stop(), throwsStateError); // already completed
    });

    test('cancel from active lands cancelled with the elapsed time', () async {
      final clock = FakeClock.start(DateTime.utc(2024));
      final backend = _FakeRecordingBackend();
      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);

      await clock.run(() async {
        await session.start();
        clock.advance(const Duration(seconds: 5));
        await session.cancel();
      });

      expect(session.state.status, RecordingStatus.cancelled);
      expect(session.state.duration, const Duration(seconds: 5)); // wall clock under the fake
      expect(backend.calls, contains('cancel'));
    });

    test('cancel from a fresh session is silent and never reaches the backend', () async {
      final backend = _FakeRecordingBackend();
      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);

      await session.cancel();

      expect(session.state.status, RecordingStatus.idle);
      expect(backend.calls, isNot(contains('cancel')));
    });

    test('a backend cancel failure wraps into a recording error and rethrows', () async {
      final backend = _FakeRecordingBackend(cancelError: Exception('cancel refused'));
      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);

      await session.start();

      await expectLater(session.cancel(), throwsException);
      expect(session.state.status, RecordingStatus.error);
    });

    test('updateProgress lands partial fields only while active', () async {
      final backend = _FakeRecordingBackend();
      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend)
        ..updateProgress(duration: const Duration(seconds: 1)); // idle: ignored
      expect(session.state.duration, Duration.zero);

      await session.start();
      session.updateProgress(duration: const Duration(seconds: 3));
      expect(session.state.duration, const Duration(seconds: 3));
      expect(session.state.bytesWritten, 0); // the untouched field survives

      session.updateProgress(bytesWritten: 512);
      expect(session.state.bytesWritten, 512);
      expect(session.state.duration, const Duration(seconds: 3));
    });

    test('dispose cancels an active recording and closes the stream once', () async {
      final backend = _FakeRecordingBackend();
      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);
      var done = false;
      final subscription = session.states.listen((_) {}, onDone: () => done = true);

      await session.start();
      await session.dispose();
      await session.dispose(); // idempotent
      await drain();

      expect(done, isTrue);
      expect(backend.calls, containsAllInOrder(['cancel', 'dispose']));
      expect(backend.disposed, isTrue);
      expect(subscription, isNotNull);
    });

    test('dispose of a fresh session skips cancel but still frees the backend', () async {
      final backend = _FakeRecordingBackend();
      final session = RecordingSession(source: _source(), config: const RecordingConfig(), backend: backend);

      await session.dispose();

      expect(backend.calls, isNot(contains('cancel')));
      expect(backend.disposed, isTrue);
    });

    test('a disposed session refuses every mutating call', () async {
      final session = RecordingSession(
        source: _source(),
        config: const RecordingConfig(),
        backend: _FakeRecordingBackend(),
      );

      await session.dispose();

      await expectLater(session.start(), throwsStateError);
      expect(() => session.updateProgress(duration: const Duration(seconds: 1)), throwsStateError);
    });
  });

  group('RecordingManager', () {
    test('start opens a session that answers isRecording', () async {
      final manager = RecordingManager(backend: _FakeRecordingBackend());

      await manager.start(source: _source());

      expect(manager.isRecording, isTrue);
      expect(manager.activeSession, isNotNull);
    });

    test('a second start is refused while the first stays active', () async {
      final manager = RecordingManager(backend: _FakeRecordingBackend());

      await manager.start(source: _source());

      await expectLater(manager.start(source: _source()), throwsStateError);
      expect(manager.isRecording, isTrue);
    });

    test('an unavailable backend start cleans the slot up and rethrows', () async {
      final manager = RecordingManager(backend: _FakeRecordingBackend(available: false));

      await expectLater(manager.start(source: _source()), throwsStateError);

      expect(manager.activeSession, isNull);
      expect(manager.isRecording, isFalse);
    });

    test('a backend start failure cleans the slot up and rethrows', () async {
      final manager = RecordingManager(backend: _FakeRecordingBackend(startError: Exception('busy')));

      await expectLater(manager.start(source: _source()), throwsException);

      expect(manager.activeSession, isNull);
    });

    test('stop returns the result and releases the slot', () async {
      final manager = RecordingManager(backend: _FakeRecordingBackend());

      await manager.start(source: _source());
      final result = await manager.stop();

      expect(result.success, isTrue);
      expect(manager.activeSession, isNull);
      expect(manager.isRecording, isFalse);
    });

    test('stop without a session throws instead of answering', () async {
      final manager = RecordingManager(backend: _FakeRecordingBackend());

      await expectLater(manager.stop(), throwsStateError);
    });

    test('cancel without a session answers false where stop would throw', () async {
      final manager = RecordingManager(backend: _FakeRecordingBackend());

      expect(await manager.cancel(), isFalse);
    });

    test('cancel releases the slot and answers true', () async {
      final manager = RecordingManager(backend: _FakeRecordingBackend());

      await manager.start(source: _source());

      expect(await manager.cancel(), isTrue);
      expect(manager.activeSession, isNull);
    });

    test('updateConfig feeds the next start and per-start overrides win', () async {
      final backend = _FakeRecordingBackend();
      final manager = RecordingManager(backend: backend)
        ..updateConfig(const RecordingConfig(outputPath: '/tmp/manager.mp4'));
      expect(manager.config.outputPath, '/tmp/manager.mp4');

      await manager.start(source: _source());
      expect(backend.openedConfig?.outputPath, '/tmp/manager.mp4');

      await manager.stop();

      await manager.start(
        source: _source(),
        config: const RecordingConfig(outputPath: '/tmp/override.mp4'),
      );
      expect(backend.openedConfig?.outputPath, '/tmp/override.mp4');
    });

    test('updateConfig after dispose throws', () async {
      final manager = RecordingManager(backend: _FakeRecordingBackend());

      await manager.dispose();

      expect(() => manager.updateConfig(const RecordingConfig()), throwsStateError);
    });

    test('dispose without a session frees the backend directly', () async {
      final backend = _FakeRecordingBackend();
      final manager = RecordingManager(backend: backend);

      await manager.dispose();
      await manager.dispose(); // idempotent

      expect(backend.disposed, isTrue);
    });

    test('dispose with an active session cancels it and still frees the backend', () async {
      final backend = _FakeRecordingBackend();
      final manager = RecordingManager(backend: backend);

      await manager.start(source: _source());
      final session = manager.activeSession;

      await manager.dispose();

      expect(manager.activeSession, isNull);
      expect(session?.state.status, RecordingStatus.cancelled);
      expect(backend.calls, containsAllInOrder(['cancel', 'dispose']));
      expect(backend.disposed, isTrue);
    });

    test('every mutating call after dispose throws', () async {
      final manager = RecordingManager(backend: _FakeRecordingBackend());

      await manager.dispose();

      await expectLater(manager.start(source: _source()), throwsStateError);
      await expectLater(manager.stop(), throwsStateError);
      await expectLater(manager.cancel(), throwsStateError);
    });
  });
}
