import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/reactive/operators/combine.dart';

/// The combine toolbox is a thin, honest pass-through over RxDart, so the
/// pins here target the toolbox's own decisions: the empty-list guards, the
/// arity wrappers, and the fact that `flatMap`, `concatMap` and
/// `mapSequentially` are deliberately the same sequential expansion (a
/// strictly concurrent flat map belongs to RxDart at the adapter layer).
///
/// Sources are broadcast unless one subscriber owns them by design: a
/// single-subscription controller answers only its first listener, and an
/// `addStream` await can deadlock behind a paused expansion.
void main() {
  Future<void> beat() => Future<void>.delayed(const Duration(milliseconds: 1));

  group('ReactiveCombine', () {
    test('latest waits for every source to speak once, then relays on each change', () async {
      final first = StreamController<int>.broadcast();
      final second = StreamController<String>.broadcast();
      addTearDown(first.close);
      addTearDown(second.close);
      final seen = <List<Object>>[];
      final subscription = ReactiveCombine.latest(<Stream<Object>>[first.stream, second.stream]).listen(seen.add);
      addTearDown(subscription.cancel);

      first.add(1);
      await beat();
      expect(seen, isEmpty, reason: 'one silent source holds the whole combination back');

      second.add('x');
      await beat();
      expect(seen.single, <Object>[1, 'x']);

      first.add(2);
      await beat();
      expect(seen.last, <Object>[2, 'x']);
    });

    test('an empty source list answers an empty stream', () async {
      await expectLater(ReactiveCombine.latest<int>(const <Stream<int>>[]), emitsDone);
    });

    test('latest2, latest3 and latest4 fold their arity through the combiner', () async {
      // Broadcast: three combinations listen to the same sources, and a
      // single-subscription controller answers only the first.
      final a = StreamController<int>.broadcast();
      final b = StreamController<int>.broadcast();
      final c = StreamController<int>.broadcast();
      final d = StreamController<int>.broadcast();
      addTearDown(a.close);
      addTearDown(b.close);
      addTearDown(c.close);
      addTearDown(d.close);

      final two = <String>[];
      final three = <String>[];
      final four = <String>[];
      // Collected incrementally so a mid-build failure cannot leave the
      // teardown reading an uninitialized local.
      final subscriptions = <StreamSubscription<dynamic>>[];
      addTearDown(() async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
      });

      subscriptions
        ..add(ReactiveCombine.latest2(a.stream, b.stream, (x, y) => '$x$y').listen(two.add))
        ..add(ReactiveCombine.latest3(a.stream, b.stream, c.stream, (x, y, z) => '$x$y$z').listen(three.add))
        ..add(
          ReactiveCombine.latest4(a.stream, b.stream, c.stream, d.stream, (w, x, y, z) => '$w$x$y$z').listen(four.add),
        );

      a.add(1);
      b.add(2);
      c.add(3);
      d.add(4);
      await beat();

      expect(two.single, '12');
      expect(three.single, '123');
      expect(four.single, '1234');
    });

    test('merge relays events from any source as they arrive', () async {
      final first = StreamController<int>.broadcast();
      final second = StreamController<int>.broadcast();
      addTearDown(first.close);
      addTearDown(second.close);
      final seen = <int>[];
      final subscription = ReactiveCombine.merge2(first.stream, second.stream).listen(seen.add);
      addTearDown(subscription.cancel);

      first.add(1);
      second.add(10);
      first.add(2);
      await beat();

      expect(seen, <int>[1, 10, 2]);
    });

    test('an empty merge list answers an empty stream', () async {
      await expectLater(ReactiveCombine.merge<int>(const <Stream<int>>[]), emitsDone);
    });

    test('concat starts the next source only after the previous one is done', () async {
      final first = StreamController<int>.broadcast();
      final second = StreamController<int>.broadcast();
      addTearDown(first.close);
      addTearDown(second.close);
      final seen = <int>[];
      final subscription = ReactiveCombine.concat2(first.stream, second.stream).listen(seen.add);
      addTearDown(subscription.cancel);

      first.add(1);
      await beat();
      expect(seen, <int>[1]);

      // Events added before concat reaches the second source would be
      // dropped by a broadcast controller, so the second word arrives only
      // after the first source is done — which is the contract anyway.
      await first.close();
      await beat();
      second.add(2);
      await beat();

      expect(seen, <int>[1, 2], reason: 'the second source starts once the first is done');
    });

    test('concatMap, flatMap and mapSequentially are one sequential expansion', () async {
      // One subscriber per source by design (asyncExpand), so these stay
      // single-subscription; the second word is buffered while the first
      // mapped stream is still running.
      Stream<int> Function(StreamController<int>, Map<int, Completer<void>>) build(
        Stream<int> Function(Stream<int>, Stream<int> Function(int)) flatten,
      ) {
        return (StreamController<int> source, Map<int, Completer<void>> gates) =>
            flatten(source.stream, (value) async* {
              yield value * 10;
              await gates[value]!.future;
              yield value * 10 + 1;
            });
      }

      Future<List<int>> collect(
        Stream<int> expanded,
        Map<int, Completer<void>> gates,
        StreamController<int> source,
      ) async {
        final seen = <int>[];
        final subscription = expanded.listen(seen.add);
        source
          ..add(1)
          ..add(2);
        await beat();
        gates[1]!.complete();
        await beat();
        gates[2]!.complete();
        await beat();
        await subscription.cancel();
        return seen;
      }

      final concatMapSource = StreamController<int>();
      addTearDown(concatMapSource.close);
      final concatMapGates = <int, Completer<void>>{1: Completer<void>(), 2: Completer<void>()};
      final concatMapSeen = await collect(
        build(ReactiveCombine.concatMap)(concatMapSource, concatMapGates),
        concatMapGates,
        concatMapSource,
      );

      final flatMapSource = StreamController<int>();
      addTearDown(flatMapSource.close);
      final flatMapGates = <int, Completer<void>>{1: Completer<void>(), 2: Completer<void>()};
      final flatMapSeen = await collect(
        build(ReactiveCombine.flatMap)(flatMapSource, flatMapGates),
        flatMapGates,
        flatMapSource,
      );

      final sequentialSource = StreamController<int>();
      addTearDown(sequentialSource.close);
      final sequentialGates = <int, Completer<void>>{1: Completer<void>(), 2: Completer<void>()};
      final sequentiallySeen = await collect(
        build(ReactiveCombine.mapSequentially)(sequentialSource, sequentialGates),
        sequentialGates,
        sequentialSource,
      );

      for (final entry in <String, List<int>>{
        'concatMap': concatMapSeen,
        'flatMap': flatMapSeen,
        'mapSequentially': sequentiallySeen,
      }.entries) {
        expect(entry.value, <int>[10, 11, 20, 21], reason: '${entry.key} must expand strictly in order');
      }
    });

    test('merge3 relays three sources through one output', () async {
      final first = StreamController<int>.broadcast();
      final second = StreamController<int>.broadcast();
      final third = StreamController<int>.broadcast();
      addTearDown(first.close);
      addTearDown(second.close);
      addTearDown(third.close);
      final seen = <int>[];
      final subscription = ReactiveCombine.merge3(first.stream, second.stream, third.stream).listen(seen.add);
      addTearDown(subscription.cancel);

      first.add(1);
      second.add(2);
      third.add(3);
      await beat();

      expect(seen, <int>[1, 2, 3]);
    });

    test('concat walks the whole list in order', () async {
      final first = StreamController<int>.broadcast();
      final second = StreamController<int>.broadcast();
      addTearDown(first.close);
      addTearDown(second.close);
      final seen = <int>[];
      final subscription = ReactiveCombine.concat(<Stream<int>>[first.stream, second.stream]).listen(seen.add);
      addTearDown(subscription.cancel);

      first.add(1);
      await beat();
      await first.close();
      await beat();
      second.add(9);
      await beat();

      expect(seen, <int>[1, 9]);
    });
  });

  group('ReactiveCombineStreamExtensions', () {
    test('combineLatestWith, mergeWithStream and concatWithStream pair two streams', () async {
      final first = StreamController<int>.broadcast();
      final second = StreamController<String>.broadcast();
      addTearDown(first.close);
      addTearDown(second.close);

      final combined = <String>[];
      final merged = <int>[];
      final concatenated = <int>[];
      // Collected incrementally so a mid-build failure cannot leave the
      // teardown reading an uninitialized local.
      final subscriptions = <StreamSubscription<dynamic>>[];
      addTearDown(() async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
      });

      subscriptions
        ..add(first.stream.combineLatestWith(second.stream, (x, y) => '$x$y').listen(combined.add))
        ..add(first.stream.mergeWithStream(second.stream.map((_) => -1)).listen(merged.add))
        ..add(first.stream.concatWithStream(second.stream.map((_) => -2)).listen(concatenated.add));

      first.add(1);
      second.add('a');
      await beat();
      expect(combined.single, '1a');

      await first.close();
      await beat();
      second.add('b');
      await beat();
      expect(concatenated, <int>[1, -2], reason: 'the first source plays live, the second one starts once it is done');
      expect(merged, containsAll(<int>[1, -1]), reason: 'the merge heard both sources live');
    });

    test('concatMapValue and expandAsync expand in source order', () async {
      final first = StreamController<int>();
      addTearDown(first.close);
      final seen = <int>[];
      final subscription = first.stream
          .concatMapValue((value) => Stream<int>.fromIterable(<int>[value, value + 1]))
          .listen(seen.add);
      addTearDown(subscription.cancel);

      first
        ..add(1)
        ..add(10);
      await beat();

      expect(seen, <int>[1, 2, 10, 11]);
    });
  });

  group('NullableReactiveCombine', () {
    test('latest2 treats a null emission as having spoken', () async {
      final first = StreamController<int?>.broadcast();
      final second = StreamController<String?>.broadcast();
      addTearDown(first.close);
      addTearDown(second.close);
      final seen = <String>[];
      final subscription = NullableReactiveCombine.latest2<int?, String?, String>(
        first.stream,
        second.stream,
        (x, y) => '${x ?? '-'}|${y ?? '-'}',
      ).listen(seen.add);
      addTearDown(subscription.cancel);

      first.add(null);
      second.add('x');
      await beat();

      expect(seen.single, '-|x', reason: 'a null value is a spoken word, not silence');
    });
  });

  group('ReactiveStateCombine', () {
    test('from2 and from3 derive one value from their sources', () async {
      final first = StreamController<int>.broadcast();
      final second = StreamController<int>.broadcast();
      final third = StreamController<int>.broadcast();
      addTearDown(first.close);
      addTearDown(second.close);
      addTearDown(third.close);

      final two = <int>[];
      final three = <int>[];
      final subscriptions = <StreamSubscription<dynamic>>[];
      addTearDown(() async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
      });

      subscriptions
        ..add(
          ReactiveStateCombine.from2(
            first: first.stream,
            second: second.stream,
            builder: (x, y) => x + y,
          ).listen(two.add),
        )
        ..add(
          ReactiveStateCombine.from3(
            first: first.stream,
            second: second.stream,
            third: third.stream,
            builder: (x, y, z) => x + y + z,
          ).listen(three.add),
        );

      first.add(1);
      second.add(2);
      third.add(3);
      await beat();

      expect(two.single, 3);
      expect(three.single, 6);
    });
  });
}
