import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/playback/value/playback_options.dart';

void main() {
  group('PlaybackOptions defaults', () {
    test('the defaults are the least surprising start', () {
      const options = PlaybackOptions.defaults();

      expect(options.autoPlay, isFalse); // not playing on its own
      expect(options.loop, isFalse);
      expect(options.muted, isFalse); // audible
      expect(options.startPosition, Duration.zero); // from the beginning
      expect(options.volume, 1.0); // full volume
      expect(options.rate, 1.0); // normal speed
      expect(options.allowBackgroundPlayback, isFalse); // nothing into the background
    });

    test('the defaults constructor and the bare constructor agree', () {
      expect(const PlaybackOptions.defaults(), const PlaybackOptions());
    });

    test('options carry what they are given', () {
      const options = PlaybackOptions(
        autoPlay: true,
        loop: true,
        muted: true,
        startPosition: Duration(seconds: 30),
        volume: 0.4,
        rate: 1.5,
        allowBackgroundPlayback: true,
      );

      expect(options.autoPlay, isTrue);
      expect(options.loop, isTrue);
      expect(options.muted, isTrue);
      expect(options.startPosition, const Duration(seconds: 30));
      expect(options.volume, 0.4);
      expect(options.rate, 1.5);
      expect(options.allowBackgroundPlayback, isTrue);
    });
  });

  group('PlaybackOptions validity', () {
    test('volume validity reads the raw level against the band', () {
      expect(const PlaybackOptions(volume: 0).hasValidVolume, isTrue);
      expect(const PlaybackOptions().hasValidVolume, isTrue);
      expect(const PlaybackOptions(volume: 1.5).hasValidVolume, isFalse);
      expect(const PlaybackOptions(volume: -0.5).hasValidVolume, isFalse);
    });

    test('rate validity wants a positive multiplier', () {
      expect(const PlaybackOptions(rate: 0.25).hasValidRate, isTrue);
      expect(const PlaybackOptions(rate: 4).hasValidRate, isTrue);
      expect(const PlaybackOptions(rate: 0).hasValidRate, isFalse);
      expect(const PlaybackOptions(rate: -1).hasValidRate, isFalse);
    });
  });

  group('PlaybackOptions.copyWith', () {
    test('copyWith replaces only the fields it names', () {
      const base = PlaybackOptions(autoPlay: true, loop: true, volume: 0.5);

      final tuned = base.copyWith(autoPlay: false, volume: 0.8, startPosition: const Duration(seconds: 5));

      expect(tuned.autoPlay, isFalse);
      expect(tuned.volume, 0.8);
      expect(tuned.startPosition, const Duration(seconds: 5));
      expect(tuned.loop, isTrue); // untouched
      expect(tuned.muted, isFalse);
      expect(tuned.rate, 1.0);
      expect(tuned.allowBackgroundPlayback, isFalse);
    });
  });

  group('PlaybackOptions.map round-trip', () {
    test('the map form round-trips a full set', () {
      const options = PlaybackOptions(
        autoPlay: true,
        loop: true,
        muted: true,
        startPosition: Duration(seconds: 12),
        volume: 0.6,
        rate: 2,
        allowBackgroundPlayback: true,
      );

      final restored = PlaybackOptions.fromMap(options.toMap());

      expect(restored, options);
    });

    test('every missing key falls back to its default', () {
      // A set of options saved by a partial writer still starts playback
      // rather than failing.
      final restored = PlaybackOptions.fromMap(const <String, dynamic>{'autoPlay': true});

      expect(restored.autoPlay, isTrue);
      expect(restored.loop, isFalse);
      expect(restored.muted, isFalse);
      expect(restored.startPosition, Duration.zero);
      expect(restored.volume, 1.0);
      expect(restored.rate, 1.0);
      expect(restored.allowBackgroundPlayback, isFalse);
    });

    test('a null value falls back to the default too', () {
      final restored = PlaybackOptions.fromMap(const <String, dynamic>{'volume': null, 'loop': true});

      expect(restored.volume, 1.0);
      expect(restored.loop, isTrue);
    });

    test('a wrong-typed value is not forgiven', () {
      // Silently guessing here would change how video begins.
      expect(() => PlaybackOptions.fromMap(const <String, dynamic>{'volume': 'loud'}), throwsA(isA<TypeError>()));
      expect(() => PlaybackOptions.fromMap(const <String, dynamic>{'loop': 'yes'}), throwsA(isA<TypeError>()));
      expect(() => PlaybackOptions.fromMap(const <String, dynamic>{'startPosition': '1s'}), throwsA(isA<TypeError>()));
    });

    test('options with the same fields are one value', () {
      final a = PlaybackOptions.fromMap(const PlaybackOptions(loop: true).toMap());
      final b = PlaybackOptions.fromMap(const PlaybackOptions(loop: true).toMap());

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('toString names the playback-facing rows', () {
      final text = const PlaybackOptions(autoPlay: true, muted: true).toString();

      expect(text, contains('autoPlay=true'));
      expect(text, contains('muted=true'));
      expect(text, contains('volume=1.0'));
    });
  });
}
