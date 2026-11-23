import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/error/player_error_category.dart';

void main() {
  group('PlayerErrorCategory custom categories', () {
    test('a custom category trims its value and wears it as its name', () {
      final category = PlayerErrorCategory.custom('  drm  ');

      expect(category.value, 'drm');
      expect(category.name, 'drm');
      expect(category.isCustom, isTrue);
      expect(category.isBuiltIn, isFalse);
    });

    test('a blank custom value is rejected before it can exist', () {
      expect(() => PlayerErrorCategory.custom(' '), throwsArgumentError);
    });

    test('a custom category refuses to shadow a built-in value', () {
      expect(() => PlayerErrorCategory.custom('network'), throwsArgumentError);
    });
  });

  group('PlayerErrorCategory lookup', () {
    test('every built-in category resolves back to itself by value', () {
      for (final category in PlayerErrorCategory.values) {
        expect(PlayerErrorCategory.fromValue(category.value), category, reason: '${category.value} must round-trip');
        expect(category.isBuiltIn, isTrue);
      }
    });

    test('an unknown value falls back to the unknown category', () {
      expect(PlayerErrorCategory.fromValue('not-a-category'), PlayerErrorCategory.unknown);
      expect(PlayerErrorCategory.parse('  renderer  '), PlayerErrorCategory.renderer);
    });

    test('tryFromValue answers null for strangers instead of guessing', () {
      expect(PlayerErrorCategory.tryFromValue('geometry'), PlayerErrorCategory.geometry);
      expect(PlayerErrorCategory.tryFromValue('nope'), isNull);
    });

    test('fromJson accepts strings and rejects everything else', () {
      expect(PlayerErrorCategory.fromJson('cache'), PlayerErrorCategory.cache);
      expect(() => PlayerErrorCategory.fromJson(false), throwsFormatException);
    });

    test('isBuiltInValue trims before answering', () {
      expect(PlayerErrorCategory.isBuiltInValue(' playback '), isTrue);
      expect(PlayerErrorCategory.isBuiltInValue('drm'), isFalse);
    });

    test('values answers an unmodifiable list', () {
      final values = PlayerErrorCategory.values;
      expect(() => values.add(PlayerErrorCategory.unknown), throwsUnsupportedError);
    });

    test('the static family getters agree with the per-value flags', () {
      expect(
        PlayerErrorCategory.networkRelatedCategories,
        PlayerErrorCategory.where((category) => category.isNetworkRelated),
      );
      expect(
        PlayerErrorCategory.mediaRelatedCategories,
        PlayerErrorCategory.where((category) => category.isMediaRelated),
      );
      expect(
        PlayerErrorCategory.playbackRelatedCategories,
        PlayerErrorCategory.where((category) => category.isPlaybackRelated),
      );
      expect(
        PlayerErrorCategory.resourceRelatedCategories,
        PlayerErrorCategory.where((category) => category.isResourceRelated),
      );
      expect(
        PlayerErrorCategory.presentationRelatedCategories,
        PlayerErrorCategory.where((category) => category.isPresentationRelated),
      );
      expect(
        PlayerErrorCategory.featureRelatedCategories,
        PlayerErrorCategory.where((category) => category.isFeatureRelated),
      );
    });
  });

  group('PlayerErrorCategory family flags', () {
    test('the network family covers transport, HTTP, auth and security', () {
      expect(PlayerErrorCategory.network.isNetworkRelated, isTrue);
      expect(PlayerErrorCategory.http.isNetworkRelated, isTrue);
      expect(PlayerErrorCategory.authentication.isNetworkRelated, isTrue);
      expect(PlayerErrorCategory.security.isNetworkRelated, isTrue);
      expect(PlayerErrorCategory.source.isNetworkRelated, isFalse);
    });

    test('the media family covers source, decoder, demuxer and media', () {
      expect(PlayerErrorCategory.source.isMediaRelated, isTrue);
      expect(PlayerErrorCategory.decoder.isMediaRelated, isTrue);
      expect(PlayerErrorCategory.demuxer.isMediaRelated, isTrue);
      expect(PlayerErrorCategory.media.isMediaRelated, isTrue);
      expect(PlayerErrorCategory.playback.isMediaRelated, isFalse);
    });

    test('the playback family covers playback, backend and adapter', () {
      expect(PlayerErrorCategory.playback.isPlaybackRelated, isTrue);
      expect(PlayerErrorCategory.backend.isPlaybackRelated, isTrue);
      expect(PlayerErrorCategory.adapter.isPlaybackRelated, isTrue);
      expect(PlayerErrorCategory.network.isPlaybackRelated, isFalse);
    });

    test('resource, presentation and feature families hold their rows', () {
      expect(PlayerErrorCategory.memory.isResourceRelated, isTrue);
      expect(PlayerErrorCategory.bandwidth.isResourceRelated, isTrue);
      expect(PlayerErrorCategory.concurrency.isResourceRelated, isTrue);
      expect(PlayerErrorCategory.renderer.isPresentationRelated, isTrue);
      expect(PlayerErrorCategory.geometry.isPresentationRelated, isTrue);
      expect(PlayerErrorCategory.audio.isFeatureRelated, isTrue);
      expect(PlayerErrorCategory.recording.isFeatureRelated, isTrue);
      expect(PlayerErrorCategory.cache.isFeatureRelated, isTrue);
    });

    test('single-value predicates answer only for their own row', () {
      expect(PlayerErrorCategory.timeout.isTimeout, isTrue);
      expect(PlayerErrorCategory.network.isTimeout, isFalse);
      expect(PlayerErrorCategory.state.isState, isTrue);
      expect(PlayerErrorCategory.internal.isInternal, isTrue);
      expect(PlayerErrorCategory.invalidArgument.isInvalidArgument, isTrue);
      expect(PlayerErrorCategory.unsupported.isUnsupported, isTrue);
      expect(PlayerErrorCategory.lifecycle.isLifecycleRelated, isTrue);
      expect(PlayerErrorCategory.recovery.isRecoveryRelated, isTrue);
      expect(PlayerErrorCategory.fallback.isRecoveryRelated, isTrue);
      expect(PlayerErrorCategory.cache.isRecoveryRelated, isFalse);
      expect(PlayerErrorCategory.unknown.isUnknown, isTrue);
      expect(PlayerErrorCategory.cancellation.isCancellationRelated, isTrue);
      expect(PlayerErrorCategory.cancellation.isCancellation, isTrue);
    });
  });

  group('PlayerErrorCategory value semantics', () {
    test('categories with the same value are equal whatever their name', () {
      final plain = PlayerErrorCategory.custom('drm');
      final renamed = plain.copyWith(name: 'DRM');

      expect(renamed, plain);
      expect(renamed.hashCode, plain.hashCode);
      expect(renamed.isSameAs(plain), isTrue);
      expect(renamed.isDifferentFrom(PlayerErrorCategory.network), isTrue);
    });

    test('categories order themselves by their stable value', () {
      expect(PlayerErrorCategory.cache.compareTo(PlayerErrorCategory.network), isNegative);
      expect(PlayerErrorCategory.audio.compareTo(PlayerErrorCategory.audio), isZero);
    });

    test('copyWith rejects blank results on either field', () {
      const category = PlayerErrorCategory.network;

      expect(() => category.copyWith(value: ' '), throwsArgumentError);
      expect(() => category.copyWith(name: ' '), throwsArgumentError);
    });

    test('toString hands back the stable value', () {
      expect(PlayerErrorCategory.renderer.toString(), 'renderer');
    });
  });
}
