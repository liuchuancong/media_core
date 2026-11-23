import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/util/library.dart';

/// A plain enum for the name helpers.
enum Fruit { apple, banana, cherry }

/// An enhanced enum whose `toString()` lies about its name — the exact shape
/// that broke `EnumUtils.name` when it read names out of `toString()`.
enum Styled {
  alpha;

  @override
  String toString() => 'Styled::$alpha (custom)';
}

void main() {
  group('EnumUtils.name', () {
    test('a plain enum reads its declared name', () {
      expect(EnumUtils.name(Fruit.banana), 'banana');
      expect(EnumUtils.lowerName(Fruit.cherry), 'cherry');
    });

    test('an enhanced enum with a custom toString still reads its name', () {
      // toString() used to be the source of truth, so this answered the
      // override text; the declared name is the contract.
      expect(EnumUtils.name(Styled.alpha), 'alpha');
      expect(EnumUtils.lowerName(Styled.alpha), 'alpha');
      expect(EnumUtils.upperName(Styled.alpha), 'ALPHA');
    });

    test('case helpers and lookups around names', () {
      expect(EnumUtils.byName(Fruit.values, 'apple'), Fruit.apple);
      expect(EnumUtils.byName(Fruit.values, 'APPLE'), isNull);
      expect(EnumUtils.byNameIgnoreCase(Fruit.values, 'APPLE'), Fruit.apple);
      expect(EnumUtils.byNameTrimmed(Fruit.values, ' cherry '), Fruit.cherry);
      expect(EnumUtils.byNameFlexible(Fruit.values, '  BANANA '), Fruit.banana);
      expect(EnumUtils.byNameFlexible(Fruit.values, 'durian'), isNull);
      expect(EnumUtils.names(Fruit.values), ['apple', 'banana', 'cherry']);
      expect(EnumUtils.namesSet(Fruit.values), {'apple', 'banana', 'cherry'});
      expect(EnumUtils.byNames(Fruit.values)['banana'], Fruit.banana);
      expect(EnumUtils.toNameMap(Fruit.values)[Fruit.apple], 'apple');
      expect(EnumUtils.joinNames(Fruit.values), 'apple, banana, cherry');
      expect(
        EnumUtils.joinNames(Fruit.values, separator: '|', formatter: (v) => v.name.toUpperCase()),
        'APPLE|BANANA|CHERRY',
      );
    });
  });

  group('EnumUtils lookups', () {
    test('index rows answer or forgive', () {
      expect(EnumUtils.byIndex(Fruit.values, 1), Fruit.banana);
      expect(EnumUtils.byIndex(Fruit.values, 9), isNull);
      expect(EnumUtils.byIndex(Fruit.values, -1), isNull);
      expect(EnumUtils.byIndexOr(Fruit.values, 9, Fruit.apple), Fruit.apple);
      expect(EnumUtils.requireByIndex(Fruit.values, 0), Fruit.apple);
      expect(() => EnumUtils.requireByIndex(Fruit.values, 9), throwsRangeError);
      expect(EnumUtils.index(Fruit.cherry), 2);
      expect(EnumUtils.isFirst(Fruit.apple), isTrue);
      expect(EnumUtils.isLast(Fruit.cherry, Fruit.values), isTrue);
      expect(EnumUtils.isLast(Fruit.apple, Fruit.values), isFalse);
    });

    test('ordinal rows mirror the index rows for lists', () {
      expect(EnumUtils.byOrdinal(Fruit.values, 2), Fruit.cherry);
      expect(EnumUtils.byOrdinal(Fruit.values, 3), isNull);
      expect(EnumUtils.requireByOrdinal(Fruit.values, 1), Fruit.banana);
      expect(() => EnumUtils.requireByOrdinal(Fruit.values, -1), throwsRangeError);
    });

    test('parse helpers forgive spelling and absence', () {
      expect(EnumUtils.parseOrDefault(Fruit.values, 'Apple', Fruit.cherry), Fruit.apple);
      expect(EnumUtils.parseOrDefault(Fruit.values, 'durian', Fruit.cherry), Fruit.cherry);
      expect(EnumUtils.parseOrDefault(Fruit.values, null, Fruit.cherry), Fruit.cherry);
      expect(EnumUtils.parseOrDefault(Fruit.values, '', Fruit.cherry), Fruit.cherry);
      expect(EnumUtils.tryParse(Fruit.values, 'apple'), Fruit.apple);
      expect(EnumUtils.tryParse(Fruit.values, null), isNull);
      expect(EnumUtils.requireByName(Fruit.values, 'apple'), Fruit.apple);
      expect(() => EnumUtils.requireByName(Fruit.values, 'nope'), throwsArgumentError);
    });

    test('next and previous walk the ring', () {
      expect(EnumUtils.next(Fruit.values, Fruit.apple), Fruit.banana);
      expect(EnumUtils.next(Fruit.values, Fruit.cherry), Fruit.apple); // wraps
      expect(EnumUtils.next(Fruit.values, Fruit.cherry, wrap: false), isNull);
      expect(EnumUtils.previous(Fruit.values, Fruit.cherry), Fruit.banana);
      expect(EnumUtils.previous(Fruit.values, Fruit.apple), Fruit.cherry); // wraps
      expect(EnumUtils.previous(Fruit.values, Fruit.apple, wrap: false), isNull);
      expect(EnumUtils.next(Fruit.values, Styled.alpha), isNull); // a foreign value is no member
      expect(EnumUtils.next<Fruit>(const [], Fruit.apple), isNull);
    });

    test('predicates and set algebra answer their set math', () {
      expect(EnumUtils.firstWhere(Fruit.values, (v) => v.index > 1), Fruit.cherry);
      expect(EnumUtils.firstWhere(Fruit.values, (v) => v.index > 9), isNull);
      expect(EnumUtils.any(Fruit.values, (v) => v == Fruit.banana), isTrue);
      expect(EnumUtils.every(Fruit.values, (v) => v.index >= 0), isTrue);
      expect(EnumUtils.where(Fruit.values, (v) => v != Fruit.banana), [Fruit.apple, Fruit.cherry]);
      expect(EnumUtils.toSet(Fruit.values), {Fruit.apple, Fruit.banana, Fruit.cherry});
      expect(EnumUtils.contains(Fruit.values, Fruit.apple), isTrue);

      expect(EnumUtils.difference(Fruit.values, [Fruit.banana]), [Fruit.apple, Fruit.cherry]);
      expect(EnumUtils.intersection(Fruit.values, [Fruit.banana, Fruit.cherry]), [Fruit.banana, Fruit.cherry]);
      expect(EnumUtils.union([Fruit.apple], [Fruit.apple, Fruit.banana]), [Fruit.apple, Fruit.banana]);
      expect(EnumUtils.isSorted(Fruit.values), isTrue);
      expect(EnumUtils.isSorted([Fruit.banana, Fruit.apple]), isFalse);
      expect(EnumUtils.sort([Fruit.cherry, Fruit.apple]), [Fruit.apple, Fruit.cherry]);
    });

    test('index math and grouping', () {
      expect(EnumUtils.toIndexMap(Fruit.values)[Fruit.banana], 1);
      expect(EnumUtils.byIndices(Fruit.values)[2], Fruit.cherry);
      expect(EnumUtils.indexDifference(Fruit.apple, Fruit.cherry), 2);
      expect(EnumUtils.areAdjacent(Fruit.apple, Fruit.banana), isTrue);
      expect(EnumUtils.areAdjacent(Fruit.apple, Fruit.cherry), isFalse);
      expect(EnumUtils.min(Fruit.values), Fruit.apple);
      expect(EnumUtils.max(Fruit.values), Fruit.cherry);
      expect(EnumUtils.groupBy(Fruit.values, (v) => v.index % 2), {
        0: [Fruit.apple, Fruit.cherry],
        1: [Fruit.banana],
      });
    });

    test('random answers a member and refuses an empty ring', () {
      final seeded = EnumUtils.random(Fruit.values, Random(1)); // fixed seed: deterministic pick

      expect(Fruit.values.contains(seeded), isTrue);
      expect(EnumUtils.random(Fruit.values, Random(1)), seeded); // same seed, same pick

      expect(() => EnumUtils.random<Fruit>(const []), throwsStateError);
    });

    test('name matching reads contains, case included or not', () {
      expect(EnumUtils.nameMatches(Fruit.banana, 'nan'), isTrue);
      expect(EnumUtils.nameMatches(Fruit.banana, 'NAN'), isFalse);
      expect(EnumUtils.nameMatches(Fruit.banana, 'NAN', caseSensitive: false), isTrue);
      expect(EnumUtils.whereNameContains(Fruit.values, 'AN', caseSensitive: false), [Fruit.banana]);
    });
  });

  group('ListUtils', () {
    test('null guards and safe accessors', () {
      expect(ListUtils.emptyIfNull<int>(null), isEmpty);
      expect(ListUtils.isEmpty<int>(null), isTrue);
      expect(ListUtils.isNotEmpty([1]), isTrue);
      expect(ListUtils.firstOrNull<int>([]), isNull);
      expect(ListUtils.firstOrNull([1, 2]), 1);
      expect(ListUtils.lastOrNull([1, 2]), 2);
      expect(ListUtils.elementAtOrNull([1, 2, 3], 1), 2);
      expect(ListUtils.elementAtOrNull([1, 2, 3], -1), isNull);
      expect(ListUtils.elementAtOrNull([1, 2, 3], 3), isNull);
    });

    test('distinct and distinctBy keep first sightings', () {
      expect(ListUtils.distinct([1, 2, 1, 3]), [1, 2, 3]);
      expect(ListUtils.distinctBy([1, 2, 3], (v) => v % 2), [1, 2]);
    });

    test('chunk splits evenly and refuses a zero step', () {
      expect(ListUtils.chunk([1, 2, 3, 4, 5], 2), [
        [1, 2],
        [3, 4],
        [5],
      ]);
      expect(() => ListUtils.chunk([1], 0), throwsArgumentError);
    });

    test('page slices by page number', () {
      final values = [1, 2, 3, 4, 5];

      expect(ListUtils.page(values, 0, 2), [1, 2]);
      expect(ListUtils.page(values, 2, 2), [5]);
      expect(ListUtils.page(values, 3, 2), isEmpty);
      expect(ListUtils.page(values, -1, 2), isEmpty);
      expect(ListUtils.page(values, 0, 0), isEmpty);
    });

    test('move relocates in a copy and forgives bad indices', () {
      final values = [1, 2, 3];

      expect(ListUtils.move(values, 0, 2), [2, 3, 1]);
      expect(values, [1, 2, 3]); // untouched
      expect(ListUtils.move(values, 0, 9), [1, 2, 3]);
    });

    test('addUnique adds only strangers and remove drops every twin', () {
      final list = [1, 2];

      expect(ListUtils.addUnique(list, 3), [1, 2, 3]);
      expect(ListUtils.addUnique(list, 2), same(list)); // existing value: same list
      expect(ListUtils.remove([1, 2, 1, 3], 1), [2, 3]); // every occurrence, not just the first
    });

    test('groupBy buckets and preserves order inside buckets', () {
      final grouped = ListUtils.groupBy(['aa', 'ab', 'bc'], (s) => s[0]);

      expect(grouped['a'], ['aa', 'ab']);
      expect(grouped['b'], ['bc']);
    });

    test('equals compares row by row', () {
      expect(ListUtils.equals([1, 2], [1, 2]), isTrue);
      expect(ListUtils.equals([1, 2], [2, 1]), isFalse);
      expect(ListUtils.equals([1], [1, 2]), isFalse);
    });

    test('whereNotNull, flatten and reversed', () {
      expect(ListUtils.whereNotNull<int?>([1, null, 2]), [1, 2]);
      expect(
        ListUtils.flatten([
          [1, 2],
          [3],
        ]),
        [1, 2, 3],
      );
      expect(ListUtils.reversed([1, 2, 3]), [3, 2, 1]);
    });
  });

  group('MapUtils', () {
    test('read helpers and copy', () {
      final map = {'a': 1, 'b': 2};

      expect(MapUtils.get(map, 'a'), 1);
      expect(MapUtils.get(map, 'z'), isNull);
      expect(MapUtils.valueOr(map, 'z', 9), 9);
      expect(MapUtils.hasKey(map, 'b'), isTrue);
      expect(MapUtils.hasValue(map, 2), isTrue);
      expect(MapUtils.isEmpty<String, int>(null), isTrue);
      expect(MapUtils.isNotEmpty(map), isTrue);

      final copy = MapUtils.copy(map);
      copy['c'] = 3;

      expect(map.containsKey('c'), isFalse);
    });

    test('merge and mergeAll let later maps win', () {
      expect(MapUtils.merge({'a': 1}, {'a': 2, 'b': 3}), {'a': 2, 'b': 3});
      expect(
        MapUtils.mergeAll([
          {'a': 1},
          {'b': 2},
          {'a': 3},
        ]),
        {'a': 3, 'b': 2},
      );
    });

    test('whereNotNull, where and transforms', () {
      expect(MapUtils.whereNotNull({'a': 1, 'b': null}), {'a': 1});
      expect(MapUtils.where({'a': 1, 'b': 2}, (k, v) => v > 1), {'b': 2});
      expect(MapUtils.mapKeys({'a': 1}, (k) => k.toUpperCase()), {'A': 1});
      expect(MapUtils.mapValues({'a': 1}, (v) => v * 10), {'a': 10});
      expect(MapUtils.stringifyKeys({1: 'x'}), {'1': 'x'});
      expect(MapUtils.fromPairs([('a', 1), ('b', 2)]), {'a': 1, 'b': 2});
    });

    test('path walks nested maps and forgives dead ends', () {
      final nested = {
        'a': {
          'b': {'c': 42},
        },
      };

      expect(MapUtils.path(nested, ['a', 'b', 'c']), 42);
      expect(MapUtils.path(nested, ['a', 'z']), isNull);
      expect(MapUtils.path(nested, []), nested);
    });

    test('queryString URL-encodes keys and values', () {
      expect(MapUtils.queryString({'q': 'a b'}), 'q=a+b');
      expect(MapUtils.queryString({'q': 'a&b=c'}), 'q=a%26b%3Dc');
      expect(MapUtils.queryString({'k ey': 'v&lue=1'}), 'k+ey=v%26lue%3D1');
      expect(MapUtils.queryString({}), '');
    });

    test('equals reads the same rows as equal', () {
      expect(MapUtils.equals({'a': 1}, {'a': 1}), isTrue);
      expect(MapUtils.equals({'a': 1}, {'a': 2}), isFalse);
      expect(MapUtils.equals({'a': 1}, {}), isFalse);
    });
  });

  group('MathUtils', () {
    test('clamp family', () {
      expect(MathUtils.clamp(5, 0, 10), 5);
      expect(MathUtils.clamp(-1, 0, 10), 0);
      expect(MathUtils.clamp(11, 0, 10), 10);
      expect(MathUtils.clampInt(11, 0, 10), 10);
      expect(MathUtils.clampDouble(1.5, 0, 1), 1.0);
    });

    test('between answers inclusive or strict', () {
      expect(MathUtils.between(5, 1, 5), isTrue);
      expect(MathUtils.between(5, 1, 5, inclusive: false), isFalse);
      expect(MathUtils.between(0, 1, 5), isFalse);
    });

    test('lerp walks the line', () {
      expect(MathUtils.lerp(0, 10, 0.5), 5);
      expect(MathUtils.lerp(2, 4, 0), 2);
      expect(MathUtils.lerp(2, 4, 1), 4);
    });

    test('percent is the fraction, fromPercent walks back', () {
      expect(MathUtils.percent(1, 4), 0.25);
      expect(MathUtils.percent(5, 0), 0);
      expect(MathUtils.fromPercent(0.25, 8), 2);
    });

    test('average and median', () {
      expect(MathUtils.average([1, 2, 3]), 2);
      expect(MathUtils.average(<num>[]), 0);
      expect(MathUtils.median([3, 1, 2]), 2);
      expect(MathUtils.median([4, 1, 3, 2]), 2.5);
      expect(MathUtils.median(<num>[]), 0);
    });

    test('divide answers the fallback on zero', () {
      expect(MathUtils.divide(6, 3), 2);
      expect(MathUtils.divide(6, 0), 0);
      expect(MathUtils.divide(6, 0, fallback: -1), -1);
    });

    test('byte and ratio conversions', () {
      expect(MathUtils.bytesToKb(1024), 1);
      expect(MathUtils.bytesToMb(1024 * 1024), 1);
      expect(MathUtils.mbToBytes(1.5), 1572864);
      expect(MathUtils.aspectRatio(1920, 1080), closeTo(1.7777, 0.001));
      expect(MathUtils.aspectRatio(16, 0), 0);
    });

    test('closeTo, sign and abs', () {
      expect(MathUtils.closeTo(1.0000001, 1), isTrue);
      expect(MathUtils.closeTo(1.1, 1), isFalse);
      expect(MathUtils.sign(-3), -1);
      expect(MathUtils.sign(0), 0);
      expect(MathUtils.sign(7), 1);
      expect(MathUtils.abs(-2.5), 2.5);
    });
  });
}
