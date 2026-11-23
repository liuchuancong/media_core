import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/playback/value/playback_duration.dart';
import 'package:media_core/src/playback/value/playback_position.dart';
import 'package:media_core/src/playback/value/playback_rate.dart';
import 'package:media_core/src/playback/value/playback_volume.dart';

void main() {
  group('PlaybackPosition', () {
    test('a position starts at zero before anything has played', () {
      const position = PlaybackPosition.zero();

      expect(position.value, Duration.zero);
      expect(position.isZero, isTrue);
      expect(position.isValid, isTrue);
      expect(position.milliseconds, 0);
      expect(position.seconds, 0.0);
    });

    test('a position carries its time in three shapes', () {
      final position = PlaybackPosition.fromMilliseconds(1500);

      expect(position.milliseconds, 1500);
      expect(position.seconds, 1.5);
      expect(position.value, const Duration(milliseconds: 1500));
      expect(position.isZero, isFalse);
    });

    test('advancing a position adds the offset', () {
      final position = PlaybackPosition.fromMilliseconds(1000);

      final later = position + const Duration(seconds: 2);

      expect(later.milliseconds, 3000);
    });

    test('rewinding a position never slips under the start', () {
      final position = PlaybackPosition.fromMilliseconds(1000);

      final earlier = position - const Duration(seconds: 5);

      expect(earlier.isZero, isTrue); // the floor holds
      expect(earlier.isValid, isTrue);
    });

    test('a negative offset through + lands on the same floor', () {
      // The plus operator is where a negative offset arrives, and the
      // position must stay a position.
      final position = PlaybackPosition.fromMilliseconds(800);

      final moved = position + const Duration(seconds: -2);

      expect(moved.isZero, isTrue);
      expect(moved.isValid, isTrue);
    });

    test('positions order themselves on the timeline', () {
      final early = PlaybackPosition.fromMilliseconds(500);
      final late = PlaybackPosition.fromMilliseconds(1500);

      expect(early < late, isTrue);
      expect(late > early, isTrue);
      expect(early < PlaybackPosition.fromMilliseconds(500), isFalse);
    });

    test('positions with the same time are one value', () {
      final a = PlaybackPosition.fromMilliseconds(750);
      final b = PlaybackPosition.fromMilliseconds(750);

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('the map form round-trips through whole milliseconds', () {
      final position = PlaybackPosition.fromMilliseconds(4321);

      final restored = PlaybackPosition.fromMap(position.toMap());

      expect(restored, position);
    });

    test('a missing map entry means the very start', () {
      final restored = PlaybackPosition.fromMap(const <String, dynamic>{});

      expect(restored.isZero, isTrue);
    });

    test('toString reads the milliseconds back', () {
      expect(PlaybackPosition.fromMilliseconds(4321).toString(), 'PlaybackPosition(4321ms)');
    });
  });

  group('PlaybackDuration', () {
    test('zero duration is the unknown duration', () {
      const duration = PlaybackDuration.zero();

      expect(duration.isUnknown, isTrue);
      expect(duration.isValid, isFalse);
      expect(duration.milliseconds, 0);
    });

    test('a real duration is valid and readable', () {
      final duration = PlaybackDuration.fromMilliseconds(90000);

      expect(duration.isValid, isTrue);
      expect(duration.isUnknown, isFalse);
      expect(duration.seconds, 90.0);
    });

    test('durations order themselves by length', () {
      final short = PlaybackDuration.fromMilliseconds(1000);
      final long = PlaybackDuration.fromMilliseconds(5000);

      expect(short < long, isTrue);
      expect(long > short, isTrue);
    });

    test('remaining never reports a negative wait', () {
      final duration = PlaybackDuration.fromMilliseconds(60000);

      expect(duration.remaining(const Duration(seconds: 10)), const Duration(seconds: 50));
      expect(duration.remaining(const Duration(seconds: 70)), Duration.zero); // past the end
    });

    test('progress is the fraction of the way through', () {
      final duration = PlaybackDuration.fromMilliseconds(10000);

      expect(duration.progress(const Duration(seconds: 2)), closeTo(0.2, 1e-9));
      expect(duration.progress(const Duration(seconds: 10)), 1.0);
    });

    test('progress clamps a position past the end and an unknown length', () {
      final duration = PlaybackDuration.fromMilliseconds(10000);

      expect(duration.progress(const Duration(seconds: 12)), 1.0); // never more than whole
      expect(duration.progress(const Duration(seconds: -1)), 0.0); // never less than none
      expect(const PlaybackDuration.zero().progress(const Duration(seconds: 1)), 0.0); // unknown length
    });

    test('the map form round-trips', () {
      final duration = PlaybackDuration.fromMilliseconds(12345);

      expect(PlaybackDuration.fromMap(duration.toMap()), duration);
    });

    test('a missing map entry is the unknown duration', () {
      expect(PlaybackDuration.fromMap(const <String, dynamic>{}).isUnknown, isTrue);
    });

    test('durations with the same length are one value', () {
      expect(PlaybackDuration.fromMilliseconds(5), PlaybackDuration.fromMilliseconds(5));
    });

    test('toString reads the milliseconds back', () {
      expect(PlaybackDuration.fromMilliseconds(7000).toString(), 'PlaybackDuration(7000ms)');
    });
  });

  group('PlaybackRate', () {
    test('the named rates are the everyday speeds', () {
      expect(const PlaybackRate.normal().value, 1.0);
      expect(const PlaybackRate.slow().value, 0.5);
      expect(const PlaybackRate.fast().value, 2.0);
    });

    test('a rate keeps what it is given even outside the supported band', () {
      const rate = PlaybackRate(value: 9);

      expect(rate.value, 9.0); // the ask is preserved...
      expect(rate.isValid, isFalse); // ...and reported as unsupported
      expect(rate.normalized, PlaybackRate.max); // normalization is where the band bites
    });

    test('the supported band runs from a quarter to quadruple speed', () {
      expect(PlaybackRate.min, 0.25);
      expect(PlaybackRate.max, 4.0);
      expect(const PlaybackRate(value: 0.25).isValid, isTrue);
      expect(const PlaybackRate(value: 4).isValid, isTrue);
      expect(const PlaybackRate(value: 0.2).isValid, isFalse);
      expect(const PlaybackRate(value: 4.5).isValid, isFalse);
    });

    test('normalized clamps at both ends and passes the middle through', () {
      expect(const PlaybackRate(value: 0.1).normalized, 0.25);
      expect(const PlaybackRate(value: 5).normalized, 4.0);
      expect(const PlaybackRate(value: 1.5).normalized, 1.5);
    });

    test('the speed labels read the multiplier against normal', () {
      expect(const PlaybackRate.normal().isNormal, isTrue);
      expect(const PlaybackRate.normal().isSlow, isFalse);
      expect(const PlaybackRate.normal().isFast, isFalse);
      expect(const PlaybackRate.slow().isSlow, isTrue);
      expect(const PlaybackRate.fast().isFast, isTrue);
      expect(const PlaybackRate(value: 3).isNormal, isFalse);
    });

    test('a missing map entry means normal speed', () {
      expect(PlaybackRate.fromMap(const <String, dynamic>{}), const PlaybackRate.normal());
    });

    test('the map form round-trips', () {
      expect(PlaybackRate.fromMap(const PlaybackRate.fast().toMap()), const PlaybackRate.fast());
    });

    test('rates with the same multiplier are one value', () {
      expect(const PlaybackRate(value: 1.5), const PlaybackRate(value: 1.5));
    });

    test('copyWith mints the replacement rate', () {
      expect(const PlaybackRate.normal().copyWith(2), const PlaybackRate.fast());
    });

    test('toString carries the multiplier', () {
      expect(const PlaybackRate.fast().toString(), 'PlaybackRate(2.0x)');
    });
  });

  group('PlaybackVolume', () {
    test('the default volume is full and unmuted', () {
      const volume = PlaybackVolume.defaultValue();

      expect(volume.value, 1.0);
      expect(volume.muted, isFalse);
      expect(volume.isValid, isTrue);
      expect(volume.isAudible, isTrue);
    });

    test('muted and silent are different facts', () {
      const muted = PlaybackVolume.muted();
      const silent = PlaybackVolume.silent();

      // Both are inaudible, but only one remembers a mute flag to undo.
      expect(muted.isSilent, isTrue);
      expect(silent.isSilent, isTrue);
      expect(muted.muted, isTrue);
      expect(silent.muted, isFalse);
      expect(muted.unmute(), const PlaybackVolume(value: 0)); // unmute restores the level, not sound
      expect(silent.unmute(), const PlaybackVolume(value: 0));
    });

    test('mute keeps the level it was muted at', () {
      const volume = PlaybackVolume(value: 0.7);

      final muted = volume.mute();

      expect(muted.value, 0.7); // the level survives...
      expect(muted.effectiveValue, 0.0); // ...the sound does not
      expect(muted.unmute().value, 0.7); // unmute puts it back
    });

    test('effective volume is the clamped level unless muted', () {
      expect(const PlaybackVolume(value: 1.4).effectiveValue, 1.0); // clamped from above
      expect(const PlaybackVolume(value: -0.2).effectiveValue, 0.0); // clamped from below
      expect(const PlaybackVolume(value: 0.5).effectiveValue, 0.5);
    });

    test('validity reads the raw level against the band', () {
      expect(const PlaybackVolume(value: 0).isValid, isTrue);
      expect(const PlaybackVolume(value: 1).isValid, isTrue);
      expect(const PlaybackVolume(value: 1.2).isValid, isFalse);
      expect(const PlaybackVolume(value: -0.1).isValid, isFalse);
    });

    test('audible asks the effective level, so mute silences', () {
      expect(const PlaybackVolume(value: 0.5, muted: true).isAudible, isFalse);
      expect(const PlaybackVolume(value: 0.5).isAudible, isTrue);
      expect(const PlaybackVolume(value: 0).isAudible, isFalse);
    });

    test('a missing map entry means full volume, unmuted', () {
      expect(PlaybackVolume.fromMap(const <String, dynamic>{}), const PlaybackVolume.defaultValue());
    });

    test('the map form stores level and mute apart', () {
      const volume = PlaybackVolume(value: 0.6, muted: true);

      final restored = PlaybackVolume.fromMap(volume.toMap());

      expect(restored, volume); // a saved muted volume restores the level it was muted at
    });

    test('copyWith replaces only what it names', () {
      const volume = PlaybackVolume(value: 0.4, muted: true);

      expect(volume.copyWith(value: 0.9), const PlaybackVolume(value: 0.9, muted: true));
      expect(volume.copyWith(muted: false), const PlaybackVolume(value: 0.4));
    });

    test('volumes with the same level and flag are one value', () {
      expect(const PlaybackVolume(value: 0.5), const PlaybackVolume(value: 0.5));
    });

    test('from is a plain alias', () {
      expect(PlaybackVolume.from(0.3), const PlaybackVolume(value: 0.3));
      expect(PlaybackVolume.from(0.3, muted: true), const PlaybackVolume(value: 0.3, muted: true));
    });

    test('toString spells level and flag', () {
      expect(const PlaybackVolume(value: 0.5, muted: true).toString(), 'PlaybackVolume(value=0.5, muted=true)');
    });
  });
}
