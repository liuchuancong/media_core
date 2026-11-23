import 'package:flutter_test/flutter_test.dart' hide ErrorFormatter;
import 'package:media_core/src/error/error_formatter.dart';
import 'package:media_core/src/error/player_error_category.dart';
import 'package:media_core/src/error/player_error_code.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/models/error/library.dart';

PlayerFailure _failure(
  PlayerErrorCode code, {
  String? message,
  Object? cause,
  StackTrace? stackTrace,
  ErrorContext? context,
  PlayerErrorCategory? category,
}) {
  return PlayerFailure.of(
    code: code,
    message: message,
    cause: cause,
    stackTrace: stackTrace,
    context: context,
    category: category,
  );
}

/// The humanizer is what a missing table entry would fall back to; if a
/// built-in code ever loses its table row, the answer starts looking like
/// raw camel case instead of a sentence.
String _humanizedCodeName(PlayerErrorCode code) {
  final name = code.name;
  return '${name[0].toUpperCase()}${name.substring(1)}';
}

void main() {
  group('ErrorFormatter.format', () {
    test('an explicit message wins over the code table', () {
      final failure = _failure(PlayerErrorCode.network, message: '  livestream dropped  ');

      expect(ErrorFormatter.format(failure), 'livestream dropped');
    });

    test('a blank message falls through to the code table', () {
      final failure = _failure(PlayerErrorCode.network, message: '   ');

      expect(ErrorFormatter.format(failure), 'Network error');
    });

    test('a failure without a message reads its code row', () {
      expect(
        ErrorFormatter.format(_failure(PlayerErrorCode.backendFatal)),
        'Playback backend encountered a fatal error',
      );
    });
  });

  group('ErrorFormatter.formatCode and formatCategory', () {
    test('every built-in code answers a table sentence, not raw camel case', () {
      for (final code in PlayerErrorCode.values) {
        expect(
          ErrorFormatter.formatCode(code),
          isNot(_humanizedCodeName(code)),
          reason: '${code.value} is missing from the code message table',
        );
      }
    });

    test('every built-in category answers a table sentence, not raw camel case', () {
      for (final category in PlayerErrorCategory.values) {
        final humanized = '${category.name[0].toUpperCase()}${category.name.substring(1)}';

        expect(
          ErrorFormatter.formatCategory(category),
          isNot(humanized),
          reason: '${category.value} is missing from the category message table',
        );
      }
    });

    test('a custom code humanizes its own name', () {
      final code = PlayerErrorCode.custom('engine_release_pending');

      expect(ErrorFormatter.formatCode(code), 'Engine Release Pending');
    });

    test('a custom category humanizes its own name', () {
      final category = PlayerErrorCategory.custom('drm');

      expect(ErrorFormatter.formatCategory(category), 'Drm');
    });

    test('an empty name still produces a readable answer', () {
      final code = PlayerErrorCode.custom('placeholder').copyWith(name: '-');

      expect(ErrorFormatter.formatCode(code), isNotEmpty);
    });
  });

  group('ErrorFormatter.formatLog', () {
    test('the log line names the player, the code and a classified category', () {
      final line = ErrorFormatter.formatLog(_failure(PlayerErrorCode.networkTimeout));

      expect(line, contains('Player failure'));
      expect(line, contains('[code=NETWORK_TIMEOUT]'));
      expect(line, contains('[category=timeout]'));
    });

    test('an unknown classification omits the category instead of lying', () {
      final line = ErrorFormatter.formatLog(_failure(PlayerErrorCode.custom('engine_release_pending')));

      expect(line, contains('[code=engine_release_pending]'));
      expect(line, isNot(contains('category=')));
    });

    test('the log line appends message, context and cause when present', () {
      final failure = _failure(
        PlayerErrorCode.backendOpenFailed,
        message: 'open timed out',
        cause: StateError('backend gone'),
        context: ErrorContext.of(playerId: PlayerId('p1'), operation: 'open'),
      );

      final line = ErrorFormatter.formatLog(failure);

      expect(line, contains(': open timed out'));
      expect(line, contains('[context=playerId=p1, operation=open]'));
      expect(line, contains('[cause=Bad state: backend gone]'));
    });
  });

  group('ErrorFormatter.formatDebug', () {
    test('the debug dump lists every attached diagnostic', () {
      final stack = StackTrace.current;
      final failure = _failure(
        PlayerErrorCode.sourceInvalid,
        message: 'bad uri',
        cause: const FormatException('bad uri'),
        stackTrace: stack,
        context: ErrorContext.of(quality: '1080p', uri: 'https://example.com/live.m3u8'),
      );

      final dump = ErrorFormatter.formatDebug(failure);

      expect(dump, startsWith('PlayerFailure'));
      expect(dump, contains('code: SOURCE_INVALID'));
      expect(dump, contains('category: source'));
      expect(dump, contains('message: bad uri'));
      expect(dump, contains('quality=1080p'));
      expect(dump, contains('cause: FormatException'));
      expect(dump, contains('stackTrace:'));
    });

    test('an unknown classification omits the category line', () {
      final dump = ErrorFormatter.formatDebug(_failure(PlayerErrorCode.unknown));

      expect(dump, contains('code: PLAYER_UNKNOWN'));
      expect(dump, isNot(contains('category:')));
    });

    test('the dump ends without a dangling newline', () {
      final dump = ErrorFormatter.formatDebug(_failure(PlayerErrorCode.network));

      expect(dump.endsWith('\n'), isFalse);
    });
  });

  group('ErrorFormatter.formatContext', () {
    test('an empty context formats to nothing', () {
      expect(ErrorFormatter.formatContext(ErrorContext.of()), '');
    });

    test('blank string fields are skipped instead of printed empty', () {
      final line = ErrorFormatter.formatContext(ErrorContext.of(operation: '   ', platform: 'android'));

      expect(line, 'platform=android');
    });

    test('metadata rides along as one field', () {
      final line = ErrorFormatter.formatContext(ErrorContext.of(metadata: {'attempt': 2}));

      expect(line, contains('metadata={attempt: 2}'));
    });

    test('fields print in their stable order', () {
      final line = ErrorFormatter.formatContext(
        ErrorContext.of(playerId: PlayerId('p1'), operation: 'open', backend: 'media_kit', state: 'idle'),
      );

      expect(line, 'playerId=p1, operation=open, backend=media_kit, state=idle');
    });
  });
}
