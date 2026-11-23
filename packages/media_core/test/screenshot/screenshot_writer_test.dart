import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/screenshot/player_screenshot.dart';
import 'package:media_core/src/screenshot/screenshot_config.dart';
import 'package:media_core/src/screenshot/screenshot_format.dart';
import 'package:media_core/src/screenshot/screenshot_options.dart';
import 'package:media_core/src/screenshot/screenshot_surface.dart';
import 'package:media_core/src/screenshot/screenshot_writer.dart';

PlayerScreenshot _shot({
  Uint8List? bytes,
  ScreenshotFormat format = ScreenshotFormat.png,
  PlayerId? playerId,
  DateTime? capturedAt,
}) {
  return PlayerScreenshot(
    bytes: bytes ?? Uint8List.fromList([1, 2, 3]),
    format: format,
    capturedAt: capturedAt,
    playerId: playerId,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ScreenshotWriter', () {
    test('save writes the bytes and returns the file path', () async {
      final dir = await Directory.systemTemp.createTemp('mc_shot');
      addTearDown(() => dir.delete(recursive: true));

      final writer = ScreenshotWriter(directory: dir.path);
      final path = await writer.save(_shot());

      final file = File(path);
      expect(file.existsSync(), isTrue);
      expect(await file.readAsBytes(), _shot().bytes);
      expect(path.startsWith(dir.path), isTrue);
    });

    test('an explicit path wins over the configured directory', () async {
      final dir = await Directory.systemTemp.createTemp('mc_shot');
      addTearDown(() => dir.delete(recursive: true));

      final writer = ScreenshotWriter(directory: dir.path);
      final nested = '${dir.path}${Platform.pathSeparator}deep${Platform.pathSeparator}frame.png';

      final path = await writer.save(_shot(), path: nested);

      expect(path, nested);
      expect(File(nested).existsSync(), isTrue); // the parent was created recursively
    });

    test('the file extension follows the format actually produced', () async {
      final dir = await Directory.systemTemp.createTemp('mc_shot');
      addTearDown(() => dir.delete(recursive: true));

      final writer = ScreenshotWriter(directory: dir.path);
      final path = await writer.save(_shot(format: ScreenshotFormat.jpeg));

      expect(path.endsWith('.jpg'), isTrue);
    });

    test('an empty screenshot is refused', () async {
      const writer = ScreenshotWriter();

      expect(writer.save(_shot(bytes: Uint8List(0))), throwsArgumentError);
    });

    test('the default name sanitizes the player id and timestamps the file', () {
      final name = ScreenshotWriter.defaultFileName(
        _shot(playerId: PlayerId('room/1:Alpha'), capturedAt: DateTime(2026, 6, 1, 7, 8, 9, 123)),
      );

      expect(name, 'screenshot_room_1_Alpha_20260601_070809_123.png');
    });

    test('sanitize keeps filenames inside their directory', () {
      expect(ScreenshotWriter.sanitize(r'a/b\c:d'), 'a_b_c_d');
      expect(ScreenshotWriter.sanitize('  '), 'player'); // empty-ish falls to the placeholder
      expect(ScreenshotWriter.sanitize('p1'), 'p1');
    });
  });

  group('ScreenshotFormat lookups', () {
    test('mime and extension lookups normalize case and dots', () {
      expect(ScreenshotFormat.fromMimeType('IMAGE/PNG'), ScreenshotFormat.png);
      expect(ScreenshotFormat.fromMimeType('image/jpeg'), ScreenshotFormat.jpeg);
      expect(ScreenshotFormat.fromMimeType('image/webp'), isNull);
      expect(ScreenshotFormat.fromMimeType(null), isNull);

      expect(ScreenshotFormat.fromFileExtension('.jpg'), ScreenshotFormat.jpeg);
      expect(ScreenshotFormat.fromFileExtension('PNG'), ScreenshotFormat.png);
      expect(ScreenshotFormat.fromFileExtension('.gif'), isNull);
    });
  });

  group('ScreenshotOptions', () {
    test('quality clamps into the range engines accept', () {
      expect(const ScreenshotOptions(quality: 0).effectiveQuality, 1);
      expect(const ScreenshotOptions(quality: 250).effectiveQuality, 100);
      expect(const ScreenshotOptions(quality: 42).effectiveQuality, 42); // a mid-range value passes through
    });

    test('the presets read their shapes', () {
      expect(ScreenshotOptions.defaults.route, ScreenshotRoute.auto);
      expect(ScreenshotOptions.shareFriendly.format, ScreenshotFormat.jpeg);
      expect(ScreenshotOptions.shareFriendly.route, ScreenshotRoute.surface);
    });
  });

  group('ScreenshotSurface paper trail', () {
    test('a surface without a widget reports detached and sizeless', () {
      final surface = ScreenshotSurface(boundaryKey: GlobalKey());

      expect(surface.isAttached, isFalse);
      expect(surface.captureSize(), isNull); // no widget, no size, no crash
    });
  });

  group('ScreenshotConfig', () {
    test('keepsHistory reads the limit', () {
      expect(const ScreenshotConfig().keepsHistory, isTrue);
      expect(const ScreenshotConfig(historyLimit: 0).keepsHistory, isFalse);
    });
  });
}
