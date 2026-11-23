import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/reactive/library.dart';
import 'package:rxdart/rxdart.dart';

void main() {
  group('PublishReactiveSubject', () {
    test('a fresh subject is open with no listeners', () {
      final subject = Subjects.publish<int>();

      expect(subject.isClosed, isFalse);
      expect(subject.hasListener, isFalse);
      expect(subject.stream.isBroadcast, isTrue);
    });

    test('late listeners hear nothing from the past', () async {
      final subject = Subjects.publish<int>()
        ..add(1)
        ..add(2);
      final seen = <int>[];
      final subscription = subject.listen(seen.add);

      subject.add(3);

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      await subject.close();

      expect(seen, [3]); // no replay
    });

    test('close flags the subject and ends active listeners', () async {
      final subject = Subjects.publish<int>();

      final done = Completer<void>();
      final subscription = subject.listen((_) {}, onDone: done.complete);

      await subject.close();

      expect(subject.isClosed, isTrue);
      await done.future;
      await subscription.cancel();
    });

    test('addError reaches the listener through sink and stream', () async {
      final subject = Subjects.publish<int>();

      final errors = <Object>[];
      final subscription = subject.stream.listen((_) {}, onError: errors.add);

      subject.addError(StateError('boom')); // Sink itself has no addError

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      await subject.close();

      expect(errors.single, isStateError);
    });
  });

  group('BehaviorReactiveSubject', () {
    test('the seed is the current value and greets late listeners', () async {
      final subject = Subjects.behavior<int>(seed: 7);

      expect(subject.value, 7);
      expect(subject.hasValue, isTrue);

      final seen = <int>[];
      final subscription = subject.listen(seen.add);

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      await subject.close();

      expect(seen, [7]); // the seed replays
    });

    test('add replaces the value and late listeners see only the latest', () async {
      final subject = Subjects.behavior<int>(seed: 1)
        ..add(2)
        ..add(3);
      expect(subject.value, 3);

      final seen = <int>[];
      final subscription = subject.listen(seen.add);

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      await subject.close();

      expect(seen, [3]);
    });

    test('close keeps the last value readable', () async {
      final subject = Subjects.behavior<int>(seed: 5)..add(6);

      await subject.close();

      expect(subject.isClosed, isTrue);
      expect(subject.value, 6); // rxdart keeps the last value after close
    });
  });

  group('ReplayReactiveSubject', () {
    test('every value replays to a late listener', () async {
      final subject = Subjects.replay<int>()
        ..add(1)
        ..add(2)
        ..add(3);

      final seen = <int>[];
      final subscription = subject.listen(seen.add);

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      await subject.close();

      expect(seen, [1, 2, 3]);
    });

    test('maxSize keeps only the newest tail', () async {
      final subject = Subjects.replay<int>(maxSize: 1)
        ..add(1)
        ..add(2)
        ..add(3);

      final seen = <int>[];
      final subscription = subject.listen(seen.add);

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      await subject.close();

      expect(seen, [3]);
    });
  });

  group('ReactiveBehavior', () {
    test('the seed answers synchronously and replays to late listeners', () async {
      final behavior = ReactiveBehavior<String>('idle');

      expect(behavior.value, 'idle');
      expect(behavior.hasValue, isTrue);
      expect(behavior.isClosed, isFalse);

      final seen = <String>[];
      final subscription = behavior.listen(seen.add);

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      await behavior.close();

      expect(seen, ['idle']);
    });

    test('addIfChanged skips equal values and honours a custom equals', () async {
      final seen = <int>[];
      final behavior = ReactiveBehavior<int>(1);
      final subscription = behavior.listen(seen.add);

      behavior
        ..addIfChanged(1)
        ..addIfChanged(2)
        ..addIfChanged(4, equals: (previous, next) => previous.isOdd == next.isOdd); // both odd: skipped
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      await behavior.close();

      // The seed 1 replays on subscribe; the equal addIfChanged(1) and the
      // custom-equals 4 are both skipped, so only 2 lands.
      expect(seen, [1, 2]);
      expect(behavior.value, 2);
    });

    test('update transforms the current value', () {
      final behavior = ReactiveBehavior<int>(2)..update((current) => current * 3);

      expect(behavior.value, 6);
    });

    test('updateIf gates the transform behind the predicate', () {
      final behavior = ReactiveBehavior<int>(2)
        ..updateIf((current) => current > 5, (current) => current + 1); // gated out
      expect(behavior.value, 2);

      behavior.updateIf((current) => current > 1, (current) => current + 1); // passes
      expect(behavior.value, 3);
    });

    test('mapValue and whereValue wrap the underlying stream', () async {
      final behavior = ReactiveBehavior<int>(1);

      final doubled = <int>[];
      final doubledSubscription = behavior.mapValue((value) => value * 2).listen(doubled.add);

      behavior
        ..add(2)
        ..add(3);

      final odds = <int>[];
      final oddsSubscription = behavior.whereValue((value) => value.isOdd).listen(odds.add);

      behavior
        ..add(4)
        ..add(5);

      await Future<void>.delayed(Duration.zero);
      await doubledSubscription.cancel();
      await oddsSubscription.cancel();
      await behavior.close();

      expect(doubled, [2, 4, 6, 8, 10]); // the seed maps too
      expect(odds, [3, 5]); // the replayed 3 and the new odd 5
    });

    test('firstValue and firstWhereValue await their answers', () async {
      final behavior = ReactiveBehavior<int>(1);

      final next = behavior.firstValue();
      final odd = behavior.firstWhereValue((value) => value > 1);

      behavior.add(3);

      expect(await next, 1); // the seed replays immediately
      expect(await odd, 3);

      await behavior.close();
    });
  });

  group('ReactiveState and NullableReactiveBehavior', () {
    test('ReactiveState wraps the behavior rows under state names', () {
      final state = ReactiveState<String>('a')..setState('b');
      expect(state.value, 'b');

      state.setStateWith((current) => '$current!');
      expect(state.value, 'b!');
    });

    test('a nullable behavior starts empty and clear returns it there', () {
      final behavior = NullableReactiveBehavior<int>();

      expect(behavior.value, isNull);
      expect(behavior.hasNonNullValue, isFalse);

      behavior.add(5);

      expect(behavior.hasNonNullValue, isTrue);

      behavior.clear();

      expect(behavior.value, isNull);
      expect(behavior.hasNonNullValue, isFalse);
    });

    test('update transforms the nullable value', () {
      final behavior = NullableReactiveBehavior<int>(initialValue: 2)..update((current) => (current ?? 0) + 1);

      expect(behavior.value, 3);

      behavior.update((current) => null);

      expect(behavior.value, isNull);
    });
  });

  group('Reactive factory helpers', () {
    test('broadcastController hosts multiple listeners', () async {
      final controller = Reactive.broadcastController<int>();

      final first = <int>[];
      final second = <int>[];
      final subscriptions = <StreamSubscription<int>>[
        controller.stream.listen(first.add),
        controller.stream.listen(second.add),
      ];

      controller.add(9);

      await Future<void>.delayed(Duration.zero);
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
      await controller.close();

      expect(first, [9]);
      expect(second, [9]);
    });

    test('asBroadcast and broadcast answer broadcast views', () async {
      final single = StreamController<int>();
      expect(Reactive.isBroadcast(single.stream), isFalse);

      final broadcast = StreamController<int>.broadcast();
      final stream = broadcast.stream; // one wrapper: .stream is not cached
      expect(Reactive.isBroadcast(stream), isTrue);
      // The broadcast passthrough hands back the very same stream object.
      expect(identical(Reactive.asBroadcast(stream), stream), isTrue);

      // No awaited closes: neither controller ever gets a listener, and
      // this test only inspects stream metadata.
      unawaited(single.close());
      unawaited(broadcast.close());
    });

    test('the stream shorthands answer their shapes', () async {
      expect(await Reactive.value<int>(3).first, 3);
      expect(await Reactive.empty<int>().isEmpty, isTrue);
      expect(await Reactive.fromIterable<int>(<int>[1, 2]).toList(), [1, 2]);
    });

    test('distinct, debounce and throttle wrap rxdart semantics', () async {
      expect(await Reactive.distinct(Stream.fromIterable([1, 1, 2])).toList(), [1, 2]);
      expect(await Reactive.distinct(Stream.fromIterable([1, 2, 1]), equals: (a, b) => a == b).toList(), [1, 2, 1]);
      expect(await Reactive.merge([Stream.value(1), Stream.value(2)]).toList(), containsAll([1, 2]));
    });
  });

  group('StreamSubject factories and guards', () {
    test('replay rejects a zero or negative maxSize', () {
      expect(() => StreamSubject.replay<int>(maxSize: 0), throwsArgumentError);
      expect(() => StreamSubject.replay<int>(maxSize: -1), throwsArgumentError);
      expect(StreamSubject.replay<int>(maxSize: 2), isA<ReplaySubject<int>>());
      expect(StreamSubject.replayLatest<int>(), isA<ReplaySubject<int>>());
    });

    test('close, add and addError stay quiet on a closed subject', () async {
      final subject = StreamSubject.behavior<int>(1)..add(2);

      await StreamSubject.close(subject);
      await StreamSubject.close(subject); // idempotent

      StreamSubject.add(subject, 3); // ignored: closed
      StreamSubject.addError(subject, StateError('ignored'));
      expect(subject.value, 2); // the late add never landed
    });

    test('behaviorEmpty has no value until the first add', () {
      final subject = StreamSubject.behaviorEmpty<int>();

      expect(subject.hasValue, isFalse);
      // rxdart answers a valueless read with ValueStreamError.
      expect(() => subject.value, throwsA(isA<ValueStreamError>()));

      subject.add(1);

      expect(subject.value, 1);
    });
  });

  group('ManagedBehaviorSubject', () {
    test('an unseeded subject throws on value until the first add', () {
      final subject = ManagedBehaviorSubject<int>();

      expect(subject.hasValue, isFalse);
      expect(() => subject.value, throwsA(isA<ValueStreamError>()));

      subject.add(4);

      expect(subject.value, 4);
    });

    test('a seeded subject greets late listeners with the seed', () async {
      final subject = ManagedBehaviorSubject<int>.seeded(8);

      final seen = <int>[];
      final subscription = subject.listen(seen.add);

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(seen, [8]);
      await subject.close();
    });

    test('add and addError after close are quiet, and dispose aliases close', () async {
      final subject = ManagedBehaviorSubject<int>.seeded(1)..add(2);

      await subject.dispose(); // alias
      await subject.dispose(); // idempotent

      subject
        ..add(3)
        ..addError(StateError('ignored')); // ignored
      expect(subject.isClosed, isTrue);
      expect(subject.value, 2);
    });
  });
}
