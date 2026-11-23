import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/geometry/value/aspect_ratio.dart';
import 'package:media_core/src/geometry/value/display_size.dart';
import 'package:media_core/src/geometry/value/pixel_ratio.dart';
import 'package:media_core/src/geometry/value/video_geometry.dart';
import 'package:media_core/src/geometry/value/video_orientation.dart';
import 'package:media_core/src/geometry/value/video_rotation.dart';
import 'package:media_core/src/geometry/value/video_size.dart';

void main() {
  final phone = VideoRotationInfo.fromDegrees(90); // a portrait recording of a landscape sensor grid

  VideoGeometry derived({VideoSize size = const VideoSize(width: 1920, height: 1080), VideoRotationInfo? rotation}) {
    return VideoGeometry.derived(
      videoSize: size,
      displaySize: const DisplaySize(width: 1280, height: 720),
      rotation: rotation ?? const VideoRotationInfo.none(),
      pixelRatio: const PixelRatioValue(2),
    );
  }

  group('VideoGeometry derived facts', () {
    test('a rotated grid describes its displayed shape, not its raw pixels', () {
      final landscape = derived();
      final rotated = derived(rotation: phone); // 1920x1080 grid, turned on its side

      expect(rotated.effectiveWidth, 1080);
      expect(rotated.effectiveHeight, 1920);
      expect(rotated.effectiveAspectRatio, closeTo(1080 / 1920, 1e-9));
      expect(rotated.displayOrientation, VideoOrientation.portrait);
      expect(rotated.isPortrait, isTrue);
      expect(rotated.isRotated, isTrue);

      // The unrotated geometry keeps its landscape reading.
      expect(landscape.effectiveAspectRatio, closeTo(16 / 9, 1e-9));
      expect(landscape.isLandscape, isTrue);
    });

    test('half turns swap nothing', () {
      final flipped = derived(rotation: VideoRotationInfo.fromDegrees(180));

      expect(flipped.effectiveWidth, 1920);
      expect(flipped.effectiveAspectRatio, closeTo(16 / 9, 1e-9));
      expect(flipped.isRotated, isFalse);
    });

    test('an empty geometry renders nothing yet', () {
      const empty = VideoGeometry.empty();

      expect(empty.hasVideo, isFalse);
      expect(empty.hasDisplay, isFalse);
      expect(empty.canRender, isFalse);
      expect(empty.orientation.orientation, VideoOrientation.unknown);
    });

    test('a full geometry can render', () {
      expect(derived().canRender, isTrue);
    });

    test('mirroring is reported from the orientation metadata', () {
      final plain = derived();
      const mirrored = VideoGeometry(
        videoSize: VideoSize(width: 1920, height: 1080),
        displaySize: DisplaySize(width: 1280, height: 720),
        aspectRatio: AspectRatioValue.landscape16x9,
        orientation: VideoOrientationInfo(orientation: VideoOrientation.landscape, mirrored: true),
        rotation: VideoRotationInfo.none(),
        pixelRatio: PixelRatioValue(2),
      );

      expect(mirrored.isMirrored, isTrue);
      expect(plain.isMirrored, isFalse);
    });

    test('copying with a new size or rotation keeps the mirror metadata', () {
      const mirrored = VideoGeometry(
        videoSize: VideoSize(width: 1920, height: 1080),
        displaySize: DisplaySize(width: 1280, height: 720),
        aspectRatio: AspectRatioValue.landscape16x9,
        orientation: VideoOrientationInfo(orientation: VideoOrientation.landscape, mirrored: true),
        rotation: VideoRotationInfo.none(),
        pixelRatio: PixelRatioValue(2),
      );

      expect(mirrored.copyWithVideoSize(const VideoSize(width: 640, height: 360)).isMirrored, isTrue);
      expect(mirrored.copyWithDisplaySize(const DisplaySize(width: 320, height: 180)).isMirrored, isTrue);
      expect(mirrored.copyWithRotation(phone).isMirrored, isTrue);
      expect(mirrored.copyWith(pixelRatio: const PixelRatioValue(3)).isMirrored, isTrue);
    });

    test('a size copy recomputes the derived shape', () {
      final rotated = derived(rotation: phone);

      final portraitSource = rotated.copyWithVideoSize(const VideoSize(width: 1080, height: 1920));

      // A portrait grid turned 90° displays landscape again.
      expect(portraitSource.effectiveAspectRatio, closeTo(16 / 9, 1e-9));
      expect(portraitSource.isLandscape, isTrue);
    });

    test('the pixel ratio swaps without touching the derived facts', () {
      final geometry = derived();

      final denser = geometry.copyWithPixelRatio(const PixelRatioValue(3));

      expect(denser.pixelRatio.value, 3);
      expect(denser.aspectRatio, geometry.aspectRatio); // density does not reshape the frame
      expect(denser.orientation, geometry.orientation);
    });

    test('an unusable video size derives an unusable ratio and zero height reads zero', () {
      final emptyish = derived(size: const VideoSize.zero());

      expect(emptyish.hasVideo, isFalse);
      expect(emptyish.canRender, isFalse);
      expect(emptyish.aspectRatio.isValid, isFalse);
      expect(emptyish.effectiveAspectRatio, 0);
    });

    test('geometry round-trips through its map', () {
      final geometry = derived(rotation: phone);

      final restored = VideoGeometry.fromMap(geometry.toMap());

      expect(restored, geometry);
    });

    test('fromMap reads integer scalars like a hand-written map carries them', () {
      final map = derived().toMap()
        ..['aspectRatio'] =
            1 // an int, not the 1.0 a JSON round-trip would produce
        ..['pixelRatio'] = 2;

      final restored = VideoGeometry.fromMap(map);

      expect(restored.aspectRatio.value, 1);
      expect(restored.pixelRatio.value, 2);
    });

    test('fromMap of an empty map falls back to empty geometry', () {
      final restored = VideoGeometry.fromMap(const <String, dynamic>{
        'videoSize': <String, dynamic>{},
        'displaySize': <String, dynamic>{},
        'orientation': <String, dynamic>{},
        'rotation': <String, dynamic>{},
      });

      expect(restored.aspectRatio, const AspectRatioValue.zero());
      expect(restored.pixelRatio, const PixelRatioValue.one());
      expect(restored.rotation, const VideoRotationInfo.none());
    });
  });
}
