import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/adapter/contract/player_adapter_capabilities.dart';
import 'package:media_core/src/adapter/select/composite_support.dart';
import 'package:media_core/src/models/source/media_track.dart';
import 'package:media_core/src/models/source/media_track_type.dart';
import 'package:media_core/src/planning/default_media_source_planner.dart';
import 'package:media_core/src/planning/media_source_plan.dart';
import 'package:media_core/src/source/model/media_source.dart';

const _planner = DefaultMediaSourcePlanner();

MediaTrack _track(String url, MediaTrackType kind) => MediaTrack.of(uri: Uri.parse(url), kind: kind);

void main() {
  group('the three rules', () {
    test('a progressive source is handed over unchanged, whatever the backend says', () {
      final source = ProgressiveMediaSource.url('https://cdn.example.com/live.m3u8');

      for (final support in CompositeSupport.values) {
        final plan = _planner.plan(source, PlayerAdapterCapabilities(compositeSupport: support));

        expect(plan, DirectPlan(source));
        expect(plan.isPlayable, isTrue);
      }
    });

    test('a composite on a native backend is planned composite and native', () {
      final source = CompositeMediaSource(
        videoTracks: [_track('https://example.com/v.m4s', MediaTrackType.video)],
        audioTracks: [_track('https://example.com/a.m4s', MediaTrackType.audio)],
      );

      final plan = _planner.plan(source, const PlayerAdapterCapabilities(compositeSupport: CompositeSupport.native));

      expect(plan, isA<CompositePlan>());
      expect((plan as CompositePlan).mode, CompositeSupport.native);
      expect(plan.source, source);
      expect(plan.isPlayable, isTrue);
    });

    test('an external-audio backend keeps its own mode in the plan', () {
      final source = CompositeMediaSource(
        videoTracks: [_track('https://example.com/v.m4s', MediaTrackType.video)],
        audioTracks: [_track('https://example.com/a.m4s', MediaTrackType.audio)],
      );

      final plan = _planner.plan(
        source,
        const PlayerAdapterCapabilities(compositeSupport: CompositeSupport.externalAudio),
      );

      expect((plan as CompositePlan).mode, CompositeSupport.externalAudio);
    });

    test('a composite on a one-URL backend is refused, with the source attached', () {
      final source = CompositeMediaSource(
        videoTracks: [_track('https://example.com/v.m4s', MediaTrackType.video)],
        audioTracks: [_track('https://example.com/a.m4s', MediaTrackType.audio)],
      );

      final plan = _planner.plan(
        source,
        const PlayerAdapterCapabilities(), // compositeSupport defaults to none
      );

      expect(plan, isA<UnsupportedPlan>());
      expect(plan.isPlayable, isFalse);
      expect((plan as UnsupportedPlan).source, source);
    });

    test('an audio-only composite still plans as composite', () {
      final source = CompositeMediaSource(audioTracks: [_track('https://example.com/a.flac', MediaTrackType.audio)]);

      final plan = _planner.plan(source, const PlayerAdapterCapabilities(compositeSupport: CompositeSupport.native));

      expect(plan, isA<CompositePlan>());
    });
  });

  group('the refusal message', () {
    test('names the track counts a receiver would have to merge', () {
      final source = CompositeMediaSource(
        videoTracks: [
          _track('https://example.com/v1.m4s', MediaTrackType.video),
          _track('https://example.com/v2.m4s', MediaTrackType.video),
        ],
        audioTracks: [
          _track('https://example.com/a1.m4s', MediaTrackType.audio),
          _track('https://example.com/a2.m4s', MediaTrackType.audio),
          _track('https://example.com/a3.m4s', MediaTrackType.audio),
        ],
        subtitleTracks: [_track('https://example.com/s.vtt', MediaTrackType.subtitle)],
      );

      final plan = _planner.plan(source, const PlayerAdapterCapabilities()) as UnsupportedPlan;

      // Video and audio count; subtitles ride along but are not part of the
      // merge the backend is being asked for.
      expect(plan.reason, contains('2 video + 3 audio'));
      expect(plan.reason, contains('Register a backend'));
    });
  });

  group('the plan values', () {
    test('equality reads the fields, not the instance', () {
      final source = ProgressiveMediaSource.url('https://example.com/a.mp4');
      final composite = CompositeMediaSource(
        videoTracks: [_track('https://example.com/v.m4s', MediaTrackType.video)],
        audioTracks: [_track('https://example.com/a.m4s', MediaTrackType.audio)],
      );

      expect(DirectPlan(source), DirectPlan(ProgressiveMediaSource.url('https://example.com/a.mp4')));
      expect(DirectPlan(source).hashCode, DirectPlan(source).hashCode);

      expect(CompositePlan(composite), CompositePlan(composite)); // the native default
      expect(CompositePlan(composite), isNot(CompositePlan(composite, mode: CompositeSupport.externalAudio)));

      expect(const UnsupportedPlan('no'), const UnsupportedPlan('no'));
      expect(const UnsupportedPlan('no'), isNot(const UnsupportedPlan('different')));
    });

    test('planning is pure: the same inputs give the same plan twice', () {
      final source = CompositeMediaSource(
        videoTracks: [_track('https://example.com/v.m4s', MediaTrackType.video)],
        audioTracks: [_track('https://example.com/a.m4s', MediaTrackType.audio)],
      );
      const capabilities = PlayerAdapterCapabilities(); // compositeSupport defaults to none

      expect(_planner.plan(source, capabilities), _planner.plan(source, capabilities));
    });

    test('the mode can never be none on a playable composite plan', () {
      // The planner refuses a none backend outright, so the only composite
      // plans that exist carry native or external-audio — the constructor's
      // native default is the hand-built case, never a planner verdict.
      final source = CompositeMediaSource(
        videoTracks: [_track('https://example.com/v.m4s', MediaTrackType.video)],
        audioTracks: [_track('https://example.com/a.m4s', MediaTrackType.audio)],
      );

      final plan = _planner.plan(source, const PlayerAdapterCapabilities(compositeSupport: CompositeSupport.native));

      expect((plan as CompositePlan).mode, isNot(CompositeSupport.none));
    });
  });
}
