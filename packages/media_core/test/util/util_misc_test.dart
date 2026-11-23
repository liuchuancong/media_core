import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/util/library.dart';

enum Size { small, medium, large }

void main() {
  group('ValidationUtils string rows', () {
    test('null and emptiness checks', () {
      expect(ValidationUtils.isNull(null), isTrue);
      expect(ValidationUtils.isNotNull('x'), isTrue);
      expect(ValidationUtils.isEmpty(null), isTrue);
      expect(ValidationUtils.isNotEmpty(''), isFalse);
      expect(ValidationUtils.hasText('  x  '), isTrue);
      expect(ValidationUtils.hasText('   '), isFalse);
    });

    test('required speaks through its message', () {
      expect(ValidationUtils.required('x'), isNull);
      expect(ValidationUtils.required('   '), 'Value is required');
      expect(ValidationUtils.required(null, message: 'give a name'), 'give a name');
    });

    test('length bounds forgive null and speak otherwise', () {
      expect(ValidationUtils.minLength(null, 3), isNull); // null is not this row's business
      expect(ValidationUtils.minLength('ab', 3), 'Length must be at least 3');
      expect(ValidationUtils.minLength('abc', 3), isNull);
      expect(ValidationUtils.maxLength('abcd', 3), 'Length must not exceed 3');
      expect(ValidationUtils.maxLength('abc', 3), isNull);
    });

    test('numeric rows', () {
      expect(ValidationUtils.range(5, 1, 10), isNull);
      expect(ValidationUtils.range(0, 1, 10), 'Value must be between 1 and 10');
      expect(ValidationUtils.positive(0), 'Value must be positive');
      expect(ValidationUtils.positive(1), isNull);
      expect(ValidationUtils.nonNegative(-1), 'Value must not be negative');
      expect(ValidationUtils.nonNegative(0), isNull);
    });

    test('url wants a network-shape address', () {
      expect(ValidationUtils.url('https://a.tv/live'), isNull);
      expect(ValidationUtils.url(null), isNull); // blank rows pass: required() owns emptiness
      expect(ValidationUtils.url('   '), isNull);
      expect(ValidationUtils.url('no scheme here'), 'Invalid URL');
      expect(ValidationUtils.url('mailto:a@b.c'), 'Invalid URL'); // scheme-only URIs are not URLs here
    });

    test('isUri accepts any parseable URI', () {
      expect(ValidationUtils.isUri('mailto:a@b.c'), isTrue); // a URI, just not a URL
      expect(ValidationUtils.isUri(''), isFalse);
      expect(ValidationUtils.isUri(null), isFalse);
    });

    test('email wants the everyday shape', () {
      expect(ValidationUtils.email('a@b.co'), isNull);
      expect(ValidationUtils.email('no-at-mark'), 'Invalid email');
      expect(ValidationUtils.email('a@b'), 'Invalid email'); // no dot in the domain
      expect(ValidationUtils.email(null), isNull);
    });

    test('collection and guard rows', () {
      expect(ValidationUtils.isEnum(Size.small, Size.values), isTrue);
      expect(ValidationUtils.listNotEmpty([1]), isNull);
      expect(ValidationUtils.listNotEmpty([]), 'List must not be empty');
      expect(ValidationUtils.mapNotEmpty({'a': 1}), isNull);
      expect(ValidationUtils.mapNotEmpty({}), 'Map must not be empty');

      expect(() => ValidationUtils.ensure(condition: false, message: 'no'), throwsArgumentError);
      ValidationUtils.ensure(condition: true, message: 'no');

      expect(() => ValidationUtils.require<int>(null), throwsArgumentError);
      expect(ValidationUtils.require('x'), 'x');
    });
  });

  group('IdGenerator', () {
    test('random answers the requested length over the alphanumeric alphabet', () {
      final value = IdGenerator.random(length: 32);

      expect(value, hasLength(32));
      expect(value, matches(RegExp(r'^[0-9a-zA-Z]+$')));

      expect(() => IdGenerator.random(length: 0), throwsArgumentError);
      expect(() => IdGenerator.random(length: -1), throwsArgumentError);
    });

    test('hex answers the requested length over the hex alphabet', () {
      final value = IdGenerator.hex(length: 24);

      expect(value, hasLength(24));
      expect(value, matches(RegExp(r'^[0-9a-f]+$')));
    });

    test('uuid v4 carries its version and variant nibbles', () {
      final value = IdGenerator.uuid();

      expect(value, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));

      expect(IdGenerator.uuid(), isNot(IdGenerator.uuid())); // fresh draw every time
    });

    test('short is a random with a smaller default', () {
      expect(IdGenerator.short(), hasLength(8));
      expect(IdGenerator.short(length: 4), hasLength(4));
    });

    test('timestamped pairs the clock with a random suffix', () {
      final moment = DateTime.fromMillisecondsSinceEpoch(1700000000000);

      final value = withClock(Clock.fixed(moment), IdGenerator.timestamped);

      // 1700000000000 in base 36.
      expect(value, startsWith(1700000000000.toRadixString(36)));
      expect(value.substring(value.indexOf('-') + 1), hasLength(6));

      expect(() => IdGenerator.timestamped(randomLength: 0), throwsArgumentError);
    });

    test('sequence counts up within the process', () {
      final first = IdGenerator.nextSequence();
      final second = IdGenerator.nextSequence();

      expect(second, first + 1);

      expect(IdGenerator.sequence(prefix: 'event'), 'event-${second + 1}');
      expect(IdGenerator.sequence(), startsWith('id-'));
      expect(() => IdGenerator.sequence(prefix: '  '), throwsArgumentError);
    });
  });

  group('DebugUtils', () {
    test('isDebug is true where assertions run (flutter test does)', () {
      expect(DebugUtils.isDebug, isTrue);
    });

    test('measure reports the timing and answers the value', () {
      // developer.log goes to the VM service; the test only needs the pass-through.
      final result = DebugUtils.measure<String>('test-op', () => 'done');

      expect(result, 'done');
    });

    test('measureAsync keeps the value through the timing', () async {
      final result = await DebugUtils.measureAsync<int>('async-op', () async => 42);

      expect(result, 42);
    });

    test('debugOnly runs only in debug', () {
      var ran = false;

      DebugUtils.debugOnly(() => ran = true);

      expect(ran, DebugUtils.isDebug); // in flutter test these agree
    });

    test('describe and identity name their subject', () {
      expect(DebugUtils.describe(null), 'null');
      expect(DebugUtils.describe(7), 'int: 7');

      final object = Object();
      final other = Object();

      expect(DebugUtils.identity(object), contains('Object@'));
      expect(DebugUtils.identity(object), DebugUtils.identity(object)); // same instance, same line
      expect(DebugUtils.identity(object), isNot(DebugUtils.identity(other)));
    });
  });

  group('PlatformUtils', () {
    test('the flags describe exactly one host family', () {
      final os = PlatformUtils.operatingSystem;

      // Exactly one of the six platform getters is true on a native host.
      final trueCount = [
        PlatformUtils.isAndroid,
        PlatformUtils.isIOS,
        PlatformUtils.isWindows,
        PlatformUtils.isMacOS,
        PlatformUtils.isLinux,
        PlatformUtils.isFuchsia,
      ].where((flag) => flag).length;

      expect(trueCount, 1);

      expect(os, isNot('unknown'));
      expect(PlatformUtils.displayName, isNot('Unknown'));
    });

    test('displayName mirrors the operating system name', () {
      final names = {
        'android': 'Android',
        'ios': 'iOS',
        'windows': 'Windows',
        'macos': 'macOS',
        'linux': 'Linux',
        'fuchsia': 'Fuchsia',
      };

      expect(names[PlatformUtils.operatingSystem], PlatformUtils.displayName);
    });

    test('desktop and mobile split the platforms', () {
      // A desktop host and a mobile host are disjoint: exactly one side wins.
      expect(PlatformUtils.isDesktop && PlatformUtils.isMobile, isFalse);
      expect(PlatformUtils.isDesktop || PlatformUtils.isMobile, isTrue);
    });

    test('TV detection stays off until the platform layer owns it', () {
      expect(PlatformUtils.isTV, isFalse); // declared constant for now
    });

    test('file system support follows the web flag', () {
      expect(PlatformUtils.supportsFileSystem, !kIsWeb); // web has no paths; native does
      expect(PlatformUtils.pathSeparator, isNotEmpty);
    });
  });
}
