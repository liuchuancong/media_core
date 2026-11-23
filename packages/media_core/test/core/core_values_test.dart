import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/core/capability/media_capabilities.dart';
import 'package:media_core/src/core/capability/player_media_type.dart';
import 'package:media_core/src/core/model/player_metrics.dart';

/// The core values' residual seams: the player metrics value object, the
/// media capabilities model and the media type. All three are pure values,
/// so the pins target the sharp edges of their derived answers rather than
/// plumbing.
const PlayerMetrics _empty = PlayerMetrics.empty;

void main() {
  group('PlayerMetrics', () {
    test('the defaults answer an idle player', () {
      const metrics = PlayerMetrics.empty;

      expect(metrics.playbackRate, 1.0);
      expect(metrics.volume, 1.0);
      expect(metrics.droppedFrames, 0);
      expect(metrics.hasPosition, isFalse);
      expect(metrics.hasDuration, isFalse);
      expect(metrics.hasVideoDimensions, isFalse);
      expect(metrics.isLive, isTrue, reason: 'no duration reads as live — the documented heuristic');
      expect(metrics.metadata, isEmpty);
    });

    test('the constructor refuses negative counters and out-of-range audio', () {
      // The guards are asserts, so they raise assertion errors, not
      // ArgumentErrors — the shape matters less than the refusal itself.
      expect(() => PlayerMetrics(droppedFrames: -1), throwsA(isA<Error>()));
      expect(() => PlayerMetrics(volume: 1.5), throwsA(isA<Error>()));
      expect(() => PlayerMetrics(playbackRate: 0), throwsA(isA<Error>()));
      expect(() => PlayerMetrics(networkBytesSent: -1), throwsA(isA<Error>()));
    });

    test('buffer ahead answers the gap and clamps a reversed one to zero', () {
      final ahead = _empty.withPosition(const Duration(seconds: 10)).withBufferedPosition(const Duration(seconds: 25));
      final behind = _empty.withPosition(const Duration(seconds: 30)).withBufferedPosition(const Duration(seconds: 10));

      expect(ahead.bufferAhead, const Duration(seconds: 15));
      expect(ahead.isBufferedAhead, isTrue);
      expect(behind.bufferAhead, Duration.zero, reason: 'a reversed buffer is not negative headroom');
      expect(behind.isBufferedAhead, isFalse);
      expect(_empty.bufferAhead, isNull);
    });

    test('the aspect ratio sorts the frame and refuses a zero edge', () {
      final portrait = _empty.withVideoDimensions(width: 9, height: 16);
      final landscape = _empty.withVideoDimensions(width: 16, height: 9);
      final square = _empty.withVideoDimensions(width: 8, height: 8);
      final degenerate = _empty.withVideoDimensions(width: 0, height: 8);

      expect(portrait.isPortrait, isTrue);
      expect(landscape.isLandscape, isTrue);
      expect(square.isSquare, isTrue);
      expect(degenerate.videoAspectRatio, isNull, reason: 'width zero is accepted but answers no ratio');
      expect(() => _empty.withVideoDimensions(width: -1, height: 8), throwsArgumentError);
    });

    test('the frame ratios stay inside their ranges', () {
      final clean = _empty.withRenderedFrames(90).withDroppedFrames(10).withDecodedFrames(100);
      const blind = _empty;
      final inverted = _empty.withRenderedFrames(5).withDroppedFrames(20);

      expect(clean.droppedFrameRatio, closeTo(0.1, 1e-9));
      expect(clean.renderEfficiency, 0.9);
      expect(clean.retainedFrames, 80);
      expect(blind.droppedFrameRatio, 0);
      expect(blind.renderEfficiency, 0, reason: 'nothing decoded, nothing to rate');
      expect(inverted.retainedFrames, 0, reason: 'the floor is zero, not a negative count');
    });

    test('copyWith cannot clear a field; the without builders are the clearing path', () {
      final withData = _empty
          .withPosition(const Duration(seconds: 1))
          .withDuration(const Duration(seconds: 100))
          .withVideoDimensions(width: 8, height: 8);

      // Null is "keep" in copyWith — clearing must go through the builders
      // that rebuild the object by hand.
      expect(withData.copyWith(), equals(withData));

      final noPosition = withData.withoutPosition();
      expect(noPosition.hasPosition, isFalse);
      expect(noPosition.hasDuration, isTrue);

      final noDimensions = withData.withoutVideoDimensions();
      expect(noDimensions.hasVideoDimensions, isFalse);
      expect(noDimensions.hasDuration, isTrue);

      final noDuration = withData.withoutDuration();
      expect(noDuration.hasDuration, isFalse);
      expect(noDuration.hasPosition, isTrue, reason: 'only the named field is dropped');
    });

    test('the typed builders validate their ranges', () {
      const base = _empty;

      expect(() => base.withPlaybackRate(0), throwsArgumentError);
      expect(() => base.withVolume(1.5), throwsArgumentError);
      expect(() => base.withVideoDimensions(width: -1, height: 8), throwsArgumentError);
      // A negative counter clamps instead of throwing — the with* counters
      // are lenient by design.
      expect(base.withDroppedFrames(-3).droppedFrames, 0);
      expect(base.withVolume(0.5).volume, 0.5);
    });

    test('metadata answers by key with typed reads and clears atomically', () {
      final base = _empty.withMetadata('tag', 'hd').withMetadataMap(<String, Object?>{'line': 2});

      expect(base.metadataValue('tag'), 'hd');
      expect(base.metadataAs<int>('line'), 2);
      expect(base.metadataAs<String>('line'), isNull, reason: 'a mistyped read answers null, not a cast error');
      expect(base.containsMetadata('line'), isTrue);

      final cleared = base.clearMetadata();
      expect(cleared.metadata, isEmpty);
      expect(identical(base.clearMetadata(), base), isFalse);
      expect(identical(_empty.clearMetadata(), PlayerMetrics.empty), isTrue);
    });

    test('equal metrics are equal by their fields', () {
      final first = _empty.withPosition(const Duration(seconds: 5));
      final second = _empty.withPosition(const Duration(seconds: 5));

      expect(first, equals(second));
      expect(first, isNot(equals(first.withErrorCount(1))));
    });
  });

  group('MediaCapabilities', () {
    test('the presets describe their media', () {
      expect(MediaCapabilities.unknown.isUnknown, isTrue);
      expect(MediaCapabilities.audioOnly.isAudioOnly, isTrue);
      expect(MediaCapabilities.videoOnly.isVideoOnly, isTrue);
      expect(MediaCapabilities.audioVideo.isAudioVideo, isTrue);
      expect(MediaCapabilities.live.isLive, isTrue);
      expect(MediaCapabilities.onDemand.isSeekable, isTrue);
    });

    test('a live stream has no finite duration even when duration is supported', () {
      const live = MediaCapabilities(hasAudio: true, supportsDuration: true, supportsLive: true);
      const file = MediaCapabilities(hasAudio: true, supportsDuration: true);

      expect(live.hasFiniteDuration, isFalse, reason: 'live media never ends at a known point');
      expect(file.hasFiniteDuration, isTrue);
    });

    test('track selection needs at least one multi-track shelf', () {
      const single = MediaCapabilities(hasAudio: true, hasSubtitles: true);
      const multi = MediaCapabilities(hasAudio: true, hasMultipleSubtitleTracks: true);

      expect(single.hasTrackSelection, isFalse);
      expect(multi.hasTrackSelection, isTrue);
      expect(multi.supportsMultipleSubtitleTracks, isTrue);
    });

    test('the without builders clear their family, not just the one flag', () {
      const rich = MediaCapabilities(
        hasAudio: true,
        hasVideo: true,
        hasSubtitles: true,
        hasMultipleAudioTracks: true,
        hasMultipleVideoTracks: true,
        hasMultipleSubtitleTracks: true,
        supportsSeeking: true,
      );

      final noAudio = rich.withoutAudio();
      expect(noAudio.hasAudio, isFalse);
      expect(noAudio.hasMultipleAudioTracks, isFalse, reason: 'dropping audio drops its multi-track shelf too');
      expect(noAudio.hasVideo, isTrue);

      final noSeek = rich.withoutSeeking();
      expect(noSeek.supportsSeeking, isFalse);
      expect(noSeek.hasAudio, isTrue);

      final videoOnly = rich.asVideoOnly();
      expect(videoOnly.isVideoOnly, isTrue);
      expect(videoOnly.hasMultipleAudioTracks, isTrue, reason: 'asVideoOnly only flips the presence flags');
    });

    test('equal capability sets are equal regardless of construction order', () {
      // audioVideo is exactly (hasAudio, hasVideo); a copyWith-built twin is a
      // distinct runtime instance that must still compare equal by fields.
      final rebuilt = MediaCapabilities.unknown.copyWith(hasAudio: true, hasVideo: true);
      expect(MediaCapabilities.audioVideo, rebuilt);
      expect(identical(MediaCapabilities.audioVideo, rebuilt), isFalse);
      expect(MediaCapabilities.audioVideo, isNot(MediaCapabilities.audioOnly));
    });
  });

  group('PlayerMediaType', () {
    test('the four built-ins answer their own flags and no others', () {
      for (final type in PlayerMediaType.builtIns) {
        expect(type.isBuiltIn, isTrue, reason: type.value);
      }

      expect(PlayerMediaType.unknown.isUnknown, isTrue);
      expect(PlayerMediaType.unknown.isPlayable, isFalse);
      expect(PlayerMediaType.audio.isAudioOnly, isTrue);
      expect(PlayerMediaType.audio.hasAudio, isTrue);
      expect(PlayerMediaType.audio.hasVideo, isFalse);
      expect(PlayerMediaType.video.isVideoOnly, isTrue);
      expect(PlayerMediaType.audioVideo.isCombined, isTrue);
      expect(PlayerMediaType.audioVideo.hasAudio, isTrue);
      expect(PlayerMediaType.audioVideo.hasVideo, isTrue);
      expect(PlayerMediaType.audioVideo.isPlayable, isTrue);
      expect(PlayerMediaType.audio.isKnown, isTrue);
    });

    test('a custom type is not built-in but can share the unknown shape', () {
      final custom = PlayerMediaType.custom('karaoke');

      expect(custom.isBuiltIn, isFalse);
      expect(custom.isCustom, isTrue);
      expect(custom.hasAudio, isFalse);
      expect(custom.hasVideo, isFalse);
      expect(custom.hasSameCapabilitiesAs(PlayerMediaType.unknown), isTrue, reason: 'no audio, no video — same shape');
      expect(custom.hasSameCapabilitiesAs(PlayerMediaType.audio), isFalse);
    });

    test('empty values are refused at every door', () {
      expect(() => PlayerMediaType('   '), throwsArgumentError);
      expect(PlayerMediaType.tryParse('   '), isNull);
      expect(PlayerMediaType.tryParse(null), isNull);
      expect(PlayerMediaType.tryParse('audio'), PlayerMediaType.audio);
    });

    test('json and built-in lookup answer conservatively', () {
      expect(PlayerMediaType.fromJson('video'), PlayerMediaType.video);
      expect(() => PlayerMediaType.fromJson(3), throwsFormatException);

      expect(PlayerMediaType.isBuiltInValue('audio'), isTrue);
      expect(PlayerMediaType.isBuiltInValue('karaoke'), isFalse);
      expect(PlayerMediaType.builtInFor('karaoke'), PlayerMediaType.unknown, reason: 'unknown values map to unknown');
      expect(PlayerMediaType.builtInFor('audio_video'), PlayerMediaType.audioVideo);
    });

    test('equality rides the value; capability comparison rides the shape', () {
      expect(PlayerMediaType.parse('audio'), PlayerMediaType.audio);
      expect(PlayerMediaType.audio.isSameAs(PlayerMediaType.audio), isTrue);
      expect(PlayerMediaType.audio.isDifferentFrom(PlayerMediaType.video), isTrue);
      expect(PlayerMediaType.audio.compareTo(PlayerMediaType.video), lessThan(0));
    });
  });
}
