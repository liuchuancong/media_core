import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/job/job_outcome.dart';

/// A reporter that keeps every line it was handed.
class _RecordingReporter implements MediaJobReporter {
  final starts = <MediaJobStart>[];
  final outcomes = <MediaJobOutcome>[];

  @override
  void reportStart(MediaJobStart start) => starts.add(start);

  @override
  void report(MediaJobOutcome outcome) => outcomes.add(outcome);
}

void main() {
  setUp(MediaJobReporting.reset);
  tearDown(MediaJobReporting.reset);

  group('MediaJobKind', () {
    test('a job is a download or a recording and nothing else', () {
      expect(MediaJobKind.values, [MediaJobKind.download, MediaJobKind.recording]);
      expect(MediaJobKind.download, isNot(MediaJobKind.recording));
    });
  });

  group('MediaJobStart', () {
    test('a start carries its kind and the label the viewer knows', () {
      const start = MediaJobStart(kind: MediaJobKind.recording, label: '房间直播录制');

      expect(start.kind, MediaJobKind.recording);
      expect(start.label, '房间直播录制');
    });

    test('a start is a constant through and through', () {
      // The record travels across packages; const-ness keeps the common
      // cases allocation-free.
      const a = MediaJobStart(kind: MediaJobKind.download, label: 'episode.mp4');
      const b = MediaJobStart(kind: MediaJobKind.download, label: 'episode.mp4');

      expect(identical(a, b), isTrue);
    });

    test('toString names the kind and the label', () {
      const start = MediaJobStart(kind: MediaJobKind.download, label: 'episode.mp4');

      expect(start.toString(), 'MediaJobStart(download, episode.mp4)');
    });
  });

  group('MediaJobOutcome', () {
    test('a minimal outcome is just the verdict line', () {
      const outcome = MediaJobOutcome(kind: MediaJobKind.download, label: 'episode.mp4', success: true);

      expect(outcome.kind, MediaJobKind.download);
      expect(outcome.label, 'episode.mp4');
      expect(outcome.success, isTrue);
      expect(outcome.bytesWritten, isNull);
      expect(outcome.elapsed, isNull);
      expect(outcome.path, isNull);
      expect(outcome.error, isNull);
    });

    test('a full outcome carries the whole receipt', () {
      const outcome = MediaJobOutcome(
        kind: MediaJobKind.recording,
        label: '房间直播录制',
        success: true,
        bytesWritten: 1048576,
        elapsed: Duration(minutes: 3),
        path: '/downloads/room.flv',
      );

      expect(outcome.bytesWritten, 1048576);
      expect(outcome.elapsed, const Duration(minutes: 3));
      expect(outcome.path, '/downloads/room.flv');
      expect(outcome.error, isNull);
    });

    test('a failed outcome names its error', () {
      final outcome = MediaJobOutcome(
        kind: MediaJobKind.download,
        label: 'episode.mp4',
        success: false,
        error: StateError('network gone'),
      );

      expect(outcome.success, isFalse);
      expect(outcome.error, isA<StateError>());
    });

    test('toString announces a finished job with ok', () {
      const outcome = MediaJobOutcome(kind: MediaJobKind.download, label: 'episode.mp4', success: true);

      expect(outcome.toString(), 'MediaJobOutcome(download, episode.mp4, ok)');
    });

    test('toString announces a failed job and appends the error', () {
      final outcome = MediaJobOutcome(
        kind: MediaJobKind.download,
        label: 'episode.mp4',
        success: false,
        error: StateError('network gone'),
      );

      expect(outcome.toString(), 'MediaJobOutcome(download, episode.mp4, failed, Bad state: network gone)');
    });

    test('toString counts bytes and seconds when it knows them', () {
      const outcome = MediaJobOutcome(
        kind: MediaJobKind.recording,
        label: '房间直播录制',
        success: true,
        bytesWritten: 2048,
        elapsed: Duration(seconds: 90),
      );

      expect(outcome.toString(), contains(', 2048B'));
      expect(outcome.toString(), contains(', 90s'));
    });

    test('toString stays quiet about what it does not know', () {
      const outcome = MediaJobOutcome(kind: MediaJobKind.recording, label: '房间直播录制', success: true);

      final text = outcome.toString();

      expect(text, isNot(contains('B')));
      expect(text, isNot(contains('s)')));
      expect(text, isNot(contains('path'))); // the path is for the tap, not the line
    });
  });

  group('MediaJobReporter', () {
    test('a reporter receives the start and the outcome it is handed', () {
      final reporter = _RecordingReporter();
      const start = MediaJobStart(kind: MediaJobKind.recording, label: '房间直播录制');
      const outcome = MediaJobOutcome(kind: MediaJobKind.recording, label: '房间直播录制', success: true);

      reporter
        ..reportStart(start)
        ..report(outcome);

      expect(reporter.starts, [start]);
      expect(reporter.outcomes, [outcome]);
    });

    test('reporting a result never implies a start', () {
      // The two calls are separate choices: a results-only host installs a
      // reporter and only ever sees report().
      final reporter = _RecordingReporter();
      const outcome = MediaJobOutcome(kind: MediaJobKind.download, label: 'episode.mp4', success: false);

      reporter.report(outcome);

      expect(reporter.starts, isEmpty);
      expect(reporter.outcomes, hasLength(1));
    });
  });

  group('MediaJobReporting', () {
    test('the slot starts empty so a host owes no notification plugin', () {
      expect(MediaJobReporting.reporter, isNull);
    });

    test('an installed reporter is what the job packages reach', () {
      final reporter = _RecordingReporter();

      MediaJobReporting.reporter = reporter;

      expect(MediaJobReporting.reporter, same(reporter));
    });

    test('a new install replaces the old one without a reset', () {
      final first = _RecordingReporter();
      final second = _RecordingReporter();

      MediaJobReporting.reporter = first;
      MediaJobReporting.reporter = second;

      expect(MediaJobReporting.reporter, same(second));
    });

    test('reset forgets the reporter', () {
      MediaJobReporting.reporter = _RecordingReporter();

      MediaJobReporting.reset();

      expect(MediaJobReporting.reporter, isNull);
    });

    test('reset stays harmless when the slot is already empty', () {
      expect(MediaJobReporting.reporter, isNull);

      MediaJobReporting.reset();
      MediaJobReporting.reset();

      expect(MediaJobReporting.reporter, isNull);
    });

    test('a job hands its line to whoever is installed at that moment', () {
      final reporter = _RecordingReporter();
      MediaJobReporting.reporter = reporter;

      MediaJobReporting.reporter?.report(
        const MediaJobOutcome(kind: MediaJobKind.download, label: 'episode.mp4', success: true),
      );

      expect(reporter.outcomes, hasLength(1));
      expect(reporter.outcomes.single.label, 'episode.mp4');
    });

    test('with nobody installed the job says nothing and nothing throws', () {
      MediaJobReporting.reset();

      // The null-aware hand-off is the whole deal: no reporter installed,
      // no notification plugin linked, no crash.
      MediaJobReporting.reporter?.report(
        const MediaJobOutcome(kind: MediaJobKind.download, label: 'episode.mp4', success: true),
      );
      MediaJobReporting.reporter?.reportStart(const MediaJobStart(kind: MediaJobKind.download, label: 'episode.mp4'));

      expect(MediaJobReporting.reporter, isNull);
    });
  });
}
