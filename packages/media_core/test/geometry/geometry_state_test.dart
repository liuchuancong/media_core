import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/geometry/state/geometry_event.dart';
import 'package:media_core/src/geometry/state/geometry_snapshot.dart';
import 'package:media_core/src/geometry/state/geometry_state.dart';
import 'package:media_core/src/geometry/value/display_size.dart';
import 'package:media_core/src/geometry/value/pixel_ratio.dart';
import 'package:media_core/src/geometry/value/video_geometry.dart';
import 'package:media_core/src/geometry/value/video_rotation.dart';
import 'package:media_core/src/geometry/value/video_size.dart';

VideoGeometry _geometry({int width = 1920, int height = 1080}) {
  return VideoGeometry.derived(
    videoSize: VideoSize(width: width, height: height),
    displaySize: const DisplaySize(width: 1280, height: 720),
    rotation: const VideoRotationInfo.none(),
    pixelRatio: const PixelRatioValue(2),
  );
}

void main() {
  group('GeometryState', () {
    test('the initial state knows nothing', () {
      const state = GeometryState.initial();

      expect(state.initialized, isFalse);
      expect(state.generation, 0);
      expect(state.updatedAt, isNull);
      expect(state.hasVideo, isFalse);
      expect(state.canRender, isFalse);
      expect(state.orientation.isUnknown, isTrue);
    });

    test('an update marks the state initialized and stamps the moment', () {
      final state = const GeometryState.initial().updateGeometry(_geometry(), generation: 1);

      expect(state.initialized, isTrue);
      expect(state.generation, 1);
      expect(state.hasVideo, isTrue);
      expect(state.updatedAt, isNotNull);
    });

    test('reduce applies a newer generation and refuses an older one', () {
      const state = GeometryState.initial();
      final first = state.updateGeometry(_geometry(width: 640), generation: 3);

      final newer = first.reduce(GeometryEvent.changed(_geometry(width: 1280), 4));

      expect(newer.geometry.videoSize, const VideoSize(width: 1280, height: 1080));
      expect(newer.generation, 4);

      final stale = newer.reduce(GeometryEvent.changed(_geometry(width: 100), 3));

      expect(stale, same(newer)); // an old callback changes nothing
      expect(stale.geometry.videoSize, const VideoSize(width: 1280, height: 1080));
    });

    test('reduce applies reset from a newer generation and refuses a stale one', () {
      final state = const GeometryState.initial().updateGeometry(_geometry(), generation: 5);

      final cleared = state.reduce(const GeometryEvent.reset(6));

      expect(cleared.initialized, isFalse);
      expect(cleared.generation, 6);
      expect(cleared.hasVideo, isFalse);

      expect(state.reduce(const GeometryEvent.reset(4)), same(state)); // a stale reset is noise
    });

    test('generation helpers re-stamp without inventing facts', () {
      final state = const GeometryState.initial().updateGeometry(_geometry(), generation: 2);

      final moved = state.withGeneration(7);

      expect(moved.generation, 7);
      expect(moved.geometry, state.geometry);
      expect(moved.updatedAt, state.updatedAt); // a re-stamp is not an update
      expect(moved.nextGeneration().generation, 8);
    });

    test('clear empties the geometry and un-initializes', () {
      final state = const GeometryState.initial().updateGeometry(_geometry(), generation: 1);

      final cleared = state.clear(generation: 2);

      expect(cleared.geometry, const VideoGeometry.empty());
      expect(cleared.initialized, isFalse);
      expect(cleared.updatedAt, isNotNull);
    });

    test('the aspect ratio accessor reads the stored geometry', () {
      final state = const GeometryState.initial().updateGeometry(_geometry(), generation: 1);

      expect(state.aspectRatio, closeTo(16 / 9, 1e-9));
    });
  });

  group('GeometrySnapshot', () {
    test('fromState carries the state facts into a read-only view', () {
      final state = const GeometryState.initial().updateGeometry(_geometry(), generation: 3);

      final snapshot = GeometrySnapshot.fromState(state);

      expect(snapshot.generation, 3);
      expect(snapshot.initialized, isTrue);
      expect(snapshot.timestamp, state.updatedAt);
      expect(snapshot.hasVideo, isTrue);
      expect(snapshot.canRender, isTrue);
      expect(snapshot.videoSize, const VideoSize(width: 1920, height: 1080));
      expect(snapshot.displaySize, const DisplaySize(width: 1280, height: 720));
      expect(snapshot.rotation, const VideoRotationInfo.none());
      expect(snapshot.pixelRatio, const PixelRatioValue(2));
    });

    test('the empty snapshot answers null sizes and no facts', () {
      const snapshot = GeometrySnapshot.empty();

      expect(snapshot.initialized, isFalse);
      expect(snapshot.videoSize, isNull); // nothing decoded, nothing shown
      expect(snapshot.displaySize, isNull);
      expect(snapshot.timestamp, isNull);
    });

    test('an uninitialized state hides its sizes behind nulls', () {
      final snapshot = GeometrySnapshot.fromState(
        const GeometryState.initial().updateGeometry(_geometry(), generation: 1).clear(generation: 2),
      );

      expect(snapshot.videoSize, isNull);
      expect(snapshot.displaySize, isNull);
      expect(snapshot.isPortrait, isFalse);
      expect(snapshot.isLandscape, isFalse);
    });

    test('differsFrom reacts to geometry or generation, not to identity', () {
      final state = const GeometryState.initial().updateGeometry(_geometry(), generation: 1);
      final snapshot = GeometrySnapshot.fromState(state);

      expect(snapshot.differsFrom(snapshot), isFalse); // same facts, no difference

      final newGeneration = GeometrySnapshot.fromState(state.withGeneration(2));
      expect(snapshot.differsFrom(newGeneration), isTrue); // the lifecycle moved

      final newGeometry = GeometrySnapshot.fromState(state.updateGeometry(_geometry(width: 640), generation: 2));
      expect(snapshot.differsFrom(newGeometry), isTrue);
    });

    test('a snapshot round-trips through its map', () {
      final snapshot = GeometrySnapshot.fromState(
        const GeometryState.initial().updateGeometry(_geometry(), generation: 4),
      );

      final restored = GeometrySnapshot.fromMap(snapshot.toMap());

      expect(restored.geometry, snapshot.geometry);
      expect(restored.generation, 4);
      expect(restored.initialized, isTrue);
      expect(restored.timestamp, snapshot.timestamp);
    });

    test('fromMap tolerates a bare map', () {
      final restored = GeometrySnapshot.fromMap(const {});

      expect(restored, const GeometrySnapshot.empty());

      expect(GeometrySnapshot.fromMap(const {'generation': 9}).generation, 9);
    });
  });
}
