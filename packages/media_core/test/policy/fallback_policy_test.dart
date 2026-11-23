import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/policy/playback/fallback_policy.dart';

void main() {
  group('the gates', () {
    test('a disabled policy closes every door', () {
      const policy = FallbackPolicy(enabled: false);

      expect(policy.canFallback(), isFalse);
      expect(policy.canFallbackBackend(), isFalse);
      expect(policy.canFallbackLine(), isFalse);
      expect(policy.canFallbackQuality(), isFalse);
      expect(policy.fallbackOrder, isEmpty);
    });

    test('a policy with no attempts left cannot start', () {
      expect(const FallbackPolicy(maxFallbackAttempts: 0).canFallback(), isFalse);
      expect(const FallbackPolicy(maxFallbackAttempts: 1).canFallback(), isTrue);
    });

    test('each door answers for itself under an enabled policy', () {
      const policy = FallbackPolicy(allowBackendFallback: false, allowQualityFallback: false);

      expect(policy.canFallback(), isTrue);
      expect(policy.canFallbackBackend(), isFalse);
      expect(policy.canFallbackLine(), isTrue);
      expect(policy.canFallbackQuality(), isFalse);
    });

    test('isAllowed reads the same doors by type', () {
      const policy = FallbackPolicy(allowLineFallback: false);

      expect(policy.isAllowed(FallbackType.backend), isTrue);
      expect(policy.isAllowed(FallbackType.line), isFalse);
      expect(policy.isAllowed(FallbackType.quality), isTrue);

      expect(const FallbackPolicy(enabled: false).isAllowed(FallbackType.line), isFalse);
    });
  });

  group('the order', () {
    test('the default prefers the line, then quality, then backend', () {
      expect(const FallbackPolicy().fallbackOrder, [FallbackType.line, FallbackType.quality, FallbackType.backend]);
    });

    test('a backend preference puts the backend first, over the line', () {
      expect(const FallbackPolicy(preferBackendFallback: true).fallbackOrder, [
        FallbackType.backend,
        FallbackType.line,
        FallbackType.quality,
      ]);
    });

    test('a refused type never leads, and the order only carries allowed types', () {
      const policy = FallbackPolicy(preferBackendFallback: true, allowBackendFallback: false);

      expect(policy.fallbackOrder, [
        FallbackType.line,
        FallbackType.quality,
      ]); // the backend was asked for but is not allowed

      expect(
        const FallbackPolicy(
          allowBackendFallback: false,
          allowLineFallback: false,
          allowQualityFallback: false,
        ).fallbackOrder,
        isEmpty,
      ); // every door closed: no order at all
    });
  });

  group('the copy', () {
    test('copyWith changes only the named fields', () {
      final policy = const FallbackPolicy().copyWith(
        enabled: false,
        maxFallbackAttempts: 7,
        preferBackendFallback: true,
      );

      expect(policy.enabled, isFalse);
      expect(policy.maxFallbackAttempts, 7);
      expect(policy.preferBackendFallback, isTrue);
      expect(policy.allowBackendFallback, isTrue); // the untouched keep their value
      expect(policy.preferLineFallback, isTrue);
      expect(policy.downgradeQualityOnFailure, isTrue);
      expect(policy.stopAfterSuccessfulFallback, isTrue);
    });
  });
}
