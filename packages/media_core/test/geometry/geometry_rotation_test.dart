import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/geometry/value/video_orientation.dart';
import 'package:media_core/src/geometry/value/video_rotation.dart';

void main() {
  group('VideoRotationInfo', () {
    test('degrees normalize to a quarter turn, negatives included', () {
      expect(VideoRotationInfo.fromDegrees(90).angle, 90);
      expect(VideoRotationInfo.fromDegrees(450).angle, 90); // 450 is 90 past a full circle
      expect(VideoRotationInfo.fromDegrees(-90).angle, 270); // clockwise reading of a counter-clockwise turn
      expect(VideoRotationInfo.fromDegrees(-360).angle, 0);
      expect(const VideoRotationInfo.none().isNone, isTrue);
    });

    test('non-standard angles round to the nearest quarter turn', () {
      expect(VideoRotationInfo.fromDegrees(45).angle, 90);
      expect(VideoRotationInfo.fromDegrees(135).angle, 180);
      expect(VideoRotationInfo.fromDegrees(315).angle, 0); // 3.5 rounds up into a full circle
      expect(VideoRotationInfo.fromDegrees(100).angle, 90);
    });

    test('the flag getters read the normalized angle', () {
      final quarter = VideoRotationInfo.fromDegrees(90);

      expect(quarter.is90, isTrue);
      expect(quarter.isNone, isFalse);
      expect(quarter.hasRotation, isTrue);
      expect(quarter.quarterTurns, 1);
      expect(quarter.swapsAspectRatio, isTrue); // 90° trades wide for tall

      expect(VideoRotationInfo.fromDegrees(180).swapsAspectRatio, isFalse);
      expect(VideoRotationInfo.fromDegrees(270).swapsAspectRatio, isTrue);
      expect(VideoRotationInfo.fromDegrees(270).quarterTurns, 3);
    });

    test('inverse undoes the rotation and add composes them', () {
      final quarter = VideoRotationInfo.fromDegrees(90);

      expect(quarter.inverse, VideoRotationInfo.fromDegrees(270)); // the algebraic opposite turn
      expect(quarter.add(90), VideoRotationInfo.fromDegrees(180));
      expect(quarter.add(-90), const VideoRotationInfo.none());
      expect(VideoRotationInfo.fromDegrees(270).add(90), const VideoRotationInfo.none());
    });

    test('copyWith replaces the angle, normalized', () {
      expect(const VideoRotationInfo.none().copyWith(90).angle, 90);
      expect(const VideoRotationInfo.none().copyWith(450).angle, 90);
    });

    test('a rotation round-trips through its map, normalized', () {
      final rotation = VideoRotationInfo.fromDegrees(270);

      expect(VideoRotationInfo.fromMap(rotation.toMap()), rotation);
      expect(VideoRotationInfo.fromMap(const {}), const VideoRotationInfo.none());
      expect(VideoRotationInfo.fromMap(const {'angle': -90}), VideoRotationInfo.fromDegrees(270));
    });

    test('the raw constructor trusts what it is given', () {
      // Parsing entry points normalize; the const constructor is the one
      // honest way to hold an odd angle for comparison purposes.
      expect(const VideoRotationInfo(angle: 45).angle, 45);
      expect(const VideoRotationInfo(angle: 45).quarterTurns, 0); // 45 ~/ 90 truncates to zero
    });

    test('equal rotations compare equal', () {
      expect(VideoRotationInfo.fromDegrees(90), const VideoRotationInfo(angle: 90));
      expect('${VideoRotationInfo.fromDegrees(90)}', 'VideoRotationInfo(angle=90)');
    });
  });

  group('VideoOrientation', () {
    test('dimensions decide the logical orientation, nonsense reads unknown', () {
      expect(VideoOrientation.fromSize(1920, 1080), VideoOrientation.landscape);
      expect(VideoOrientation.fromSize(1080, 1920), VideoOrientation.portrait);
      expect(VideoOrientation.fromSize(500, 500), VideoOrientation.square);
      expect(VideoOrientation.fromSize(0, 100), VideoOrientation.unknown);
      expect(VideoOrientation.fromSize(-5, -10), VideoOrientation.unknown);
    });

    test('the flag getters answer one truth per orientation', () {
      expect(VideoOrientation.landscape.isLandscape, isTrue);
      expect(VideoOrientation.landscape.isUnknown, isFalse);
      expect(VideoOrientation.portrait.isPortrait, isTrue);
      expect(VideoOrientation.square.isSquare, isTrue);
      expect(VideoOrientation.unknown.isUnknown, isTrue);
    });
  });

  group('VideoOrientationInfo', () {
    test('fromSize builds metadata without rotation or mirror', () {
      final info = VideoOrientationInfo.fromSize(1920, 1080);

      expect(info.orientation, VideoOrientation.landscape);
      expect(info.rotation, 0);
      expect(info.mirrored, isFalse);
      expect(info.isLandscape, isTrue);
      expect(info.hasRotation, isFalse);
    });

    test('an unrecognized name reads unknown and a stray rotation normalizes', () {
      final info = VideoOrientationInfo.fromMap(const {'orientation': 'diagonal', 'rotation': 450, 'mirrored': true});

      expect(info.orientation, VideoOrientation.unknown);
      expect(info.isUnknown, isTrue);
      expect(info.rotation, 90);
      expect(info.mirrored, isTrue);
    });

    test('swapsAspectRatio reads the metadata rotation', () {
      expect(const VideoOrientationInfo(orientation: VideoOrientation.landscape).swapsAspectRatio, isFalse);
      expect(
        const VideoOrientationInfo(orientation: VideoOrientation.landscape, rotation: 90).swapsAspectRatio,
        isTrue,
      );
      expect(const VideoOrientationInfo(orientation: VideoOrientation.landscape, rotation: 180).hasRotation, isTrue);
    });

    test('effectiveOrientation flips landscape and portrait under a quarter turn', () {
      const landscape = VideoOrientationInfo(orientation: VideoOrientation.landscape);

      expect(landscape.effectiveOrientation, VideoOrientation.landscape);
      expect(landscape.rotate(90).effectiveOrientation, VideoOrientation.portrait);
      expect(landscape.rotate(270).effectiveOrientation, VideoOrientation.portrait);
      expect(landscape.rotate(180).effectiveOrientation, VideoOrientation.landscape);

      // Square has no side to trade.
      const square = VideoOrientationInfo(orientation: VideoOrientation.square);
      expect(square.rotate(90).effectiveOrientation, VideoOrientation.square);
    });

    test('rotate composes normalized and mirror toggles', () {
      const info = VideoOrientationInfo(orientation: VideoOrientation.landscape, rotation: 270);

      expect(info.rotate(90).rotation, 0);
      expect(info.rotate(45).rotation, 315); // composed then rounded to the nearest quarter turn
      expect(info.rotate(-270).rotation, 0);

      expect(info.mirrored, isFalse);
      expect(info.mirror().mirrored, isTrue);
      expect(info.mirror().mirror(), info);
      expect(info.mirror().rotation, info.rotation); // mirroring does not touch the turn
    });

    test('an orientation round-trips through its map', () {
      const info = VideoOrientationInfo(orientation: VideoOrientation.portrait, rotation: 90, mirrored: true);

      expect(VideoOrientationInfo.fromMap(info.toMap()), info);
      expect(VideoOrientationInfo.fromMap(const {}).orientation, VideoOrientation.unknown);
    });

    test('the unknown constant carries no facts', () {
      const info = VideoOrientationInfo.unknown();

      expect(info.orientation, VideoOrientation.unknown);
      expect(info.rotation, 0);
      expect(info.mirrored, isFalse);
      expect('${VideoOrientationInfo.fromSize(10, 20)}', contains('portrait'));
    });
  });
}
