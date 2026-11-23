import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/util/library.dart';

void main() {
  group('DurationUtils flags and clamps', () {
    test('zero, positive and negative read their rows', () {
      expect(DurationUtils.isZero(Duration.zero), isTrue);
      expect(DurationUtils.isPositive(const Duration(seconds: 1)), isTrue);
      expect(DurationUtils.isNegative(const Duration(seconds: -1)), isTrue);
      expect(DurationUtils.nonNegative(const Duration(seconds: -5)), Duration.zero);
      expect(DurationUtils.nonNegative(const Duration(seconds: 5)), const Duration(seconds: 5));
      expect(DurationUtils.nonPositive(const Duration(seconds: -5)), const Duration(seconds: -5));
      expect(DurationUtils.nonPositive(const Duration(seconds: 5)), Duration.zero);
    });

    test('clamp honors the bounds and refuses inverted ones', () {
      expect(
        DurationUtils.clamp(
          const Duration(seconds: 5),
          minimum: const Duration(seconds: 1),
          maximum: const Duration(seconds: 10),
        ),
        const Duration(seconds: 5),
      );
      expect(
        DurationUtils.clamp(const Duration(milliseconds: 500), minimum: const Duration(seconds: 1)),
        const Duration(seconds: 1),
      );
      expect(
        DurationUtils.clamp(const Duration(hours: 2), maximum: const Duration(hours: 1)),
        const Duration(hours: 1),
      );
      expect(
        () => DurationUtils.clamp(
          Duration.zero,
          minimum: const Duration(seconds: 2),
          maximum: const Duration(seconds: 1),
        ),
        throwsArgumentError,
      );
    });

    test('min and max answer their comparison', () {
      const a = Duration(seconds: 1);
      const b = Duration(seconds: 2);

      expect(DurationUtils.min(a, b), a);
      expect(DurationUtils.max(a, b), b);
    });
  });

  group('DurationUtils conversions', () {
    test('from helpers accept fractions', () {
      expect(DurationUtils.fromMilliseconds(1500), const Duration(milliseconds: 1500));
      expect(DurationUtils.fromSeconds(1.5), const Duration(milliseconds: 1500));
      expect(DurationUtils.fromMinutes(0.5), const Duration(seconds: 30));
      expect(DurationUtils.fromHours(0.25), const Duration(minutes: 15));
    });

    test('to helpers answer fractions', () {
      expect(DurationUtils.toSeconds(const Duration(milliseconds: 1500)), 1.5);
      expect(DurationUtils.toMinutes(const Duration(seconds: 90)), 1.5);
      expect(DurationUtils.toHours(const Duration(minutes: 90)), 1.5);
    });
  });

  group('DurationUtils floor, ceil and round', () {
    const unit = Duration(seconds: 1);

    test('floor rounds down on both sides of zero', () {
      expect(DurationUtils.floor(const Duration(milliseconds: 1500), unit), const Duration(seconds: 1));
      expect(DurationUtils.floor(const Duration(seconds: 2), unit), const Duration(seconds: 2)); // exact stays
      // The old `~/` truncation rounded negatives UP; a floor goes down.
      expect(DurationUtils.floor(const Duration(milliseconds: -1500), unit), const Duration(seconds: -2));
      expect(DurationUtils.floor(const Duration(milliseconds: -2000), unit), const Duration(seconds: -2));
    });

    test('ceil rounds up on both sides of zero', () {
      expect(DurationUtils.ceil(const Duration(milliseconds: 1500), unit), const Duration(seconds: 2));
      expect(DurationUtils.ceil(const Duration(seconds: 2), unit), const Duration(seconds: 2)); // exact stays
      expect(DurationUtils.ceil(const Duration(milliseconds: -1500), unit), Duration.zero);
    });

    test('round to the nearest on both sides of zero', () {
      expect(DurationUtils.round(const Duration(milliseconds: 1400), unit), const Duration(seconds: 1));
      expect(DurationUtils.round(const Duration(milliseconds: 1600), unit), const Duration(seconds: 2));
      expect(DurationUtils.round(const Duration(milliseconds: 1500), unit), const Duration(seconds: 2)); // tie: away
      // The old remainder math reused `~/` and sent negatives to the far side.
      expect(DurationUtils.round(const Duration(milliseconds: -1400), unit), const Duration(seconds: -1));
      expect(DurationUtils.round(const Duration(milliseconds: -1600), unit), const Duration(seconds: -2));
      expect(DurationUtils.round(const Duration(milliseconds: -1500), unit), const Duration(seconds: -2));
      expect(DurationUtils.round(const Duration(seconds: 2), unit), const Duration(seconds: 2)); // exact stays
    });

    test('a zero unit is refused', () {
      expect(() => DurationUtils.floor(const Duration(seconds: 1), Duration.zero), throwsArgumentError);
      expect(() => DurationUtils.ceil(const Duration(seconds: 1), Duration.zero), throwsArgumentError);
      expect(() => DurationUtils.round(const Duration(seconds: 1), Duration.zero), throwsArgumentError);
    });
  });

  group('DurationUtils formatting', () {
    test('formatHms pads and keeps the sign', () {
      expect(DurationUtils.formatHms(const Duration(hours: 1, minutes: 2, seconds: 3)), '01:02:03');
      expect(DurationUtils.formatHms(const Duration(seconds: 3)), '00:00:03');
      expect(DurationUtils.formatHms(const Duration(seconds: -3)), '-00:00:03');
      expect(
        DurationUtils.formatHms(const Duration(seconds: 1, milliseconds: 40), showMilliseconds: true),
        '00:00:01.040',
      );
    });

    test('formatCompact drops empty fields', () {
      expect(DurationUtils.formatCompact(const Duration(seconds: 5)), '5s');
      expect(DurationUtils.formatCompact(const Duration(seconds: 80)), '1m 20s');
      expect(DurationUtils.formatCompact(const Duration(hours: 2, minutes: 3, seconds: 10)), '2h 3m 10s');
      expect(DurationUtils.formatCompact(Duration.zero), '0s');
      expect(DurationUtils.formatCompact(const Duration(seconds: -80)), '-1m 20s');
    });

    test('formatClock grows the hour field only when needed', () {
      expect(DurationUtils.formatClock(const Duration(seconds: 5)), '00:05');
      expect(DurationUtils.formatClock(const Duration(minutes: 2)), '02:00');
      expect(DurationUtils.formatClock(const Duration(hours: 1)), '1:00:00');
      expect(DurationUtils.formatClock(const Duration(seconds: 5), alwaysShowHours: true), '0:00:05');
      expect(DurationUtils.formatClock(const Duration(seconds: -5)), '-00:05');
    });
  });

  group('TimeUtils', () {
    test('now reads the clock', () {
      final moment = DateTime(2026, 5);

      final value = withClock(Clock.fixed(moment), TimeUtils.now);

      expect(value, moment);
      expect(withClock(Clock.fixed(moment), TimeUtils.utcNow), moment.toUtc());
    });

    test('conversion helpers', () {
      expect(TimeUtils.seconds(1.5), const Duration(milliseconds: 1500));
      expect(TimeUtils.milliseconds(250), const Duration(milliseconds: 250));
      expect(TimeUtils.minutes(2), const Duration(minutes: 2));
      expect(TimeUtils.hours(1), const Duration(hours: 1));
      expect(TimeUtils.toSeconds(const Duration(milliseconds: 1500)), 1.5);
      expect(TimeUtils.toMilliseconds(const Duration(seconds: 2)), 2000);
    });

    test('timestamp round-trip and expiry', () {
      final moment = DateTime.fromMillisecondsSinceEpoch(1700000000000);

      expect(TimeUtils.timestamp(moment), 1700000000000);
      expect(TimeUtils.fromTimestamp(1700000000000), moment);

      expect(TimeUtils.isExpired(DateTime(2026), current: DateTime(2026, 2)), isTrue);
      expect(TimeUtils.isExpired(DateTime(2026), current: DateTime(2025)), isFalse);
      // The boundary moment itself is not yet expired: expired needs strictly after.
      expect(TimeUtils.isExpired(DateTime(2026), current: DateTime(2026)), isFalse);
    });

    test('elapsed reads the clock with a lower bound', () {
      final start = DateTime(2026);

      expect(
        TimeUtils.elapsed(start, const Duration(seconds: 10), current: start.add(const Duration(seconds: 5))),
        isFalse,
      );
      expect(
        TimeUtils.elapsed(start, const Duration(seconds: 10), current: DateTime(2026).add(const Duration(seconds: 10))),
        isTrue,
      );
    });

    test('min, max, difference and clamp', () {
      final early = DateTime(2026);
      final late = DateTime(2027);

      expect(TimeUtils.min(early, late), early);
      expect(TimeUtils.max(early, late), late);
      expect(TimeUtils.difference(early, late), const Duration(days: 365));
      expect(
        TimeUtils.clamp(const Duration(days: 400), const Duration(days: 1), const Duration(days: 365)),
        const Duration(days: 365),
      );
    });

    test('formatDuration pads, drops empty hours and keeps the sign', () {
      expect(TimeUtils.formatDuration(const Duration(minutes: 2, seconds: 3)), '02:03');
      expect(TimeUtils.formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)), '01:02:03');
      // The old sign-blind math turned -90s into '59:30'.
      expect(TimeUtils.formatDuration(const Duration(seconds: -90)), '-01:30');
      expect(TimeUtils.formatDuration(const Duration(hours: -1)), '-01:00:00');
    });

    test('parse forgives blanks and nonsense', () {
      expect(TimeUtils.parse(null), isNull);
      expect(TimeUtils.parse(''), isNull);
      expect(TimeUtils.parse('not a date'), isNull);
      expect(TimeUtils.parse('2026-05-01T00:00:00.000'), DateTime(2026, 5));
    });

    test('addMilliseconds, sameMoment and age', () {
      final moment = DateTime(2026);

      expect(TimeUtils.addMilliseconds(moment, 1500), moment.add(const Duration(milliseconds: 1500)));
      expect(TimeUtils.sameMoment(moment, moment.toUtc()), isTrue); // same epoch instant
      expect(TimeUtils.sameMoment(moment, moment.add(const Duration(milliseconds: 1))), isFalse);
      expect(TimeUtils.age(moment, current: moment.add(const Duration(seconds: 30))), const Duration(seconds: 30));
    });
  });
}
