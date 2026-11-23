import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/geometry/control/geometry_controller.dart';
import 'package:media_core/src/geometry/control/geometry_session.dart';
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

GeometryState _stateAt(int generation, {VideoGeometry? geometry}) {
  return const GeometryState.initial().updateGeometry(geometry ?? _geometry(), generation: generation);
}

void main() {
  group('GeometryController', () {
    test('a fresh controller starts from the empty state at generation zero', () {
      final controller = GeometryController();
      addTearDown(controller.dispose);

      expect(controller.current.initialized, isFalse);
      expect(controller.generation, 0);
      expect(controller.initialized, isFalse);
      expect(controller.snapshot, const GeometrySnapshot.empty());
    });

    test('a restored initial state carries its generation into the counter', () {
      // The counter must follow the restored state: starting from zero would
      // make every later update carry a generation the reducer rejects as
      // stale, and the controller would go deaf.
      final controller = GeometryController(initialState: _stateAt(9));
      addTearDown(controller.dispose);

      controller.update(_geometry(width: 640));

      expect(controller.generation, 10);
      expect(controller.current.geometry.videoSize, const VideoSize(width: 640, height: 1080));
    });

    test('update publishes a new state under a strictly newer generation', () async {
      final controller = GeometryController();
      addTearDown(controller.dispose);

      final states = <GeometryState>[];
      final subscription = controller.state.listen(states.add);
      addTearDown(subscription.cancel);

      controller.update(_geometry());
      await Future<void>.delayed(Duration.zero);

      expect(states, hasLength(2)); // the BehaviorSubject seed plus the update
      expect(states.last.initialized, isTrue);
      expect(controller.generation, 1);
    });

    test('updateVideoSize and updateRotation derive from the current geometry', () {
      final controller = GeometryController();
      addTearDown(controller.dispose);

      controller
        ..update(_geometry())
        ..updateVideoSize(const VideoSize(width: 640, height: 360));

      expect(controller.geometry.videoSize, const VideoSize(width: 640, height: 360));
      expect(controller.geometry.displaySize, const DisplaySize(width: 1280, height: 720)); // display untouched

      controller.updateRotation(VideoRotationInfo.fromDegrees(90));

      expect(controller.geometry.rotation.angle, 90);
      expect(controller.geometry.isRotated, isTrue);
    });

    test('clear empties the geometry and bumps the generation', () {
      final controller = GeometryController();
      addTearDown(controller.dispose);

      controller.update(_geometry());
      final generationBefore = controller.generation;

      controller.clear();

      expect(controller.current.initialized, isFalse);
      expect(controller.current.geometry, const VideoGeometry.empty());
      expect(controller.generation, generationBefore + 1);
    });

    test('a dispatch below the state generation is dropped as stale', () {
      final controller = GeometryController(initialState: _stateAt(10));
      addTearDown(controller.dispose);

      controller.dispatch(GeometryEvent.changed(_geometry(width: 100), 5));

      expect(controller.current.geometry.videoSize, const VideoSize(width: 1920, height: 1080)); // unchanged
      expect(controller.generation, 10);
    });

    test('restore accepts a same-or-newer state and refuses an older one', () async {
      final controller = GeometryController(initialState: _stateAt(5));
      addTearDown(controller.dispose);

      final states = <GeometryState>[];
      final subscription = controller.state.listen(states.add);
      addTearDown(subscription.cancel);

      controller.restore(_stateAt(3, geometry: _geometry(width: 100)));
      expect(controller.current.geometry.videoSize, const VideoSize(width: 1920, height: 1080)); // older refused
      expect(controller.generation, 5);

      controller.restore(_stateAt(5, geometry: _geometry(width: 200)));
      await Future<void>.delayed(Duration.zero);
      expect(controller.current.geometry.videoSize, const VideoSize(width: 200, height: 1080)); // same age accepted
      expect(controller.generation, 5);

      controller.restore(_stateAt(8, geometry: _geometry(width: 300)));
      await Future<void>.delayed(Duration.zero);
      expect(controller.current.geometry.videoSize, const VideoSize(width: 300, height: 1080));
      expect(controller.generation, 8); // the counter follows the restored state
    });

    test('nextGeneration publishes the bump so tagged callbacks stay fresh', () async {
      final controller = GeometryController(initialState: _stateAt(4));
      addTearDown(controller.dispose);

      final states = <GeometryState>[];
      final subscription = controller.state.listen(states.add);
      addTearDown(subscription.cancel);

      final generation = controller.nextGeneration();
      await Future<void>.delayed(Duration.zero);

      expect(generation, 5);
      expect(controller.current.generation, 5); // published, not just counted
      expect(states.last.generation, 5); // after the seed, only the bump was published

      // A callback tagged with the returned generation is accepted, not stale.
      controller.dispatch(GeometryEvent.changed(_geometry(width: 640), generation));
      expect(controller.current.geometry.videoSize, const VideoSize(width: 640, height: 1080));
    });

    test('the stream replays the latest state to a late subscriber', () async {
      final controller = GeometryController();
      addTearDown(controller.dispose);

      controller.update(_geometry(width: 640));
      await Future<void>.delayed(Duration.zero);

      final states = <GeometryState>[];
      final subscription = controller.state.listen(states.add);
      addTearDown(subscription.cancel);
      await Future<void>.delayed(Duration.zero);

      expect(states.single.geometry.videoSize, const VideoSize(width: 640, height: 1080)); // BehaviorSubject seed
    });

    test('a disposed controller refuses everything and is idempotent about it', () async {
      final controller = GeometryController();

      await controller.dispose();
      await controller.dispose();

      expect(() => controller.update(_geometry()), throwsStateError);
      expect(controller.clear, throwsStateError);
      expect(() => controller.dispatch(const GeometryEvent.reset(1)), throwsStateError);
      expect(() => controller.restore(_stateAt(1)), throwsStateError);
      expect(controller.nextGeneration, throwsStateError);
    });
  });

  group('GeometrySession', () {
    test('create stamps the moment and inherits the snapshot generation', () {
      final snapshot = GeometrySnapshot.fromState(_stateAt(7));

      final session = GeometrySession.create(id: 3, snapshot: snapshot);

      expect(session.id, 3);
      expect(session.generation, 7);
      expect(session.isValid, isTrue);
      expect(session.hasGeometry, isTrue);
      expect(session.createdAt, isNotNull);
      expect(session.geometry, snapshot.geometry);
    });

    test('an empty session is valid for nobody and holds no geometry', () {
      const session = GeometrySession.empty();

      expect(session.isValid, isFalse); // id 0 is the placeholder
      expect(session.hasGeometry, isFalse);
      expect(session.createdAt, isNull);
    });

    test('update swaps the snapshot and its generation, keeping identity', () {
      final session = GeometrySession.create(id: 2, snapshot: GeometrySnapshot.fromState(_stateAt(1)));
      final nextSnapshot = GeometrySnapshot.fromState(_stateAt(4, geometry: _geometry(width: 640)));

      final updated = session.update(nextSnapshot);

      expect(updated.id, 2);
      expect(updated.generation, 4);
      expect(updated.snapshot, nextSnapshot);
      expect(updated.createdAt, session.createdAt);
    });

    test('accepts reads generations, same age included', () {
      final session = GeometrySession.create(id: 1, snapshot: GeometrySnapshot.fromState(_stateAt(5)));

      expect(session.accepts(GeometrySnapshot.fromState(_stateAt(5))), isTrue);
      expect(session.accepts(GeometrySnapshot.fromState(_stateAt(6))), isTrue);
      expect(session.accepts(GeometrySnapshot.fromState(_stateAt(4))), isFalse); // stale callbacks answer no
    });

    test('next moves the generation without touching the snapshot', () {
      final snapshot = GeometrySnapshot.fromState(_stateAt(3));
      final session = GeometrySession.create(id: 1, snapshot: snapshot);

      final next = session.next();

      expect(next.generation, 4);
      expect(next.snapshot, snapshot);
      expect(next.id, 1);
    });

    test('a session round-trips through its map, and a bare map reads empty', () {
      final session = GeometrySession.create(id: 4, snapshot: GeometrySnapshot.fromState(_stateAt(6)));

      final restored = GeometrySession.fromMap(session.toMap());

      expect(restored.id, 4);
      expect(restored.generation, 6);
      expect(restored.snapshot.geometry, session.snapshot.geometry);
      expect(restored.createdAt, session.createdAt);

      final bare = GeometrySession.fromMap(const {});

      expect(bare, const GeometrySession.empty());
    });
  });
}
