import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/fallback/backend_fallback.dart';
import 'package:media_core/src/fallback/backend_fallback_state.dart';
import 'package:media_core/src/fallback/line_fallback.dart';
import 'package:media_core/src/fallback/line_fallback_state.dart';
import 'package:media_core/src/fallback/quality_fallback.dart';
import 'package:media_core/src/fallback/quality_fallback_state.dart';

/// The three fallback coordinators: thin drivers over the state machines the
/// state suite already pins. What is left at this layer is the run loop —
/// draining the pool, spending a live run, and not corrupting a run that has
/// already ended — plus the dispose guard.
void main() {
  group('BackendFallback', () {
    test('start opens the run and records the in-use engine without touching the pool', () {
      final coordinator = BackendFallback()..start(<String>['engine-b', 'engine-c'], currentBackend: 'engine-a');

      expect(coordinator.state.active, isTrue);
      expect(coordinator.currentBackend, 'engine-a');
      expect(coordinator.candidates, <String>[
        'engine-b',
        'engine-c',
      ], reason: 'the pool is the source of truth: excluding the in-use engine is the caller’s job');
      expect(coordinator.canFallback, isTrue);
    });

    test('next hands the pool head and drains it', () {
      final coordinator = BackendFallback()..start(<String>['engine-a', 'engine-b']);

      expect(coordinator.next(), 'engine-a');
      expect(coordinator.candidates, <String>['engine-b']);
      expect(coordinator.state.attempt, 1);
      expect(coordinator.currentBackend, 'engine-a');
    });

    test('a failed attempt keeps the run alive; draining the tail spends it', () {
      final coordinator = BackendFallback()
        ..start(<String>['engine-a', 'engine-b'])
        ..next()
        ..markFailed();
      expect(coordinator.state.active, isTrue, reason: 'the caller must still be able to advance');

      expect(coordinator.next(), 'engine-b');
      coordinator.markFailed();

      expect(coordinator.next(), isNull);
      expect(coordinator.state.exhausted, isTrue);
      expect(coordinator.state.active, isFalse);
      expect(coordinator.canFallback, isFalse);
    });

    test('a completed run answers next with null and keeps its success', () {
      final coordinator = BackendFallback()
        ..start(<String>['engine-a'])
        ..next()
        ..complete();

      expect(coordinator.next(), isNull);
      expect(coordinator.state.completed, isTrue, reason: 'asking for a next backend must not bury the success');
      expect(coordinator.state.exhausted, isFalse);
    });

    test('an idle machine answers next with null and stays idle', () {
      final coordinator = BackendFallback();

      expect(coordinator.next(), isNull);
      expect(coordinator.state, const BackendFallbackState.initial());
    });

    test('reset returns a spent run to idle', () {
      final coordinator = BackendFallback()
        ..start(<String>['engine-a'])
        ..next()
        ..markFailed()
        ..next()
        ..reset();

      expect(coordinator.state, const BackendFallbackState.initial());
    });

    test('dispose seals every action and double dispose is quiet', () async {
      final coordinator = BackendFallback();

      await coordinator.dispose();
      await coordinator.dispose();

      expect(() => coordinator.start(<String>['engine-a']), throwsStateError);
      expect(coordinator.next, throwsStateError);
      expect(coordinator.markFailed, throwsStateError);
      expect(coordinator.complete, throwsStateError);
      expect(coordinator.reset, throwsStateError);
    });
  });

  group('LineFallback', () {
    test('start opens the run; the pool head is handed out and drained', () {
      final coordinator = LineFallback()..start(<String>['line-a', 'line-b'], currentLine: 'line-0');

      expect(coordinator.currentLine, 'line-0');
      expect(coordinator.next(), 'line-a');
      expect(coordinator.candidates, <String>['line-b']);
      expect(coordinator.state.attempt, 1);
    });

    test('a failed attempt advances, and an empty pool spends a live run', () {
      final coordinator = LineFallback()
        ..start(<String>['line-a'])
        ..next()
        ..markFailed();

      expect(coordinator.next(), isNull);
      expect(coordinator.state.exhausted, isTrue);
      expect(coordinator.canFallback, isFalse);
    });

    test('a completed run answers next with null and keeps its success', () {
      final coordinator = LineFallback()
        ..start(<String>['line-a'])
        ..next()
        ..complete();

      expect(coordinator.next(), isNull);
      expect(coordinator.state.completed, isTrue);
      expect(coordinator.state.exhausted, isFalse);
    });

    test('an idle machine answers next with null and stays idle', () {
      final coordinator = LineFallback();

      expect(coordinator.next(), isNull);
      expect(coordinator.state, const LineFallbackState.initial());
    });

    test('reset returns a spent run to idle', () {
      final coordinator = LineFallback()
        ..start(<String>['line-a'])
        ..next()
        ..markFailed()
        ..next()
        ..reset();

      expect(coordinator.state, const LineFallbackState.initial());
    });

    test('dispose seals every action and double dispose is quiet', () async {
      final coordinator = LineFallback();

      await coordinator.dispose();
      await coordinator.dispose();

      expect(() => coordinator.start(<String>['line-a']), throwsStateError);
      expect(coordinator.next, throwsStateError);
      expect(coordinator.markFailed, throwsStateError);
    });
  });

  group('QualityFallback', () {
    test('start opens the run; the pool head is handed out and drained', () {
      final coordinator = QualityFallback()..start(<String>['1080p', '720p'], currentQuality: '4k');

      expect(coordinator.currentQuality, '4k');
      expect(coordinator.next(), '1080p');
      expect(coordinator.candidates, <String>['720p']);
      expect(coordinator.state.attempt, 1);
    });

    test('a failed attempt advances, and an empty pool spends a live run', () {
      final coordinator = QualityFallback()
        ..start(<String>['1080p'])
        ..next()
        ..markFailed();

      expect(coordinator.next(), isNull);
      expect(coordinator.state.exhausted, isTrue);
      expect(coordinator.canFallback, isFalse);
    });

    test('a completed run answers next with null and keeps its success', () {
      final coordinator = QualityFallback()
        ..start(<String>['1080p'])
        ..next()
        ..complete();

      expect(coordinator.next(), isNull);
      expect(coordinator.state.completed, isTrue);
      expect(coordinator.state.exhausted, isFalse);
    });

    test('an idle machine answers next with null and stays idle', () {
      final coordinator = QualityFallback();

      expect(coordinator.next(), isNull);
      expect(coordinator.state, const QualityFallbackState.initial());
    });

    test('reset returns a spent run to idle', () {
      final coordinator = QualityFallback()
        ..start(<String>['1080p'])
        ..next()
        ..markFailed()
        ..next()
        ..reset();

      expect(coordinator.state, const QualityFallbackState.initial());
    });

    test('dispose seals every action and double dispose is quiet', () async {
      final coordinator = QualityFallback();

      await coordinator.dispose();
      await coordinator.dispose();

      expect(() => coordinator.start(<String>['1080p']), throwsStateError);
      expect(coordinator.next, throwsStateError);
      expect(coordinator.complete, throwsStateError);
    });
  });
}
