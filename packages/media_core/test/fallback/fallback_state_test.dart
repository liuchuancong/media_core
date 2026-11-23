import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/fallback/backend_fallback_state.dart';
import 'package:media_core/src/fallback/fallback_context.dart';
import 'package:media_core/src/fallback/fallback_manager.dart';
import 'package:media_core/src/fallback/fallback_reason.dart';
import 'package:media_core/src/fallback/fallback_result.dart';
import 'package:media_core/src/fallback/line_fallback_state.dart';
import 'package:media_core/src/fallback/quality_fallback_state.dart';

void main() {
  group('the backend ladder', () {
    test('a failed attempt leaves the next backend reachable', () {
      var state = const BackendFallbackState.initial().start(candidates: ['kit', 'native', 'fvp']);

      state = state.select('kit');
      expect(state.attempt, 1);
      expect(state.candidates, ['native', 'fvp']);

      state = state.markFailed();
      expect(state.active, isTrue); // the ladder keeps climbing
      expect(state.canFallback, isTrue);
      expect(state.nextBackend, 'native');

      state = state.select('native');
      expect(state.nextBackend, 'fvp');
      state = state.markFailed();
      state = state.select('fvp');
      state = state.markFailed();
      expect(state.canFallback, isFalse); // the pool is spent
      expect(state.exhausted, isTrue);
      expect(state.attempt, 3);
      expect(state.currentBackend, 'fvp'); // the failed one stays named
    });

    test('a success ends the ladder and freezes it', () {
      var state = const BackendFallbackState.initial().start(candidates: ['kit', 'native']);
      state = state.select('kit');
      state = state.complete();

      expect(state.completed, isTrue);
      expect(state.canFallback, isFalse);
      expect(state.select('native').attempt, state.attempt); // the frozen ladder does not move
      expect(state.markFailed().exhausted, isFalse);
    });

    test('a pool empty from the start is born exhausted', () {
      final state = const BackendFallbackState.initial().start(candidates: []);

      expect(state.exhausted, isTrue);
      expect(state.active, isTrue);
      expect(state.nextBackend, isNull);
    });

    test('the state survives a map round trip and tolerates junk', () {
      final state = const BackendFallbackState.initial()
          .start(candidates: ['kit', 'native'], currentBackend: 'kit')
          .select('kit');

      final restored = BackendFallbackState.fromMap(state.toMap());
      expect(restored, state);

      final junk = BackendFallbackState.fromMap(const {
        'candidates': ['kit', 42, null],
        'attempt': 'not a number',
        'active': 'yes',
      });
      expect(junk.candidates, ['kit']); // the non-strings dropped
      expect(junk.attempt, 0); // a malformed number falls to the idle default
      expect(junk.active, isFalse); // a malformed flag falls to the idle default
    });
  });

  group('the line ladder', () {
    test('a failed attempt leaves the next line reachable', () {
      var state = const LineFallbackState.initial().start(
        candidates: ['cdn-a', 'cdn-b'],
        currentLine: 'cdn-main', // the line in use leaves the pool
      );

      expect(state.candidates, ['cdn-a', 'cdn-b']);
      state = state.select('cdn-a');
      state = state.markFailed();
      state = state.select('cdn-b');
      state = state.markFailed();

      expect(state.canFallback, isFalse);
      expect(state.attempt, 2);
    });
  });

  group('the quality ladder', () {
    test('a failed attempt leaves the next quality reachable', () {
      var state = const QualityFallbackState.initial().start(candidates: ['1080p', '720p', '480p']);

      state = state.select('1080p');
      state = state.markFailed();
      expect(state.nextQuality, '720p');
      state = state.select('720p');
      state = state.markFailed();
      state = state.select('480p');
      state = state.markFailed();

      expect(state.exhausted, isTrue);
      expect(state.attempt, 3);
      expect(state.currentQuality, '480p');
    });
  });

  group('the manager and its papers', () {
    test('the manager holds a context and refuses a disposed write', () async {
      final manager = FallbackManager();
      expect(manager.isActive, isFalse);

      const context = FallbackContext(reason: FallbackReason.network(), message: 'wifi lost');
      manager.start(context);
      expect(manager.isActive, isTrue);
      expect(manager.context, same(context));

      manager.complete();
      expect(manager.isActive, isFalse);

      await manager.dispose();
      expect(() => manager.start(context), throwsStateError);
      expect(() => manager.success(reason: const FallbackReason.timeout(), target: 'cdn-b'), throwsStateError);
    });

    test('a success carries its target, a failure never does', () {
      const success = FallbackResult.success(reason: FallbackReason.line(), target: 'cdn-b');
      expect(success.successful, isTrue);
      expect(success.hasTarget, isTrue);
      expect(success.target, 'cdn-b');

      const failure = FallbackResult.failure(reason: FallbackReason.timeout(), message: 'no line left');
      expect(failure.failed, isTrue);
      expect(failure.target, isNull); // a failure has no target to name
      expect(failure.hasMessage, isTrue);

      expect(const FallbackResult.failure(reason: FallbackReason.unknown()).hasMessage, isFalse);
    });

    test('the context keeps its ids and reads back from its map', () {
      const context = FallbackContext(
        reason: FallbackReason.decoder(),
        message: 'codec refused',
        metadata: {'track': 'video'},
      );

      expect(context.hasMessage, isTrue);
      expect(context.hasOperation, isFalse);
      expect(context.hasMetadata, isTrue);

      final map = context.toMap();
      expect(map['message'], 'codec refused');
      expect((map['metadata'] as Map)['track'], 'video');
    });
  });
}
