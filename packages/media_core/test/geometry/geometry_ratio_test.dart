import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/geometry/value/aspect_ratio.dart';
import 'package:media_core/src/geometry/value/pixel_ratio.dart';
import 'package:media_core/src/geometry/value/video_size.dart';

void main() {
  group('AspectRatioValue', () {
    test('dimensions build a ratio, nonsense dimensions build zero', () {
      expect(AspectRatioValue.fromDimensions(1920, 1080).value, closeTo(16 / 9, 1e-9));
      expect(AspectRatioValue.fromSize(const VideoSize(width: 1080, height: 1920)).value, closeTo(9 / 16, 1e-9));

      expect(AspectRatioValue.fromDimensions(0, 100), const AspectRatioValue.zero());
      expect(AspectRatioValue.fromDimensions(100, -1), const AspectRatioValue.zero());
    });

    test('validity separates a usable ratio from zero and NaN', () {
      expect(AspectRatioValue.landscape16x9.isValid, isTrue);
      expect(const AspectRatioValue.zero().isEmpty, isTrue);
      expect(const AspectRatioValue(double.nan).isValid, isFalse);
      expect(const AspectRatioValue(double.infinity).isValid, isFalse);
    });

    test('normalized swaps an unusable ratio for 16:9', () {
      expect(const AspectRatioValue.zero().normalized, AspectRatioValue.landscape16x9.value);
      expect(AspectRatioValue.portrait9x16.normalized, closeTo(9 / 16, 1e-9)); // a good ratio passes through
    });

    test('the shape readers read the ratio against 1', () {
      const wide = AspectRatioValue.landscape16x9;
      const tall = AspectRatioValue.portrait9x16;
      const even = AspectRatioValue.square;

      expect(wide.isLandscape, isTrue);
      expect(wide.isPortrait, isFalse);
      expect(tall.isPortrait, isTrue);
      expect(tall.isVertical, isTrue);
      expect(even.isSquare, isTrue);
      expect(const AspectRatioValue(2.5).isUltraWide, isTrue);
      expect(const AspectRatioValue(1.5).isUltraWide, isFalse);

      expect(const AspectRatioValue.zero().isLandscape, isFalse); // nothing valid, nothing claimed
    });

    test('inverting flips the ratio and zero stays zero', () {
      expect(AspectRatioValue.landscape16x9.inverted.value, closeTo(9 / 16, 1e-9));
      expect(const AspectRatioValue.zero().inverted, const AspectRatioValue.zero());
    });

    test('clamp keeps the ratio inside the range, or answers zero for an unusable one', () {
      expect(const AspectRatioValue(10).clamp().value, 3.0);
      expect(const AspectRatioValue(0.1).clamp().value, 0.5);
      expect(const AspectRatioValue(1.5).clamp().value, 1.5); // inside, untouched
      expect(const AspectRatioValue(4).clamp(min: 1, max: 5).value, 4); // custom range respected

      expect(const AspectRatioValue.zero().clamp(), const AspectRatioValue.zero());
      expect(
        const AspectRatioValue(2).clamp(min: 5, max: 1),
        const AspectRatioValue(2),
      ); // a nonsense range changes nothing
    });

    test('width and height derive from the ratio, nonsense answers zero', () {
      const ratio = AspectRatioValue.landscape16x9;

      expect(ratio.widthForHeight(90), closeTo(160, 1e-9));
      expect(ratio.heightForWidth(160), closeTo(90, 1e-9));

      expect(ratio.widthForHeight(0), 0);
      expect(const AspectRatioValue.zero().heightForWidth(160), 0);
    });

    test('a ratio round-trips through its map, missing values reading zero', () {
      expect(AspectRatioValue.fromMap(const AspectRatioValue(1.5).toMap()).value, 1.5);
      expect(AspectRatioValue.fromMap(const {}), const AspectRatioValue.zero());
    });

    test('the standard constants carry their shapes', () {
      expect(AspectRatioValue.landscape16x9.isLandscape, isTrue);
      expect(AspectRatioValue.portrait9x16.isPortrait, isTrue);
      expect(AspectRatioValue.square.isSquare, isTrue);
    });
  });

  group('PixelRatioValue', () {
    test('a device ratio is sanitized at the door', () {
      expect(PixelRatioValue.fromDevicePixelRatio(2.5).value, 2.5);
      expect(PixelRatioValue.fromDevicePixelRatio(0), const PixelRatioValue.one());
      expect(PixelRatioValue.fromDevicePixelRatio(-1), const PixelRatioValue.one());
      expect(PixelRatioValue.fromDevicePixelRatio(double.nan), const PixelRatioValue.one());
    });

    test('validity, density flags and the constants agree', () {
      expect(const PixelRatioValue(2).isValid, isTrue);
      expect(const PixelRatioValue(0).isValid, isFalse);
      expect(const PixelRatioValue(double.nan).isValid, isFalse);

      expect(const PixelRatioValue(3).isHighDensity, isTrue);
      expect(const PixelRatioValue(3).isRetina, isTrue);
      expect(const PixelRatioValue(1.5).isHighDensity, isTrue);
      expect(const PixelRatioValue(1.5).isRetina, isFalse);
      expect(const PixelRatioValue.one().isHighDensity, isFalse);
    });

    test('physical and logical conversions divide the work', () {
      const retina = PixelRatioValue(2);

      expect(retina.toPhysical(10), 20);
      expect(retina.toLogical(20), 10);

      expect(retina.toPhysical(0), 0);
      expect(retina.toLogical(-1), 0);
      expect(const PixelRatioValue.zero().toPhysical(10), 0);
    });

    test('scale passes pixels through untouched when the ratio is unusable', () {
      expect(const PixelRatioValue(2).scale(5), 10);
      expect(const PixelRatioValue.zero().scale(5), 5); // no ratio, no opinion
    });

    test('round trims decimals', () {
      expect(const PixelRatioValue(2.7777).round().value, 2.78);
      expect(const PixelRatioValue(2.7777).round(3).value, 2.778);
      expect(const PixelRatioValue(2.5).round(0).value, 3.0); // whole density
    });

    test('a ratio round-trips through its map, defaulting to one', () {
      expect(PixelRatioValue.fromMap(const PixelRatioValue(2.5).toMap()).value, 2.5);
      expect(PixelRatioValue.fromMap(const {}), const PixelRatioValue.one());
    });

    test('copyWith replaces the value', () {
      expect(const PixelRatioValue(1).copyWith(3).value, 3);
    });
  });
}
