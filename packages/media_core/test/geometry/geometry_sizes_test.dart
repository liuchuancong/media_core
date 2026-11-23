import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/geometry/value/display_size.dart';
import 'package:media_core/src/geometry/value/video_size.dart';

void main() {
  group('VideoSize', () {
    test('a size reports validity, edges and pixel count', () {
      const size = VideoSize(width: 1920, height: 1080);

      expect(size.isValid, isTrue);
      expect(size.isEmpty, isFalse);
      expect(size.maxDimension, 1920);
      expect(size.minDimension, 1080);
      expect(size.pixels, 1920 * 1080);

      expect(const VideoSize.zero().isValid, isFalse);
      expect(const VideoSize.zero().isEmpty, isTrue);
    });

    test('the aspect ratio answers zero for an invalid size', () {
      expect(const VideoSize.zero().aspectRatio, 0);
      expect(const VideoSize(width: 1920, height: 1080).aspectRatio, closeTo(16 / 9, 1e-9));
    });

    test('an invalid size answers nothing about its orientation', () {
      // Negative dimensions are nonsense metadata; only a valid size is
      // taller or wider than itself.
      const nonsense = VideoSize(width: -10, height: -5);

      expect(nonsense.isPortrait, isFalse);
      expect(nonsense.isLandscape, isFalse);
      expect(nonsense.isSquare, isFalse);

      expect(const VideoSize(width: 1080, height: 1920).isPortrait, isTrue);
      expect(const VideoSize(width: 1920, height: 1080).isLandscape, isTrue);
      expect(const VideoSize(width: 500, height: 500).isSquare, isTrue);
    });

    test('scaleTo takes the smaller factor so the source fits inside', () {
      const source = VideoSize(width: 1920, height: 1080);

      expect(source.scaleTo(const VideoSize(width: 960, height: 960)), closeTo(0.5, 1e-9)); // width binds
      expect(source.scaleTo(const VideoSize(width: 400, height: 400)), closeTo(400 / 1920, 1e-9)); // width binds again
      expect(source.scaleTo(const VideoSize.zero()), 0); // a nonsense target scales nothing
    });

    test('scale builds a rounded size and refuses nonsense factors', () {
      const source = VideoSize(width: 1920, height: 1080);

      final half = source.scale(0.5);

      expect(half.width, 960);
      expect(half.height, 540);

      expect(source.scale(0), const VideoSize.zero());
      expect(source.scale(-1), const VideoSize.zero());
      expect(const VideoSize.zero().scale(2), const VideoSize.zero());
    });

    test('fitWidth and fitHeight keep the ratio, or give up on an invalid source', () {
      const source = VideoSize(width: 1920, height: 1080);

      expect(source.fitWidth(640), const VideoSize(width: 640, height: 360));
      expect(source.fitHeight(360), const VideoSize(width: 640, height: 360));

      expect(source.fitWidth(0), const VideoSize.zero());
      expect(const VideoSize.zero().fitHeight(360), const VideoSize.zero());
    });

    test('transpose swaps the edges', () {
      expect(const VideoSize(width: 1920, height: 1080).transpose(), const VideoSize(width: 1080, height: 1920));
    });

    test('a size round-trips through its map', () {
      const size = VideoSize(width: 640, height: 360);

      final restored = VideoSize.fromMap(size.toMap());

      expect(restored, size);

      expect(VideoSize.fromMap(const {}), const VideoSize.zero()); // missing fields read empty
    });

    test('equal sizes compare equal', () {
      expect(const VideoSize(width: 10, height: 20), const VideoSize(width: 10, height: 20));
      expect(const VideoSize(width: 10, height: 20) == const VideoSize(width: 20, height: 10), isFalse);
      expect('${const VideoSize(width: 10, height: 20)}', '10x20');
    });
  });

  group('DisplaySize', () {
    test('a display size reports validity, edges and area', () {
      const size = DisplaySize(width: 800, height: 600);

      expect(size.isValid, isTrue);
      expect(size.isEmpty, isFalse);
      expect(size.area, closeTo(480000, 1e-9));
      expect(size.maxDimension, 800);
      expect(size.minDimension, 600);

      expect(const DisplaySize.zero().isValid, isFalse);
    });

    test('the aspect ratio answers zero for an invalid display', () {
      expect(const DisplaySize.zero().aspectRatio, 0);
      expect(const DisplaySize(width: 800, height: 600).aspectRatio, closeTo(4 / 3, 1e-9));
    });

    test('an invalid display answers nothing about its orientation', () {
      const nonsense = DisplaySize(width: -5, height: -10);

      expect(nonsense.isPortrait, isFalse);
      expect(nonsense.isLandscape, isFalse);
      expect(nonsense.isSquare, isFalse);

      expect(const DisplaySize(width: 300, height: 600).isPortrait, isTrue);
      expect(const DisplaySize(width: 600, height: 300).isLandscape, isTrue);
      expect(const DisplaySize(width: 300, height: 300).isSquare, isTrue);
    });

    test('fitInside takes the smaller factor and cover the larger one', () {
      const source = DisplaySize(width: 100, height: 50);

      final inside = source.fitInside(const DisplaySize(width: 50, height: 50));

      expect(inside.width, closeTo(50, 1e-9)); // width bound: 0.5
      expect(inside.height, closeTo(25, 1e-9)); // ratio kept

      final covered = source.cover(const DisplaySize(width: 200, height: 80));

      expect(covered.width, closeTo(200, 1e-9)); // cover takes the larger factor (2.0) so nothing shows through
      expect(covered.height, closeTo(100, 1e-9)); // the source overflows the container, ratio kept

      expect(source.fitInside(const DisplaySize.zero()), const DisplaySize.zero());
      expect(source.cover(const DisplaySize.zero()), const DisplaySize.zero());
    });

    test('scale builds a proportioned display and refuses nonsense factors', () {
      const source = DisplaySize(width: 100, height: 50);

      final doubled = source.scale(2);

      expect(doubled.width, 200);
      expect(doubled.height, 100);

      expect(source.scale(0), const DisplaySize.zero());
      expect(const DisplaySize.zero().scale(2), const DisplaySize.zero());
    });

    test('round snaps both edges to whole pixels', () {
      const size = DisplaySize(width: 100.4, height: 50.6);

      final rounded = size.round();

      expect(rounded.width, 100);
      expect(rounded.height, 51);
    });

    test('a display size round-trips through its map, integers included', () {
      const size = DisplaySize(width: 800, height: 600);

      expect(DisplaySize.fromMap(size.toMap()), size);
      expect(DisplaySize.fromMap(const {'width': 800, 'height': 600}), size); // ints are honest doubles

      expect(DisplaySize.fromMap(const {}), const DisplaySize.zero());
    });

    test('equal displays compare equal', () {
      expect(const DisplaySize(width: 10, height: 20), const DisplaySize(width: 10, height: 20));
      expect('${const DisplaySize(width: 10.5, height: 20)}', '10.5x20.0');
    });
  });
}
