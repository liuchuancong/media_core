import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_core/src/renderer/surface/player_renderer.dart';
import 'package:media_core/src/renderer/surface/player_surface.dart';
import 'package:media_core/src/renderer/view/player_overlay.dart';
import 'package:media_core/src/renderer/view/player_view.dart';

Widget _box(Color color) => SizedBox(width: 200, height: 100, child: ColoredBox(color: color));

void main() {
  group('PlayerSurface', () {
    testWidgets('the surface paints its background and hosts the video widget', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PlayerSurface(child: _box(Colors.red))),
        ),
      );

      expect(find.byType(FittedBox), findsOneWidget);
      expect(
        find.byWidgetPredicate((widget) => widget is ColoredBox && widget.color == const Color(0xFF000000)),
        findsOneWidget,
      ); // the default black behind the frames
    });

    testWidgets('a background color replaces the default black', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerSurface(backgroundColor: Colors.green, child: _box(Colors.red)),
          ),
        ),
      );

      expect(find.byWidgetPredicate((widget) => widget is ColoredBox && widget.color == Colors.green), findsOneWidget);
    });

    testWidgets('mirroring wraps the content in a flip transform', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PlayerSurface(mirror: true, child: _box(Colors.red))),
        ),
      );

      final transform = tester.widget<Transform>(
        find.descendant(of: find.byType(PlayerSurface), matching: find.byType(Transform)),
      );

      expect(transform.transform.storage[0], -1); // x axis flipped
      expect(transform.transform.storage[5], 1); // y axis untouched
    });

    testWidgets('an unmirrored surface installs no transform', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PlayerSurface(child: _box(Colors.red))),
        ),
      );

      expect(find.descendant(of: find.byType(PlayerSurface), matching: find.byType(Transform)), findsNothing);
    });
  });

  group('PlayerRenderer composition', () {
    testWidgets('the renderer stacks the overlay above the surface', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerRenderer(overlay: const Text('controls'), child: _box(Colors.red)),
          ),
        ),
      );

      expect(find.text('controls'), findsOneWidget);
      expect(find.byType(PlayerSurface), findsOneWidget);
      expect(find.byType(PlayerOverlay), findsNothing); // handed over as-is, not re-wrapped

      // The overlay is the surface's sibling, on top in the stack order.
      final stack = tester.widget<Stack>(
        find.descendant(of: find.byType(PlayerRenderer), matching: find.byType(Stack)),
      );
      expect(stack.children.length, 2);
      expect(stack.children.last, isA<Text>());
    });

    testWidgets('an overlay-less renderer builds no overlay layer', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PlayerRenderer(child: _box(Colors.red))),
        ),
      );

      expect(find.byType(PlayerOverlay), findsNothing); // nothing wrapped what was not asked for
    });

    testWidgets('an ignorePointer overlay lets touches reach the surface', (tester) async {
      var surfaceTaps = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerRenderer(
              overlay: const PlayerOverlay(ignorePointer: true, child: SizedBox.expand()),
              child: GestureDetector(onTap: () => surfaceTaps++, child: _box(Colors.red)),
            ),
          ),
        ),
      );

      await tester.tap(find.byType(GestureDetector));
      await tester.pump();

      expect(surfaceTaps, 1); // the danmaku layer did not steal the touch
    });
  });

  group('PlayerView', () {
    testWidgets('the view delegates to a plain surface', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PlayerView(child: _box(Colors.red))),
        ),
      );

      expect(find.byType(PlayerSurface), findsOneWidget);
      expect(find.byType(FittedBox), findsOneWidget);
    });
  });
}
