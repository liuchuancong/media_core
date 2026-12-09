import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/models/screenshot/library.dart';
import 'package:media_core/src/screenshot/player_screenshot.dart';
import 'package:media_core/src/screenshot/screenshot_config.dart';
import 'package:media_core/src/screenshot/screenshot_format.dart';
import 'package:media_core/src/screenshot/screenshot_manager.dart';
import 'package:media_core/src/screenshot/screenshot_options.dart';
import 'package:media_core/src/screenshot/screenshot_surface.dart';

Uint8List _bytes(List<int> values) => Uint8List.fromList(values);

ScreenshotContext _context({
  required Future<Uint8List?> Function(ScreenshotRequest request) engine,
  bool engineAvailable = true,
}) {
  return ScreenshotContext(
    playerId: PlayerId('p1'),
    captureFromEngine: engine,
    engineCaptureAvailable: () => engineAvailable,
    frameWidth: () => 1920,
    frameHeight: () => 1080,
    position: () => const Duration(seconds: 42),
  );
}

/// Pumps one red and one blue video box, each wrapped in its own boundary.
Future<(ScreenshotSurface, ScreenshotSurface)> _pumpSurfaces(WidgetTester tester) async {
  final redKey = GlobalKey();
  final blueKey = GlobalKey();

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            RepaintBoundary(
              key: redKey,
              child: const SizedBox(width: 40, height: 30, child: ColoredBox(color: Colors.red)),
            ),
            RepaintBoundary(
              key: blueKey,
              child: const SizedBox(width: 40, height: 30, child: ColoredBox(color: Colors.blue)),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();

  return (ScreenshotSurface(boundaryKey: redKey), ScreenshotSurface(boundaryKey: blueKey));
}

void main() {
  group('ScreenshotManager engine route', () {
    test('a successful engine capture lands in history with its facts', () async {
      final manager = ScreenshotManager(context: _context(engine: (request) async => _bytes([1, 2, 3])));
      final events = <PlayerScreenshot>[];
      final subscription = manager.captures.listen(events.add);
      addTearDown(subscription.cancel);
      addTearDown(manager.dispose);

      final shot = await manager.capture(options: const ScreenshotOptions(route: ScreenshotRoute.engine));

      expect(shot, isNotNull);
      expect(shot!.bytes, _bytes([1, 2, 3]));
      expect(shot.format, ScreenshotFormat.png);
      expect(shot.source, ScreenshotSource.engine);
      expect(shot.width, 1920);
      expect(shot.height, 1080);
      expect(shot.position, const Duration(seconds: 42));
      expect(shot.hasSize, isTrue);
      expect(manager.recent, hasLength(1));
      expect(manager.latest, same(shot));
      await Future<void>.delayed(Duration.zero);
      expect(events, hasLength(1));
    });

    test('a requested jpeg keeps its format when the engine encodes it', () async {
      final manager = ScreenshotManager(context: _context(engine: (request) async => _bytes([9])));

      final shot = await manager.capture(
        options: const ScreenshotOptions(route: ScreenshotRoute.engine, format: ScreenshotFormat.jpeg),
      );

      expect(shot!.format, ScreenshotFormat.jpeg);
      expect(shot.requestedFormat, isNull); // the request was honoured exactly
      expect(shot.honoursRequestedFormat, isTrue);
    });

    test('a capture that outlives its timeout is reported unavailable', () async {
      final gate = Completer<Uint8List?>();
      final manager = ScreenshotManager(context: _context(engine: (request) => gate.future));
      addTearDown(manager.dispose);

      final shot = await manager.capture(
        options: const ScreenshotOptions(route: ScreenshotRoute.engine, timeout: Duration(milliseconds: 10)),
      );

      expect(shot, isNull); // the wedged decoder did not hang the user action

      gate.complete(_bytes([1])); // the late answer is simply dropped
    });

    test('the history keeps the newest captures within its limit', () async {
      final manager = ScreenshotManager(
        context: _context(engine: (request) async => _bytes([1])),
        config: const ScreenshotConfig(historyLimit: 2),
      );

      for (var i = 0; i < 3; i++) {
        await manager.capture(options: const ScreenshotOptions(route: ScreenshotRoute.engine));
      }

      expect(manager.recent, hasLength(2)); // newest first
      expect(manager.latest!.bytes, _bytes([1])); // byte content identical, newest wins
    });

    test('a zero history limit still announces captures', () async {
      final manager = ScreenshotManager(
        context: _context(engine: (request) async => _bytes([1])),
        config: const ScreenshotConfig(historyLimit: 0),
      );
      final events = <PlayerScreenshot>[];
      final subscription = manager.captures.listen(events.add);
      addTearDown(subscription.cancel);
      addTearDown(manager.dispose);

      final shot = await manager.capture(options: const ScreenshotOptions(route: ScreenshotRoute.engine));
      await Future<void>.delayed(Duration.zero);

      expect(shot, isNotNull); // the capture itself worked
      expect(manager.recent, isEmpty); // but nothing was remembered
      expect(events, hasLength(1)); // the announcement still went out
    });

    test('clearHistory empties the kept captures', () async {
      final manager = ScreenshotManager(context: _context(engine: (request) async => _bytes([1])));

      await manager.capture(options: const ScreenshotOptions(route: ScreenshotRoute.engine));
      expect(manager.recent, hasLength(1));

      manager.clearHistory();

      expect(manager.recent, isEmpty);
      await manager.dispose();
    });

    test('dispose refuses captures and ignores late surfaces', () async {
      final manager = ScreenshotManager(context: _context(engine: (request) async => _bytes([1])));

      await manager.dispose();
      await manager.dispose();

      expect(manager.isDisposed, isTrue);
      expect(await manager.capture(), isNull);
      manager.attachSurface(ScreenshotSurface(boundaryKey: GlobalKey()));
      expect(manager.hasSurface, isFalse); // the late surface was ignored
      expect(manager.recent, isEmpty); // and the kept bytes were released
    });
  });

  group('ScreenshotManager surface route', () {
    testWidgets('the surface serves when the engine cannot, and says the format changed', (tester) async {
      final manager = ScreenshotManager(context: _context(engine: (request) async => null, engineAvailable: false));
      addTearDown(manager.dispose);
      final (red, _) = await _pumpSurfaces(tester);
      manager.attachSurface(red);

      PlayerScreenshot? shot;
      await tester.runAsync(() async {
        shot = await manager.capture(options: const ScreenshotOptions(format: ScreenshotFormat.jpeg));
      });

      expect(shot, isNotNull);
      expect(shot!.source, ScreenshotSource.surface);
      expect(shot!.format, ScreenshotFormat.png); // a surface can only encode PNG
      expect(shot!.requestedFormat, ScreenshotFormat.jpeg);
      expect(shot!.honoursRequestedFormat, isFalse);
      expect(shot!.hasSize, isTrue); // the widget's size, not the stream's
    });

    testWidgets('a throwing engine falls through to the surface', (tester) async {
      final manager = ScreenshotManager(
        context: _context(engine: (request) async => throw StateError('no capture on this platform')),
      );
      addTearDown(manager.dispose);
      final (red, _) = await _pumpSurfaces(tester);
      manager.attachSurface(red);

      PlayerScreenshot? shot;
      await tester.runAsync(() async {
        shot = await manager.capture();
      });

      expect(shot, isNotNull);
      expect(shot!.source, ScreenshotSource.surface);
    });

    testWidgets('a strict engine route never reads the surface', (tester) async {
      final manager = ScreenshotManager(context: _context(engine: (request) async => null, engineAvailable: false));
      addTearDown(manager.dispose);
      final (red, _) = await _pumpSurfaces(tester);
      manager.attachSurface(red);

      final shot = await manager.capture(options: const ScreenshotOptions(route: ScreenshotRoute.engine));

      expect(shot, isNull); // the surface was not consulted
    });

    testWidgets('a detached surface answers nothing instead of throwing', (tester) async {
      final manager = ScreenshotManager(context: _context(engine: (request) async => null, engineAvailable: false));
      addTearDown(manager.dispose);
      manager.attachSurface(ScreenshotSurface(boundaryKey: GlobalKey())); // no widget behind it

      final shot = await manager.capture(options: const ScreenshotOptions(route: ScreenshotRoute.surface));

      expect(shot, isNull);
    });

    testWidgets('the newest attached surface is tried first', (tester) async {
      final manager = ScreenshotManager(context: _context(engine: (request) async => null, engineAvailable: false));
      addTearDown(manager.dispose);
      final (red, blue) = await _pumpSurfaces(tester);
      manager
        ..attachSurface(red)
        ..attachSurface(blue); // a host moved the video to the blue box

      PlayerScreenshot? shot;
      Uint8List? blueBytes;
      Uint8List? redBytes;
      await tester.runAsync(() async {
        shot = await manager.capture(options: const ScreenshotOptions(route: ScreenshotRoute.surface));
        blueBytes = await blue.capturePng();
        redBytes = await red.capturePng();
      });

      expect(shot!.bytes, blueBytes); // the freshly attached surface leads
      expect(shot!.bytes, isNot(redBytes));

      manager.detachSurface(blue);
      PlayerScreenshot? fallback;
      await tester.runAsync(() async {
        fallback = await manager.capture(options: const ScreenshotOptions(route: ScreenshotRoute.surface));
      });

      expect(fallback!.bytes, redBytes); // the old one still backs it up
    });

    testWidgets('a disabled surface fallback binds the explicit surface route too', (tester) async {
      final manager = ScreenshotManager(
        context: _context(engine: (request) async => null, engineAvailable: false),
        config: const ScreenshotConfig(surfaceFallback: false), // protected video path
      );
      addTearDown(manager.dispose);
      final (red, _) = await _pumpSurfaces(tester);
      manager.attachSurface(red);

      final explicit = await manager.capture(options: const ScreenshotOptions(route: ScreenshotRoute.surface));
      final auto = await manager.capture();

      // The host policy promises "unavailable" over quietly reading the screen;
      // an explicit route must not be a loophole.
      expect(explicit, isNull);
      expect(auto, isNull);
      expect(manager.canCapture, isFalse);
    });

    testWidgets('a disabled surface fallback keeps the engine route working', (tester) async {
      final manager = ScreenshotManager(
        context: _context(engine: (request) async => _bytes([3])),
        config: const ScreenshotConfig(surfaceFallback: false),
      );
      addTearDown(manager.dispose);
      final (red, _) = await _pumpSurfaces(tester);
      manager.attachSurface(red);

      final shot = await manager.capture();

      expect(shot!.source, ScreenshotSource.engine);
      expect(manager.canCapture, isTrue);
    });
  });
}
