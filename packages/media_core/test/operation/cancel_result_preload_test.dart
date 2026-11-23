import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/identity/session_id.dart';
import 'package:media_core/src/operation/operation_cancel_token.dart';
import 'package:media_core/src/preload/preload_context.dart';
import 'package:media_core/src/result/result_status.dart';

/// The operation/preload/result leftovers: the cancellation token's run and
/// family semantics, the result status's conservative lookups, and the tiny
/// preload context.
void main() {
  Future<void> beat() => Future<void>.delayed(const Duration(milliseconds: 1));

  group('OperationCancelToken', () {
    test('a fresh token is active and carries nothing', () {
      final token = OperationCancelToken();

      expect(token.isActive, isTrue);
      expect(token.cancelled, isFalse);
      expect(token.isCancelled, isFalse);
      expect(token.hasReason, isFalse);
      expect(token.reason, isNull);
    });

    test('the first cancel wins and speaks its reason on every channel', () async {
      final token = OperationCancelToken();
      final reasons = <Object?>[];
      final subscription = token.onCancel.listen(reasons.add);
      addTearDown(subscription.cancel);
      final futureReasons = <Object?>[];
      unawaited(token.cancelledFuture.then(futureReasons.add));

      expect(token.cancel('the user moved on'), isTrue);
      await beat();

      expect(token.isCancelled, isTrue);
      expect(token.isActive, isFalse);
      expect(token.hasReason, isTrue);
      expect(reasons.single, 'the user moved on');
      expect(futureReasons.single, 'the user moved on');

      expect(token.cancel('again'), isFalse, reason: 'the second cancel changes nothing');
      expect(token.reason, 'the user moved on', reason: 'the first reason stands');
    });

    test('throwIfCancelled names the reason; the typed reads answer what fits', () {
      final token = OperationCancelToken()..cancel(42);

      expect(token.throwIfCancelled, throwsA(isA<OperationCancelledException>()));
      expect(token.checkCancelled(), isTrue);
      expect(token.reasonAs<int>(), 42);
      expect(token.reasonAs<String>(), isNull);
      expect(token.reasonOr<String>('fallback'), 'fallback', reason: '42 is not a String, so the fallback answers');
    });

    test('run refuses a cancelled token; runChecked also refuses a late one', () async {
      final token = OperationCancelToken();

      final value = await token.run(() async => 'delivered');
      expect(value, 'delivered');

      final lateChecked = token..cancel();
      await expectLater(lateChecked.run(() async => 'wasted'), throwsA(isA<OperationCancelledException>()));

      final race = OperationCancelToken();
      final result = race.runChecked(() async {
        race.cancel('too late');
        return 'computed anyway';
      });
      await expectLater(
        result,
        throwsA(isA<OperationCancelledException>()),
        reason: 'a result computed after the cancel is not accepted',
      );
    });

    test('a disposed token refuses to run anything', () async {
      // The second dispose is deliberate: disposing twice must stay harmless.
      final token = OperationCancelToken()
        ..dispose()
        ..dispose();

      expect(token.isDisposed, isTrue);
      expect(() => token.run(() async => 'x'), throwsStateError);
      expect(() => token.runChecked(() async => 'x'), throwsStateError);
      expect(token.child, throwsStateError);
      expect(token.cancel('late'), isFalse, reason: 'a disposed token is not cancellable');
    });

    test('a child follows its parent, never the other way', () async {
      final parent = OperationCancelToken();
      final child = parent.child();

      expect(parent.cancel('parent spoke'), isTrue);
      await beat();

      expect(child.isCancelled, isTrue);
      expect(child.reason, 'parent spoke', reason: 'the reason rides down the family');

      final child2 = parent.child();
      expect(child2.isCancelled, isTrue, reason: 'a child of an already-cancelled parent is born cancelled');

      final independentParent = OperationCancelToken();
      final middle = independentParent.child()..cancel('child spoke');
      expect(middle.isCancelled, isTrue);
      expect(independentParent.isCancelled, isFalse, reason: 'cancellation never climbs up');
    });

    test('waitAndThrow surfaces the exception once cancellation lands', () async {
      final token = OperationCancelToken();
      final waited = token.waitAndThrow();

      token.cancel('stop');
      await expectLater(waited, throwsA(isA<OperationCancelledException>()));
    });
  });

  group('ResultStatus', () {
    test('the built-ins answer success and failure and nothing else', () {
      expect(ResultStatus.values, hasLength(2));
      expect(ResultStatus.success.isSuccess, isTrue);
      expect(ResultStatus.success.isFailure, isFalse);
      expect(ResultStatus.failure.isFailure, isTrue);
      expect(ResultStatus.failure.isSuccess, isFalse);
      expect(ResultStatus.values.first.isBuiltIn, isTrue);
    });

    test('equality rides the value alone', () {
      // The props list carries only `value`: a custom status named
      // differently but valued `success` IS the success status.
      expect(ResultStatus.custom('success'), ResultStatus.success);
      expect(ResultStatus.custom('success').name, 'success');
    });

    test('custom statuses are trimmed and empty ones are refused', () {
      final custom = ResultStatus.custom('  retrying  ');

      expect(custom.value, 'retrying');
      expect(custom.name, 'retrying');
      expect(custom.isBuiltIn, isFalse);
      expect(custom.isCustom, isTrue);
      expect(() => ResultStatus.custom('   '), throwsArgumentError);
    });

    test('fromValue maps unknown values to failure, never to a custom status', () {
      expect(ResultStatus.fromValue('success'), ResultStatus.success);
      expect(ResultStatus.fromValue('  failure  '), ResultStatus.failure);
      expect(ResultStatus.fromValue('mystery'), ResultStatus.failure, reason: 'conservative default');
      expect(ResultStatus.fromValue('mystery').isCustom, isFalse);
    });

    test('json round-trips and refuses non-strings', () {
      expect(ResultStatus.fromJson('success'), ResultStatus.success);
      expect(ResultStatus.success.toJson(), 'success');
      expect(() => ResultStatus.fromJson(7), throwsFormatException);
    });

    test('copyWith renames or revalues, and never to empty', () {
      final renamed = ResultStatus.failure.copyWith(name: 'failed hard');
      expect(renamed.value, 'failure');
      expect(renamed.name, 'failed hard');

      final revalued = ResultStatus.failure.copyWith(value: 'skipped');
      expect(revalued.value, 'skipped');
      expect(revalued.isBuiltIn, isFalse);

      expect(() => ResultStatus.failure.copyWith(value: '  '), throwsArgumentError);
      expect(() => ResultStatus.failure.copyWith(name: ''), throwsArgumentError);
    });
  });

  group('PreloadContext', () {
    test('the context carries who asked for the preload', () {
      const bare = PreloadContext();
      expect(bare.playerId, isNull);
      expect(bare.sessionId, isNull);

      final tagged = PreloadContext(playerId: PlayerId('p1'), sessionId: SessionId('s1'));
      expect(tagged.playerId, PlayerId('p1'));
      expect(tagged.sessionId, SessionId('s1'));
    });
  });
}
