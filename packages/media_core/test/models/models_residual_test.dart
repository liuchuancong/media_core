import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/core/config/player_constants.dart';
import 'package:media_core/src/identity/operation_id.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/request_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/identity/slot_id.dart';
import 'package:media_core/src/identity/source_id.dart';
import 'package:media_core/src/models/adapter/player_adapter_config.dart';
import 'package:media_core/src/models/adapter/player_adapter_error.dart';
import 'package:media_core/src/models/adapter/player_adapter_error_type.dart';
import 'package:media_core/src/models/composition/clip_kind.dart';
import 'package:media_core/src/models/composition/schedule_clip.dart';
import 'package:media_core/src/models/composition/schedule_position.dart';
import 'package:media_core/src/models/composition/scheduled_segment.dart';
import 'package:media_core/src/models/core/player_options.dart';
import 'package:media_core/src/models/diagnostics/diagnostics_config.dart';
import 'package:media_core/src/models/event/player_event_type.dart';
import 'package:media_core/src/models/event/player_event_type_filter.dart';
import 'package:media_core/src/models/operation/operation_timeout.dart';
import 'package:media_core/src/models/pool/player_pool_metrics.dart';
import 'package:media_core/src/models/pool/player_pool_snapshot.dart';
import 'package:media_core/src/models/pool/player_pool_state.dart';
import 'package:media_core/src/models/preload/preload_state.dart';
import 'package:media_core/src/models/presentation/presentation_snapshot.dart';
import 'package:media_core/src/models/quality/quality_candidate.dart';
import 'package:media_core/src/models/quality/quality_switch_outcome.dart';
import 'package:media_core/src/models/quality/quality_switch_result.dart';
import 'package:media_core/src/models/recording/recording_error.dart';
import 'package:media_core/src/models/recording/recording_error_code.dart';
import 'package:media_core/src/models/recording/recording_result.dart';
import 'package:media_core/src/models/session/session_event.dart';
import 'package:media_core/src/models/session/session_event_type.dart';
import 'package:media_core/src/models/session/session_generation.dart';
import 'package:media_core/src/models/session/session_operation.dart';
import 'package:media_core/src/models/session/session_operation_state.dart';
import 'package:media_core/src/models/session/session_operation_type.dart';
import 'package:media_core/src/models/slot/player_slot_assignment.dart';
import 'package:media_core/src/models/slot/player_slot_owner.dart';
import 'package:media_core/src/models/slot/player_slot_snapshot.dart';
import 'package:media_core/src/models/slot/player_slot_status.dart';
import 'package:media_core/src/models/source/source_descriptor.dart';
import 'package:media_core/src/models/source/source_identity.dart';
import 'package:media_core/src/models/source/source_location.dart';
import 'package:media_core/src/models/source/source_location_type.dart';
import 'package:media_core/src/models/source/source_metadata.dart';
import 'package:media_core/src/models/source/source_request.dart';
import 'package:media_core/src/models/visibility/visibility_metrics.dart';
import 'package:media_core/src/models/visibility/visibility_state.dart';
import 'package:media_core/src/operation/operation.dart';
import 'package:media_core/src/operation/operation_type.dart';
import 'package:media_core/src/presentation/descriptor/presentation_mode.dart';
import 'package:media_core/src/session/model/session_state.dart';
import 'package:media_core/src/source/descriptor/source_headers.dart';
import 'package:media_core/src/source/model/media_source.dart';
import 'package:media_core/src/source/types/source_protocol.dart';
import 'package:media_core/src/source/types/source_type.dart';

void main() {
  group('VisibilityState', () {
    test('an unmeasured player starts hidden with zero ratio', () {
      final state = VisibilityState();

      expect(state.visible, isFalse);
      expect(state.visibility, 0);
      expect(state.inViewport, isFalse);
      expect(state.occluded, isFalse);
      expect(state.isHidden, isTrue);
    });

    test('update treats any positive ratio as visible and zero as hidden', () {
      final state = VisibilityState.of(visibility: 1);

      final partial = state.update(0.5);
      expect(partial.visible, isTrue);
      expect(partial.isPartiallyVisible, isTrue);
      expect(partial.isFullyVisible, isFalse);

      final gone = state.update(0);
      expect(gone.visible, isFalse);
      expect(gone.isHidden, isTrue);
    });

    test('show keeps the ratio while hide zeroes it', () {
      final state = VisibilityState.of();

      final shown = state.show();
      expect(shown.visible, isTrue);
      expect(shown.visibility, 0); // ratio untouched by show

      final hidden = shown.update(0.7).hide();
      expect(hidden.visible, isFalse);
      expect(hidden.visibility, 0);
    });

    test('a full ratio is the only fully-visible answer', () {
      final full = VisibilityState.of(visibility: 1);
      final almost = VisibilityState.of(visibility: 0.999);

      expect(full.isFullyVisible, isTrue);
      expect(almost.isFullyVisible, isFalse);
      expect(almost.isPartiallyVisible, isTrue);
    });
  });

  group('VisibilityMetrics', () {
    test('empty metrics carry zero stretches and no changes', () {
      final metrics = VisibilityMetrics.of();

      expect(metrics.visibleDuration, Duration.zero);
      expect(metrics.hiddenDuration, Duration.zero);
      expect(metrics.changeCount, 0);
    });
  });

  group('PreloadState', () {
    test('an unqueued task sits in no phase at all', () {
      final state = PreloadState();

      expect(state.isIdle, isTrue);
      expect(state.isRunning, isFalse);
      expect(state.isFinished, isFalse);
    });

    test('each phase builder answers exactly one flag', () {
      expect(PreloadState().queued().pending, isTrue);
      expect(PreloadState().queued().loading, isFalse);

      final running = PreloadState().queued().start();
      expect(running.loading, isTrue);
      expect(running.pending, isFalse); // the phase replaces, not accumulates
      expect(running.isRunning, isTrue);

      expect(running.complete().completed, isTrue);
      expect(running.complete().isFinished, isTrue);
      expect(running.fail().failed, isTrue);
      expect(running.cancel().cancelled, isTrue);
    });

    test('all three endings count as finished', () {
      expect(PreloadState().complete().isFinished, isTrue);
      expect(PreloadState().fail().isFinished, isTrue);
      expect(PreloadState().cancel().isFinished, isTrue);
    });
  });

  group('PlayerPoolState', () {
    test('an untouched pool is empty and carries no ids', () {
      final state = PlayerPoolState();

      expect(state.totalPlayers, 0);
      expect(state.idlePlayers, 0);
      expect(state.activePlayers, 0);
      expect(state.releasingPlayers, 0);
      expect(state.isFull, isFalse);
      expect(state.activePlayerIds, isEmpty);
      expect(state.activeSessionIds, isEmpty);
      expect(state.initialized, isFalse);
      expect(state.disposing, isFalse);
    });

    test('of() keeps the named counts and id lists', () {
      final a = PlayerId('p1');
      final s = SessionId('s1');
      final state = PlayerPoolState.of(
        totalPlayers: 4,
        idlePlayers: 1,
        activePlayers: 3,
        activePlayerIds: [a],
        activeSessionIds: [s],
      );

      expect(state.totalPlayers, 4);
      expect(state.activePlayerIds, [a]);
      expect(state.activeSessionIds, [s]);
    });
  });

  group('PlayerPoolMetrics and Snapshot', () {
    test('empty metrics count zero with unknown latency', () {
      final metrics = PlayerPoolMetrics.empty();

      expect(metrics.createdCount, 0);
      expect(metrics.allocationFailureCount, 0);
      expect(metrics.averageAllocationTime, isNull);
      expect(metrics.updatedAt, isNull);
    });

    test('of() carries every counter it is handed', () {
      final metrics = PlayerPoolMetrics.of(
        createdCount: 9,
        destroyedCount: 2,
        allocationCount: 7,
        allocationFailureCount: 1,
        recycleCount: 3,
        recycleFailureCount: 1,
        allocatedCount: 4,
        idleCount: 3,
        peakCount: 5,
      );

      expect(metrics.createdCount, 9);
      expect(metrics.peakCount, 5);
      expect(metrics.idleCount, 3);
    });

    test('snapshot holds its state, metrics and stamp', () {
      final state = PlayerPoolState.of(totalPlayers: 2);
      final metrics = PlayerPoolMetrics.of(peakCount: 2);
      final stamp = DateTime.utc(2025);
      final snapshot = PlayerPoolSnapshot.of(state: state, metrics: metrics, createdAt: stamp);

      expect(snapshot.state.totalPlayers, 2);
      expect(snapshot.metrics.peakCount, 2);
      expect(snapshot.createdAt, stamp);
    });
  });

  group('RecordingError', () {
    test('named factories stamp their matching codes', () {
      expect(RecordingError.invalidConfiguration(message: 'x').code, RecordingErrorCode.invalidConfiguration);
      expect(RecordingError.backendUnavailable(message: 'x').code, RecordingErrorCode.backendUnavailable);
      expect(RecordingError.outputUnavailable(message: 'x').code, RecordingErrorCode.outputUnavailable);
      expect(RecordingError.failed(message: 'x').code, RecordingErrorCode.failed);
    });

    test('the canned factories carry their default sentences', () {
      expect(RecordingError.alreadyRecording().message, 'A recording is already active.');
      expect(RecordingError.notRecording().message, 'No recording is active.');
      expect(RecordingError.cancelled().message, 'Recording was cancelled.');
    });

    test('cause and stack presence answer their getters', () {
      final bare = RecordingError.of(code: RecordingErrorCode.failed, message: 'x');
      final rich = RecordingError.of(
        code: RecordingErrorCode.failed,
        message: 'x',
        cause: StateError('boom'),
        stackTrace: StackTrace.current,
      );

      expect(bare.hasCause, isFalse);
      expect(bare.hasStackTrace, isFalse);
      expect(rich.hasCause, isTrue);
      expect(rich.hasStackTrace, isTrue);
    });

    test('the code extension spells stable names and flags cancellations', () {
      expect(RecordingErrorCode.invalidConfiguration.name, 'invalid_configuration');
      expect(RecordingErrorCode.sourceUnavailable.name, 'source_unavailable');
      expect(RecordingErrorCode.cancelled.name, 'cancelled');
      expect(RecordingErrorCode.cancelled.isCancellation, isTrue);
      expect(RecordingErrorCode.failed.isCancellation, isFalse);
    });
  });

  group('RecordingResult', () {
    test('success and failure factories answer their own verdicts', () {
      final ok = RecordingResult.success(
        outputPath: '/tmp/a.mp4',
        duration: const Duration(seconds: 9),
        bytesWritten: 100,
      );
      final bad = RecordingResult.failure(error: StateError('boom'));

      expect(ok.success, isTrue);
      expect(ok.hasOutput, isTrue);
      expect(ok.duration, const Duration(seconds: 9));
      expect(ok.bytesWritten, 100);
      expect(ok.hasError, isFalse);

      expect(bad.success, isFalse);
      expect(bad.hasError, isTrue);
      expect(bad.hasOutput, isFalse);
    });

    test('a blank output path is not an output', () {
      final blank = RecordingResult.of(success: true, outputPath: '');

      expect(blank.hasOutput, isFalse);
    });

    test('an untouched result writes nothing and lasts nothing', () {
      final result = RecordingResult.of(success: true, outputPath: 'p');

      expect(result.duration, Duration.zero);
      expect(result.bytesWritten, 0);
    });
  });

  group('SessionEvent', () {
    test('each named factory stamps its type and payload', () {
      final session = SessionId('s1');
      final source = SourceId('src1');

      final created = SessionEvent.created(session);
      expect(created.type, SessionEventType.created);
      expect(created.sessionId, session);

      final stateChanged = SessionEvent.stateChanged(session, const SessionState.ready());
      expect(stateChanged.type, SessionEventType.stateChanged);
      expect(stateChanged.state, const SessionState.ready());

      final sourceChanged = SessionEvent.sourceChanged(session, source);
      expect(sourceChanged.type, SessionEventType.sourceChanged);
      expect(sourceChanged.sourceId, source);

      final error = SessionEvent.error(session, 'oops');
      expect(error.type, SessionEventType.error);
      expect(error.message, 'oops');

      final disposed = SessionEvent.disposed(session);
      expect(disposed.type, SessionEventType.disposed);
    });

    test('a created event still carries a timestamp without one handed in', () {
      expect(SessionEvent.created(SessionId('s1')).timestamp, isNotNull);
    });
  });

  group('SessionGeneration', () {
    test('initial is generation zero and next mints a fresh identity', () {
      final first = SessionGeneration.initial();

      expect(first.number, 0);
      expect(first.isInitial, isTrue);

      final second = first.next();
      expect(second.number, 1);
      expect(second.isInitial, isFalse);
      expect(second.id, isNot(first.id)); // a new generation is a new identity
    });

    test('ordering answers by number and equality by the whole value', () {
      final a = SessionGeneration.initial();
      final b = a.next();

      expect(b.isNewerThan(a), isTrue);
      expect(a.isOlderThan(b), isTrue);
      expect(a.isSameAs(a), isTrue);
      expect(a.compareTo(b), isNegative);
      expect(b.compareTo(a), isPositive);
    });
  });

  group('SessionOperation', () {
    test('a fresh operation starts pending with no stamps', () {
      final operation = SessionOperation.of(
        id: OperationId('op-1'),
        sessionId: SessionId('s1'),
        type: SessionOperationType.open,
      );

      expect(operation.state, SessionOperationState.pending);
      expect(operation.running, isFalse);
      expect(operation.completed, isFalse);
      expect(operation.failed, isFalse);
      expect(operation.startedAt, isNull);
      expect(operation.completedAt, isNull);
    });

    test('the state getters answer exactly their own state', () {
      final base = {'id': OperationId('op-1'), 'sessionId': SessionId('s1'), 'type': SessionOperationType.open};

      expect(
        SessionOperation.of(
          id: base['id']! as OperationId,
          sessionId: base['sessionId']! as SessionId,
          type: base['type']! as SessionOperationType,
          state: SessionOperationState.running,
        ).running,
        isTrue,
      );
      expect(
        SessionOperation.of(
          id: base['id']! as OperationId,
          sessionId: base['sessionId']! as SessionId,
          type: base['type']! as SessionOperationType,
          state: SessionOperationState.completed,
        ).completed,
        isTrue,
      );
      expect(
        SessionOperation.of(
          id: base['id']! as OperationId,
          sessionId: base['sessionId']! as SessionId,
          type: base['type']! as SessionOperationType,
          state: SessionOperationState.failed,
          error: 'x',
        ).failed,
        isTrue,
      );
    });
  });

  group('OperationTimeout', () {
    test('a fresh definition checks by default and a disabled one has no time', () {
      final timeout = OperationTimeout.of(duration: const Duration(seconds: 15));

      expect(timeout.enabled, isTrue);
      expect(timeout.isDisabled, isFalse);
      expect(timeout.isActive, isTrue);
      expect(timeout.milliseconds, 15000);
      expect(timeout.microseconds, 15000000);

      final off = OperationTimeout.disabled();
      expect(off.enabled, isFalse);
      expect(off.isDisabled, isTrue);
      expect(off.isActive, isFalse);
    });

    test('an enabled timeout cannot carry a zero duration', () {
      expect(() => OperationTimeout.of(duration: Duration.zero), throwsA(isA<AssertionError>()));
      expect(() => OperationTimeout.of(duration: const Duration(microseconds: -1)), throwsA(isA<AssertionError>()));
    });

    test('deadline answers only for an active timeout', () {
      final started = DateTime.utc(2025);
      final timeout = OperationTimeout.of(duration: const Duration(seconds: 10));

      expect(timeout.deadlineFrom(started), started.add(const Duration(seconds: 10)));
      expect(OperationTimeout.disabled().deadlineFrom(started), isNull);
    });

    test('deadlineFor waits for a started operation', () {
      final timeout = OperationTimeout.of(duration: const Duration(seconds: 10));
      final notStarted = Operation.created(id: OperationId('op'), type: OperationType.fromValue('probe'));

      expect(timeout.deadlineFor(notStarted), isNull);
    });

    test('expiry is inclusive of the exact duration', () {
      final started = DateTime.utc(2025);
      final timeout = OperationTimeout.of(duration: const Duration(seconds: 10));

      final justBefore = started.add(const Duration(milliseconds: 9999));
      final exactly = started.add(const Duration(seconds: 10));

      expect(timeout.isExpiredFrom(started, now: justBefore), isFalse);
      expect(timeout.isExpiredFrom(started, now: exactly), isTrue); // >= semantics
    });

    test('terminal operations are never timed out', () {
      final timeout = OperationTimeout.of(duration: const Duration(milliseconds: 10));
      final stamp = DateTime.utc(2025);
      final finished = Operation.completed(
        id: OperationId('op'),
        type: OperationType.fromValue('probe'),
        startedAt: stamp,
        completedAt: stamp.add(const Duration(hours: 1)),
      );

      expect(timeout.isExpired(finished, now: stamp.add(const Duration(hours: 2))), isFalse);
      expect(timeout.isWithinTimeout(finished, now: stamp.add(const Duration(hours: 2))), isTrue);
    });

    test('remaining time counts down and validate throws past it', () {
      final started = DateTime.utc(2025);
      final timeout = OperationTimeout.of(duration: const Duration(seconds: 10));
      final mid = started.add(const Duration(seconds: 4));

      expect(timeout.remainingFrom(started, now: mid), const Duration(seconds: 6));
      expect(timeout.elapsedSince(started, now: mid), const Duration(seconds: 4));

      final running = Operation.running(
        id: OperationId('slow-op'),
        type: OperationType.fromValue('probe'),
        startedAt: started,
      );

      expect(
        () => timeout.validate(running, now: started.add(const Duration(seconds: 11))),
        throwsA(isA<StateError>().having((error) => error.message, 'message', contains('slow-op'))),
      );
    });
  });

  group('DiagnosticsConfig', () {
    test('an unfilled config watches everything at info every five seconds', () {
      final config = DiagnosticsConfig();

      expect(config.enabled, isTrue);
      expect(config.loggingEnabled, isTrue);
      expect(config.performanceMonitoringEnabled, isTrue);
      expect(config.memoryMonitoringEnabled, isTrue);
      expect(config.networkMonitoringEnabled, isTrue);
      expect(config.maxPerformanceSamples, 200);
      expect(config.monitoringInterval, const Duration(seconds: 5));
    });

    test('of() narrows exactly what it names', () {
      final config = DiagnosticsConfig.of(enabled: false);

      expect(config.enabled, isFalse);
      expect(config.loggingEnabled, isTrue); // untouched slots keep defaults
    });

    test('a sample shelf or interval of zero cannot be configured', () {
      expect(() => DiagnosticsConfig.of(maxPerformanceSamples: 0), throwsA(isA<AssertionError>()));
      expect(() => DiagnosticsConfig.of(monitoringInterval: Duration.zero), throwsA(isA<AssertionError>()));
    });
  });

  group('PlayerOptions', () {
    test('the defaults spell autoplay off and everything else on', () {
      final options = PlayerOptions();

      expect(options.autoPlay, isFalse);
      expect(options.autoInitialize, isTrue);
      expect(options.loop, isFalse);
      expect(options.preload, isTrue);
      expect(options.keepAlive, isTrue);
      expect(options.enableDiagnostics, isFalse);
      expect(options.volume, PlayerConstants.defaultVolume);
      expect(options.playbackRate, PlayerConstants.defaultPlaybackRate);
      expect(options.maxRecoveryAttempts, PlayerConstants.maxRecoveryAttempts);
      expect(options.maxFallbackAttempts, PlayerConstants.maxFallbackAttempts);
    });

    test('of() overrides only the slots it names', () {
      final options = PlayerOptions.of(autoPlay: true, muted: true);

      expect(options.autoPlay, isTrue);
      expect(options.muted, isTrue);
      expect(options.loop, isFalse); // untouched stays default
    });

    test('out-of-range volume, rate or attempts are refused at build time', () {
      expect(() => PlayerOptions.of(volume: 1.5), throwsA(isA<AssertionError>()));
      expect(() => PlayerOptions.of(volume: -0.1), throwsA(isA<AssertionError>()));
      expect(() => PlayerOptions.of(playbackRate: 0.1), throwsA(isA<AssertionError>()));
      expect(() => PlayerOptions.of(playbackRate: 5), throwsA(isA<AssertionError>()));
      expect(() => PlayerOptions.of(maxRecoveryAttempts: -1), throwsA(isA<AssertionError>()));
    });
  });

  group('PlayerEventTypeFilter', () {
    test('an empty filter accepts nothing until widened', () {
      final filter = PlayerEventTypeFilter();

      expect(filter.types, isEmpty);
      expect(filter.acceptAll, isFalse);
      expect(filter.accepts(PlayerEventType.error), isFalse);
    });

    test('membership answers per listed type and acceptAll overrides', () {
      final narrow = PlayerEventTypeFilter.of(types: const {PlayerEventType.error, PlayerEventType.buffering});

      expect(narrow.accepts(PlayerEventType.error), isTrue);
      expect(narrow.accepts(PlayerEventType.buffering), isTrue);
      expect(narrow.accepts(PlayerEventType.playback), isFalse);

      final wide = PlayerEventTypeFilter.of(acceptAll: true);
      expect(wide.accepts(PlayerEventType.playback), isTrue);
    });
  });

  group('PlayerAdapterConfig', () {
    test('defaults decode in hardware with the standard buffer shape', () {
      final config = PlayerAdapterConfig.defaults();

      expect(config.hardwareAcceleration, isTrue);
      expect(config.audioEnabled, isTrue);
      expect(config.volume, 1);
      expect(config.playbackRate, 1);
      expect(config.networkTimeout, const Duration(seconds: 15));
      expect(config.bufferDuration, const Duration(seconds: 5));
      expect(config.options, isEmpty);
      expect(config.isValid, isTrue);
    });

    test('the extension refuses bad volume, rate or negative spans', () {
      final badVolume = PlayerAdapterConfig.of(volume: 1.5);
      final badRate = PlayerAdapterConfig.of(playbackRate: 0);
      final negativeTimeout = PlayerAdapterConfig.of(networkTimeout: const Duration(seconds: -1));

      expect(badVolume.hasValidVolume, isFalse);
      expect(badRate.hasValidRate, isFalse);
      expect(negativeTimeout.isValid, isFalse);
      expect(badVolume.hasValidRate, isTrue); // each check answers alone
    });
  });

  group('PlayerAdapterError', () {
    test('a bare error is unrecoverable with no metadata', () {
      final error = PlayerAdapterError(
        (builder) => builder
          ..type = PlayerAdapterErrorType.network
          ..message = 'socket died',
      );

      expect(error.recoverable, isFalse);
      expect(error.metadata, isEmpty);
      expect(error.backend, isNull);
    });

    test('the category helpers answer network, fallback and retry', () {
      PlayerAdapterError of(PlayerAdapterErrorType type, {bool recoverable = false}) {
        return PlayerAdapterError(
          (builder) => builder
            ..type = type
            ..message = 'x'
            ..recoverable = recoverable,
        );
      }

      expect(of(PlayerAdapterErrorType.network).isNetwork, isTrue);
      expect(of(PlayerAdapterErrorType.openFailed).isNetwork, isFalse);

      expect(of(PlayerAdapterErrorType.unsupportedFormat).requiresFallback, isTrue);
      expect(of(PlayerAdapterErrorType.decoder).requiresFallback, isTrue);
      expect(of(PlayerAdapterErrorType.hardwareDecoder).requiresFallback, isTrue);
      expect(of(PlayerAdapterErrorType.backend).requiresFallback, isTrue);
      expect(of(PlayerAdapterErrorType.network).requiresFallback, isFalse);

      expect(of(PlayerAdapterErrorType.network).retryable, isTrue); // network alone retries
      expect(of(PlayerAdapterErrorType.openFailed).retryable, isFalse);
      expect(of(PlayerAdapterErrorType.openFailed, recoverable: true).retryable, isTrue);
    });
  });

  group('ScheduledSegment', () {
    final clip = ScheduleClip.of(
      source: ProgressiveMediaSource.url('https://example.com/a.mp4'),
      duration: const Duration(seconds: 100),
      id: 'clip-1',
      attributes: const {'ad': 'no'},
    );

    test('duration is the combined span and covers is end-exclusive', () {
      final segment = ScheduledSegment.of(
        clip: clip,
        start: const Duration(seconds: 10),
        end: const Duration(seconds: 40),
      );

      expect(segment.duration, const Duration(seconds: 30));
      expect(segment.covers(const Duration(seconds: 10)), isTrue);
      expect(segment.covers(const Duration(seconds: 39)), isTrue);
      expect(segment.covers(const Duration(seconds: 40)), isFalse); // end exclusive
      expect(segment.covers(const Duration(seconds: 9)), isFalse);
    });

    test('a segment cannot end before it starts', () {
      expect(
        () => ScheduledSegment.of(clip: clip, start: const Duration(seconds: 40), end: const Duration(seconds: 10)),
        throwsA(isA<AssertionError>()),
      );
    });

    test('program time maps forward inside the segment and refuses outside', () {
      final segment = ScheduledSegment.of(
        clip: clip,
        start: const Duration(seconds: 10),
        end: const Duration(seconds: 40),
        programTime: const Duration(minutes: 2),
      );

      expect(segment.programTimeAt(const Duration(seconds: 10)), const Duration(minutes: 2));
      expect(
        segment.programTimeAt(const Duration(seconds: 25)),
        const Duration(minutes: 2) + const Duration(seconds: 15),
      );
      expect(segment.programTimeAt(const Duration(seconds: 40)), isNull); // out of range
      expect(segment.programTimeAt(const Duration(seconds: 5)), isNull);
    });

    test('a segment without program time answers no program mapping', () {
      final ad = ScheduledSegment.of(clip: clip, start: Duration.zero, end: const Duration(seconds: 5));

      expect(ad.programTime, isNull);
      expect(ad.programTimeAt(Duration.zero), isNull);
    });

    test('toMediaSegment keeps the geometry and merges clip attributes', () {
      final segment = ScheduledSegment.of(
        clip: clip,
        start: const Duration(seconds: 10),
        end: const Duration(seconds: 40),
      );
      final media = segment.toMediaSegment();

      expect(media.start, const Duration(seconds: 10));
      expect(media.duration, const Duration(seconds: 30));
      expect(media.label, 'content');
      expect(media.attributes['clipId'], 'clip-1');
      expect(media.attributes['ad'], 'no');
    });
  });

  group('SchedulePosition', () {
    test('clip and kind derive from the segment under the playhead', () {
      final clip = ScheduleClip.of(
        source: ProgressiveMediaSource.url('https://example.com/a.mp4'),
        duration: const Duration(minutes: 1),
        kind: ClipKind.advertisement,
      );
      final segment = ScheduledSegment.of(clip: clip, start: Duration.zero, end: const Duration(seconds: 20));
      final position = SchedulePosition.of(segment: segment, localTime: const Duration(seconds: 3));

      expect(position.clip, clip);
      expect(position.kind, ClipKind.advertisement);
      expect(position.localTime, const Duration(seconds: 3));
    });
  });

  group('PresentationSnapshot', () {
    test('initial reports normal mode, enabled and available at generation zero', () {
      final snapshot = PresentationSnapshot.initial();

      expect(snapshot.mode, PresentationMode.normal);
      expect(snapshot.targetMode, isNull);
      expect(snapshot.transitioning, isFalse);
      expect(snapshot.enabled, isTrue);
      expect(snapshot.available, isTrue);
      expect(snapshot.generation, 0);
      expect(snapshot.error, isNull);
    });

    test('of() keeps what it is handed', () {
      final snapshot = PresentationSnapshot.of(transitioning: true, targetMode: PresentationMode.fullscreen);

      expect(snapshot.transitioning, isTrue);
      expect(snapshot.targetMode, PresentationMode.fullscreen);
    });
  });

  group('PlayerSlotOwner', () {
    test('the four owners answer their flags and ids', () {
      final page = PlayerSlotOwner.page('route-1');
      final preload = PlayerSlotOwner.preload('warm-1');
      final pip = PlayerSlotOwner.pip();
      final system = PlayerSlotOwner.system();

      expect(page.isPage, isTrue);
      expect(page.id, 'route-1');
      expect(preload.isPreload, isTrue);
      expect(pip.isPip, isTrue);
      expect(pip.id, isNull); // pip needs no owner id
      expect(system.isPage, isFalse);
      expect(system.isPreload, isFalse);
      expect(system.isPip, isFalse);
    });
  });

  group('PlayerSlotAssignment', () {
    test('create stamps now and the matchers answer per identity', () {
      final slot = SlotId('slot-1');
      final player = PlayerId('p1');
      final session = SessionId('s1');
      final owner = PlayerSlotOwner.page('route-1');

      final assignment = PlayerSlotAssignment.create(slotId: slot, owner: owner, playerId: player, sessionId: session);

      expect(assignment.createdAt, isNotNull);
      expect(assignment.isPage, isTrue);
      expect(assignment.matchesSlot(slot), isTrue);
      expect(assignment.matchesSlot(SlotId('other')), isFalse);
      expect(assignment.matchesPlayer(player), isTrue);
      expect(assignment.matchesSession(session), isTrue);
    });
  });

  group('PlayerSlotSnapshot', () {
    test('fromState stamps now and the status getters partition the states', () {
      final empty = PlayerSlotSnapshot.fromState(SlotId('slot-1'), PlayerSlotStatus.empty);
      final assigned = PlayerSlotSnapshot.fromState(SlotId('slot-1'), PlayerSlotStatus.assigned);
      final active = PlayerSlotSnapshot.fromState(SlotId('slot-1'), PlayerSlotStatus.active, playerId: PlayerId('p1'));

      expect(empty.isEmpty, isTrue);
      expect(assigned.isAssigned, isTrue);
      expect(active.isActive, isTrue);
      expect(active.playerId, PlayerId('p1'));
      expect(empty.createdAt, isNotNull);
    });
  });

  group('SourceLocation', () {
    test('each factory stamps its type and validity follows the payload', () {
      final network = SourceLocation.network(Uri.parse('https://example.com/v.m3u8'));
      final file = SourceLocation.file('/tmp/v.mp4');
      final asset = SourceLocation.asset('assets/v.mp4');
      final custom = SourceLocation.custom('rtsp-bridge://x');
      final empty = SourceLocation.empty();

      expect(network.type, SourceLocationType.network);
      expect(network.isValid, isTrue);
      expect(network.isNetwork, isTrue);
      expect(network.value, 'https://example.com/v.m3u8');

      expect(file.type, SourceLocationType.file);
      expect(file.isLocal, isTrue);
      expect(file.value, '/tmp/v.mp4');

      expect(asset.type, SourceLocationType.asset);
      expect(asset.isLocal, isTrue);

      expect(custom.type, SourceLocationType.custom);
      expect(custom.isValid, isTrue);

      expect(empty.isValid, isFalse);
      expect(SourceLocation.of(type: SourceLocationType.file).isValid, isFalse); // type without payload
    });
  });

  group('SourceDescriptor', () {
    test('empty carries the unknown id and location, invalid by default', () {
      final descriptor = SourceDescriptor.empty();

      expect(descriptor.type, SourceType.unknown);
      expect(descriptor.attributes, isEmpty);
      expect(descriptor.isValid, isFalse); // an empty location is not valid
    });

    test('the extension answers headers, metadata, network and priority rewrites', () {
      final descriptor = SourceDescriptor.of(
        id: SourceId('src'),
        location: SourceLocation.network(Uri.parse('https://example.com/v.mp4')),
        protocol: SourceProtocol.https,
        headers: SourceHeaders(const {'referer': 'x'}),
        metadata: SourceMetadata.of(title: 'T'),
        live: true,
        priority: 1,
      );

      expect(descriptor.isValid, isTrue);
      expect(descriptor.hasHeaders, isTrue);
      expect(descriptor.hasMetadata, isTrue);
      // isNetwork reads the protocol enum, not the location type: a network
      // location with an unknown protocol is NOT network.
      expect(descriptor.isNetwork, isTrue);

      final unknownProtocol = SourceDescriptor.of(
        id: SourceId('src2'),
        location: SourceLocation.network(Uri.parse('https://example.com/w.mp4')),
      );
      expect(unknownProtocol.isNetwork, isFalse);

      final promoted = descriptor.withPriority(9).putAttribute('note', 'x');
      expect(promoted.priority, 9);
      expect(promoted.attributes['note'], 'x');
      expect(descriptor.priority, 1); // original untouched
    });
  });

  group('SourceIdentity', () {
    test('unknown is not known and attributes patch immutably', () {
      final unknown = SourceIdentity.unknown();

      expect(unknown.isKnown, isFalse);
      expect(unknown.hasExternalId, isFalse);
      expect(unknown.hasProvider, isFalse);

      final known = SourceIdentity.of(id: SourceId('src'), provider: 'demo', externalId: 'e1');
      expect(known.isKnown, isTrue);
      expect(known.hasProvider, isTrue);
      expect(known.hasExternalId, isTrue);

      final tagged = known.putAttribute('tier', 'a');
      expect(tagged.attributes['tier'], 'a');
      expect(known.attributes, isEmpty); // original untouched
    });
  });

  group('SourceMetadata', () {
    test('empty answers empty and extras patch and remove immutably', () {
      final empty = SourceMetadata.empty();

      expect(empty.isEmpty, isTrue);
      expect(empty.hasArtwork, isFalse);
      expect(empty.hasDuration, isFalse);

      final tagged = empty.putExtra('genre', 'news');
      expect(tagged['genre'], 'news');
      expect(tagged.isEmpty, isFalse);

      final stripped = tagged.removeExtra('genre');
      expect(stripped['genre'], isNull);
      expect(tagged['genre'], 'news'); // the intermediate is untouched
    });

    test('a filled metadata answers not-empty with its artwork and duration', () {
      final meta = SourceMetadata.of(
        title: 'T',
        artwork: Uri.parse('https://example.com/p.png'),
        duration: const Duration(minutes: 3),
      );

      expect(meta.isEmpty, isFalse);
      expect(meta.hasArtwork, isTrue);
      expect(meta.hasDuration, isTrue);
    });
  });

  group('SourceRequest', () {
    test('fromUri mints an id and defaults cache and fallback on', () {
      final request = SourceRequest.fromUri(Uri.parse('https://example.com/live.m3u8'));

      expect(request.hasUri, isTrue);
      expect(request.hasSourceId, isFalse);
      expect(request.resolvable, isTrue);
      expect(request.enableCache, isTrue);
      expect(request.allowFallback, isTrue);
      expect(request.isLive, isFalse);
      expect(request.type, SourceType.unknown);
    });

    test('a request with only a source id is still resolvable', () {
      final request = SourceRequest.of(id: RequestId.generate(), sourceId: SourceId('src'));

      expect(request.hasUri, isFalse);
      expect(request.resolvable, isTrue);

      expect(SourceRequest.of(id: RequestId.generate()).resolvable, isFalse);
    });

    test('attributes patch immutably', () {
      final request = SourceRequest.fromUri(Uri.parse('https://example.com/v.mp4')).putAttribute('q', 'high');

      expect(request.attributes['q'], 'high');
    });
  });

  group('QualitySwitchOutcome', () {
    test('nothing is rolled back unless the outcome says so', () {
      final outcome = QualitySwitchOutcome.of(
        result: QualitySwitchResult.applied,
        from: null,
        to: QualityCandidate.of(
          label: '1080p',
          source: ProgressiveMediaSource.url('https://example.com/h.mp4'),
          bitrate: 5000000,
        ),
      );

      expect(outcome.restored, isFalse); // the hook default
      expect(outcome.result, QualitySwitchResult.applied);
      expect(outcome.from, isNull);
      expect(outcome.to.label, '1080p');
    });

    test('a failed switch remembers where it came from', () {
      final from = QualityCandidate.of(label: '1080p', source: ProgressiveMediaSource.url('https://example.com/h.mp4'));

      final outcome = QualitySwitchOutcome.of(
        result: QualitySwitchResult.failed,
        from: from,
        to: QualityCandidate.of(label: '720p', source: ProgressiveMediaSource.url('https://example.com/l.mp4')),
        error: StateError('refused'),
      );

      expect(outcome.result, QualitySwitchResult.failed);
      expect(outcome.from?.label, '1080p');
      expect(outcome.error, isA<StateError>());
    });
  });
}
