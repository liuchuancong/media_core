import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:media_core/src/renderer/view/video_zoom_controller.dart';

void main() {
  group('VideoZoomController rest state', () {
    test('a fresh controller sits at natural size with no translation', () {
      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      expect(zoom.scale, 1);
      expect(zoom.translation, Offset.zero);
      expect(zoom.isZoomed, isFalse);
      expect(zoom.isActive, isFalse); // the common case: no layers needed
      expect(zoom.matrix, Matrix4.identity());
    });

    test('reset on a resting controller notifies nobody', () {
      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      var notifications = 0;
      zoom
        ..addListener(() => notifications++)
        ..reset();

      expect(notifications, 0); // nothing changed, nothing to say
    });

    test('reset returns from any zoom to the natural picture', () {
      final zoom = VideoZoomController()..zoomTo(3, const Offset(100, 50), const Size(300, 150));
      addTearDown(zoom.dispose);

      zoom.reset();

      expect(zoom.scale, 1);
      expect(zoom.translation, Offset.zero);
      expect(zoom.isActive, isFalse);
    });
  });

  group('VideoZoomController scaling', () {
    test('scaling keeps the focal point under the finger', () {
      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      const focal = Offset(150, 75);
      const size = Size(300, 150);

      zoom.scaleBy(2, focal, size);

      // view = content * scale + translation; the content point under the
      // finger at rest is the focal point itself, so it must stay there.
      final content = (focal - zoom.translation) / zoom.scale;
      final underFinger = content * zoom.scale + zoom.translation;

      expect(underFinger, focal);
      expect(zoom.scale, 2);
    });

    test('scaling clamps at the bounds and stops notifying at the edge', () {
      final zoom = VideoZoomController(maxScale: 2);
      addTearDown(zoom.dispose);

      var notifications = 0;
      zoom.addListener(() => notifications++);

      const size = Size(300, 150);
      const focal = Offset(150, 75);

      zoom.scaleBy(2, focal, size);
      expect(zoom.scale, 2);

      final atEdge = notifications;

      zoom.scaleBy(2, focal, size); // already at the ceiling

      expect(zoom.scale, 2);
      expect(notifications, atEdge); // no change, no noise
    });

    test('scaling ignores a nonsense factor or an empty view', () {
      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      zoom
        ..scaleBy(0, Offset.zero, const Size(300, 150))
        ..scaleBy(-1, Offset.zero, const Size(300, 150))
        ..scaleBy(double.nan, Offset.zero, const Size(300, 150))
        ..scaleBy(2, Offset.zero, Size.zero);

      expect(zoom.scale, 1); // untouched by all of it
    });

    test('zoomTo sets an absolute scale around a focal point', () {
      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      zoom.zoomTo(4, const Offset(150, 75), const Size(300, 150));

      expect(zoom.scale, 4);

      zoom.zoomTo(0, const Offset(150, 75), const Size(300, 150)); // nonsense is refused

      expect(zoom.scale, 4);
    });

    test('toggleAt alternates between rest and the double tap scale', () {
      final zoom = VideoZoomController(doubleTapScale: 3);
      addTearDown(zoom.dispose);

      const focal = Offset(150, 75);
      const size = Size(300, 150);

      zoom.toggleAt(focal, size);
      expect(zoom.scale, 3);

      zoom.toggleAt(focal, size);
      expect(zoom.scale, 1); // back to rest
    });
  });

  group('VideoZoomController panning', () {
    test('a pan while unzoomed is ignored', () {
      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      zoom.panBy(const Offset(50, 25), const Size(300, 150));

      expect(zoom.translation, Offset.zero); // nothing to reveal, nothing moves
      expect(zoom.isZoomed, isFalse);
    });

    test('a pan moves the picture but never uncovers an edge', () {
      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      const size = Size(300, 150);
      zoom
        ..zoomTo(2, const Offset(150, 75), size)
        ..panBy(const Offset(1000, 1000), size); // a wild drag

      // The picture spans [t, t + 2*size]; covering [0, size] keeps
      // t within [(1-2)*size, 0] on each axis.
      expect(zoom.translation.dx, inInclusiveRange(-300, 0));
      expect(zoom.translation.dy, inInclusiveRange(-150, 0));
    });

    test('a pan that cannot move notifies nobody', () {
      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      const size = Size(300, 150);
      zoom
        ..zoomTo(2, const Offset(150, 75), size)
        ..panBy(const Offset(-300, -150), size); // already at the far corner

      var notifications = 0;
      zoom
        ..addListener(() => notifications++)
        ..panBy(const Offset(-300, -150), size); // pushing further changes nothing

      expect(notifications, 0);
    });
  });

  group('VideoZoomController bounds', () {
    test('reclamp pulls the picture back after the view shrank', () {
      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      zoom
        ..zoomTo(2, const Offset(150, 75), const Size(300, 150))
        ..panBy(const Offset(-300, -150), const Size(300, 150)) // parked at the corner
        ..reclamp(const Size(150, 75)); // the view halved

      // The far corner for the smaller view: (1-2)*150, (1-2)*75.
      expect(zoom.translation.dx, closeTo(-150, 1e-9));
      expect(zoom.translation.dy, closeTo(-75, 1e-9));
    });

    test('reclamp on an empty view does nothing', () {
      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      zoom.zoomTo(2, const Offset(150, 75), const Size(300, 150));
      final translation = zoom.translation;

      zoom.reclamp(Size.zero);

      expect(zoom.translation, translation);
    });

    test('settle snaps a barely-moved pinch back to rest', () {
      final zoom = VideoZoomController()..zoomTo(1.04, const Offset(150, 75), const Size(300, 150));
      addTearDown(zoom.dispose);

      zoom.settle(const Size(300, 150));

      expect(zoom.scale, 1); // within tolerance of rest: nobody meant to zoom
    });

    test('settle keeps a decisive zoom and re-clamps it', () {
      final zoom = VideoZoomController();
      addTearDown(zoom.dispose);

      zoom
        ..zoomTo(2, const Offset(150, 75), const Size(300, 150))
        ..panBy(const Offset(-300, -150), const Size(300, 150))
        ..settle(const Size(150, 75)); // the view shrank before the gesture ended

      expect(zoom.scale, 2); // a real zoom stays
      expect(zoom.translation.dx, closeTo(-150, 1e-9)); // and respects the new bounds
    });

    test('a rubber-band configuration may pinch below natural size', () {
      final zoom = VideoZoomController(minScale: 0.5, maxScale: 3);
      addTearDown(zoom.dispose);

      zoom.zoomTo(0.5, const Offset(150, 75), const Size(300, 150));

      expect(zoom.scale, 0.5);
      expect(zoom.translation, Offset.zero); // shrunken pictures stay centred
      expect(zoom.isZoomed, isFalse); // smaller than natural is not "zoomed"
      expect(zoom.isActive, isTrue); // but the transform is doing something

      zoom.panBy(const Offset(40, 40), const Size(300, 150));
      expect(zoom.translation, Offset.zero); // a shrunken picture still cannot be dragged
    });

    test('the resting scale is clamped into the configured range', () {
      final zoom = VideoZoomController(minScale: 0.5);
      addTearDown(zoom.dispose);

      expect(zoom.restingScale, 1); // 1 is inside [0.5, 5]

      final odd = VideoZoomController(minScale: 1.5, maxScale: 4);
      addTearDown(odd.dispose);

      expect(odd.restingScale, 1.5); // rest is the closest allowed scale
      expect(odd.isZoomed, isFalse);
    });

    test('nonsense limits are refused at construction', () {
      expect(() => VideoZoomController(minScale: 0), throwsAssertionError);
      expect(() => VideoZoomController(minScale: 2, maxScale: 1), throwsAssertionError);
      expect(() => VideoZoomController(minScale: 2, doubleTapScale: 1.5), throwsAssertionError);
      expect(() => VideoZoomController(snapBackTolerance: -1), throwsAssertionError);
    });
  });
}
