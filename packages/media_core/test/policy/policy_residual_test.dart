import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/policy/playback/playback_policy.dart';
import 'package:media_core/src/policy/playback/preload_policy.dart';
import 'package:media_core/src/policy/playback/recovery_policy.dart';
import 'package:media_core/src/policy/playback/visibility_policy.dart';
import 'package:media_core/src/policy/resource/cache_policy.dart';
import 'package:media_core/src/policy/resource/concurrency_policy.dart';
import 'package:media_core/src/policy/resource/memory_policy.dart';
import 'package:media_core/src/policy/resource/thermal_policy.dart';
import 'package:media_core/src/policy/session/audio_policy.dart';
import 'package:media_core/src/policy/session/lifecycle_policy.dart';
import 'package:media_core/src/policy/session/player_policy.dart';
import 'package:media_core/src/policy/session/policy_context.dart';

void main() {
  group('PlaybackPolicy', () {
    test('forward seek rides the seek flag alone', () {
      const policy = PlaybackPolicy(allowBackwardSeek: false);

      expect(policy.canSeekForward, isTrue);
    });

    test('backward seek needs both the seek and backward flags', () {
      const both = PlaybackPolicy();
      const seekOnly = PlaybackPolicy(allowBackwardSeek: false);
      const neither = PlaybackPolicy(allowSeek: false);

      expect(both.canSeekBackward, isTrue);
      expect(seekOnly.canSeekBackward, isFalse); // the seek gate comes first
      expect(neither.canSeekBackward, isFalse);
    });

    test('defaults answer autoplay on and buffering pass-through', () {
      const policy = PlaybackPolicy();

      expect(policy.autoPlay, isTrue);
      expect(policy.loop, isFalse);
      expect(policy.pauseOnBuffering, isFalse);
      expect(policy.resumeAfterBuffering, isTrue);
      expect(policy.startPosition, isNull);
      expect(policy.maxSeekSeconds, const Duration(seconds: 30));
    });

    test('copyWith replaces only the named slots', () {
      const policy = PlaybackPolicy(autoPlay: false, loop: true, startPosition: Duration.zero);

      final edited = policy.copyWith(loop: false);

      expect(edited.autoPlay, isFalse);
      expect(edited.loop, isFalse);
      expect(edited.startPosition, Duration.zero); // untouched slot survives
    });
  });

  group('PreloadPolicy', () {
    test('canPreload counts seats against the cap', () {
      const policy = PreloadPolicy();

      expect(policy.canPreload(0), isTrue);
      expect(policy.canPreload(1), isTrue);
      expect(policy.canPreload(2), isFalse); // the cap itself is full
    });

    test('a disabled policy refuses regardless of seats', () {
      const policy = PreloadPolicy(enabled: false, maxPreloadedPlayers: 5);

      expect(policy.canPreload(0), isFalse);
    });

    test('defaults warm both tracks with background preload off', () {
      const policy = PreloadPolicy();

      expect(policy.enabled, isTrue);
      expect(policy.warmup, isTrue);
      expect(policy.preloadAudio, isTrue);
      expect(policy.preloadVideo, isTrue);
      expect(policy.allowBackgroundPreload, isFalse);
      expect(policy.preloadDuration, const Duration(seconds: 5));
    });
  });

  group('RecoveryPolicy', () {
    test('canRetry counts retries against the budget', () {
      const policy = RecoveryPolicy();

      expect(policy.canRetry(0), isTrue);
      expect(policy.canRetry(2), isTrue);
      expect(policy.canRetry(3), isFalse); // budget spent
    });

    test('a disabled policy refuses retries and fallback together', () {
      const policy = RecoveryPolicy(enabled: false);

      expect(policy.canRetry(0), isFalse);
      expect(policy.canFallback(), isFalse);
    });

    test('linear mode answers the base delay capped at the ceiling', () {
      const policy = RecoveryPolicy(exponentialBackoff: false);

      expect(policy.getRetryDelay(0), const Duration(seconds: 2));
      expect(policy.getRetryDelay(3), const Duration(seconds: 2)); // no growth without backoff
    });

    test('a base delay above the ceiling is capped even in linear mode', () {
      const policy = RecoveryPolicy(exponentialBackoff: false, retryDelay: Duration(minutes: 2));

      expect(policy.getRetryDelay(1), const Duration(seconds: 30));
    });

    test('exponential mode doubles per retry until the ceiling bites', () {
      const policy = RecoveryPolicy();

      expect(policy.getRetryDelay(1), const Duration(seconds: 4)); // 2x
      expect(policy.getRetryDelay(2), const Duration(seconds: 8)); // 4x
      expect(policy.getRetryDelay(3), const Duration(seconds: 16)); // 8x
      expect(policy.getRetryDelay(4), const Duration(seconds: 30)); // 32x capped
      expect(policy.getRetryDelay(100), const Duration(seconds: 30)); // huge count stays capped
    });

    test('retry zero gets the base delay even in exponential mode', () {
      const policy = RecoveryPolicy();

      expect(policy.getRetryDelay(0), const Duration(seconds: 2));
    });

    test('fallback answers only when the policy is enabled', () {
      const on = RecoveryPolicy();
      const off = RecoveryPolicy(enabled: false);

      expect(on.canFallback(), isTrue);
      expect(off.canFallback(), isFalse);
    });
  });

  group('VisibilityPolicy', () {
    test('the threshold is a strict lower bound below the level', () {
      const policy = VisibilityPolicy();

      expect(policy.isInvisible(0.04), isTrue);
      expect(policy.isInvisible(0.05), isFalse); // exactly at the line is visible
      expect(policy.isInvisible(0.5), isFalse);
    });

    test('a disabled visibility policy never calls anything invisible', () {
      const policy = VisibilityPolicy(enabled: false);

      expect(policy.isInvisible(0), isFalse);
    });

    test('pause and release decisions require the policy to be enabled', () {
      const on = VisibilityPolicy();
      const off = VisibilityPolicy(enabled: false, releaseWhenInvisible: true);

      expect(on.shouldPauseInvisible(), isTrue);
      expect(off.shouldPauseInvisible(), isFalse);
      expect(off.shouldReleaseInvisible(), isFalse);
      expect(const VisibilityPolicy(releaseWhenInvisible: true).shouldReleaseInvisible(), isTrue);
    });

    test('single-player mode only admits a player when none is active', () {
      const single = VisibilityPolicy(allowMultipleVisiblePlayers: false);

      expect(single.canRemainActive(0), isTrue);
      expect(single.canRemainActive(1), isFalse);
    });

    test('multi-player mode counts seats below the max', () {
      const multi = VisibilityPolicy();

      expect(multi.canRemainActive(1), isTrue);
      expect(multi.canRemainActive(2), isFalse);
    });

    test('a disabled visibility policy admits everyone', () {
      const policy = VisibilityPolicy(enabled: false);

      expect(policy.canRemainActive(99), isTrue);
    });
  });

  group('CachePolicy', () {
    test('cache gates need the master switch plus their own layer', () {
      const policy = CachePolicy();

      expect(policy.canUseMemoryCache(), isTrue); // memory on by default
      expect(policy.canUseDiskCache(), isFalse); // disk off by default
      expect(policy.canCacheLiveStream(), isFalse); // live streams uncached by default
    });

    test('a zero byte budget closes its layer even when enabled', () {
      const policy = CachePolicy(enableDiskCache: true, maxDiskCacheBytes: 0);

      expect(policy.canUseDiskCache(), isFalse);
    });

    test('limits compare strictly above the budget', () {
      const policy = CachePolicy(maxMemoryCacheBytes: 100, maxDiskCacheBytes: 200);

      expect(policy.exceedsMemoryLimit(100), isFalse); // exactly at budget is fine
      expect(policy.exceedsMemoryLimit(101), isTrue);
      expect(policy.exceedsDiskLimit(201), isTrue);
    });

    test('the eviction shelf offers the four strategies', () {
      expect(CacheEvictionStrategy.values, hasLength(4));
      expect(CacheEvictionStrategy.lru, isNot(CacheEvictionStrategy.fifo));
    });
  });

  group('ConcurrencyPolicy', () {
    test('each lane counts its own seats against its own cap', () {
      const policy = ConcurrencyPolicy();

      expect(policy.canCreatePlayer(3), isTrue);
      expect(policy.canCreatePlayer(4), isFalse);
      expect(policy.canLoadSource(3), isTrue);
      expect(policy.canLoadSource(4), isFalse);
      expect(policy.canInitializeDecoder(1), isTrue);
      expect(policy.canInitializeDecoder(2), isFalse);
    });

    test('disabling the limit opens every lane wide', () {
      const policy = ConcurrencyPolicy(enableConcurrencyLimit: false);

      expect(policy.canCreatePlayer(999), isTrue);
      expect(policy.canLoadSource(999), isTrue);
      expect(policy.canInitializeDecoder(999), isTrue);
    });
  });

  group('MemoryPolicy', () {
    test('exceeding compares strictly above the player budget', () {
      const policy = MemoryPolicy();

      expect(policy.isExceeded(currentMemoryMB: 512), isFalse);
      expect(policy.isExceeded(currentMemoryMB: 513), isTrue);
    });

    test('a disabled limit answers no and no again', () {
      const policy = MemoryPolicy(enableMemoryLimit: false);

      expect(policy.isExceeded(currentMemoryMB: 999999), isFalse);
      expect(policy.shouldClearCache(cacheMemoryMB: 999999), isFalse);
    });

    test('cache clearing needs the limit, the pressure switch and the budget', () {
      const allOn = MemoryPolicy(maxCacheMemoryMB: 100);
      const noSwitch = MemoryPolicy(clearCacheOnPressure: false, maxCacheMemoryMB: 100);

      expect(allOn.shouldClearCache(cacheMemoryMB: 101), isTrue);
      expect(allOn.shouldClearCache(cacheMemoryMB: 100), isFalse); // at budget is fine
      expect(noSwitch.shouldClearCache(cacheMemoryMB: 101), isFalse);
    });

    test('idle release defaults on with a five minute delay', () {
      const policy = MemoryPolicy();

      expect(policy.releaseIdlePlayers, isTrue);
      expect(policy.idleReleaseDelay, const Duration(minutes: 5));
    });
  });

  group('ThermalPolicy', () {
    test('the warning band is [warning, critical) and critical is its own band', () {
      const policy = ThermalPolicy();

      expect(policy.isWarning(69), isFalse);
      expect(policy.isWarning(70), isTrue);
      expect(policy.isWarning(84), isTrue);
      expect(policy.isWarning(85), isFalse); // critical takes over exactly here
      expect(policy.isCritical(85), isTrue);
      expect(policy.isCritical(84), isFalse);
    });

    test('a disabled thermal policy reports neither band', () {
      const policy = ThermalPolicy(enabled: false);

      expect(policy.isWarning(100), isFalse);
      expect(policy.isCritical(100), isFalse);
    });

    test('critical actions default on and hardware-only decode off', () {
      const policy = ThermalPolicy();

      expect(policy.reduceQualityOnWarning, isTrue);
      expect(policy.reduceFrameRateOnCritical, isTrue);
      expect(policy.disablePreloadOnCritical, isTrue);
      expect(policy.releaseIdlePlayersOnCritical, isTrue);
      expect(policy.allowHardwareDecodeOnly, isFalse);
    });
  });

  group('AudioPolicy', () {
    test('pausing on focus loss needs focus enabled', () {
      const on = AudioPolicy();
      const noFocus = AudioPolicy(enableAudioFocus: false);

      expect(on.shouldPauseOnFocusLoss(), isTrue);
      expect(noFocus.shouldPauseOnFocusLoss(), isFalse);
    });

    test('ducking only answers when pausing is off', () {
      const duckOnly = AudioPolicy(pauseOnAudioLoss: false, duckOnAudioLoss: true);
      const pauseFirst = AudioPolicy(duckOnAudioLoss: true);

      expect(duckOnly.shouldDuckOnFocusLoss(), isTrue);
      expect(pauseFirst.shouldDuckOnFocusLoss(), isFalse); // pause wins the slot
    });

    test('defaults keep volume full and start unmuted', () {
      const policy = AudioPolicy();

      expect(policy.defaultVolume, 1.0);
      expect(policy.startMuted, isFalse);
      expect(policy.restoreVolume, isTrue);
      expect(policy.allowBackgroundPlayback, isFalse);
      expect(policy.keepAudioWhenVideoHidden, isFalse);
    });
  });

  group('LifecyclePolicy', () {
    test('background answers read their flags directly with no master switch', () {
      const defaults = LifecyclePolicy();
      const releasing = LifecyclePolicy(pauseWhenBackground: false, releaseWhenBackground: true);
      const keepAudio = LifecyclePolicy(keepAudioInBackground: true);

      expect(defaults.shouldPauseForBackground(), isTrue);
      expect(defaults.shouldReleaseForBackground(), isFalse);
      expect(defaults.shouldResumeAfterForeground(), isTrue);
      expect(releasing.shouldPauseForBackground(), isFalse);
      expect(releasing.shouldReleaseForBackground(), isTrue);
      expect(keepAudio.keepAudioInBackground, isTrue);
    });

    test('background release defaults off with a two minute delay', () {
      const policy = LifecyclePolicy();

      expect(policy.releaseWhenBackground, isFalse);
      expect(policy.backgroundReleaseDelay, const Duration(minutes: 2));
      expect(policy.disposeWhenPageClosed, isTrue);
      expect(policy.keepAliveInBackground, isFalse);
    });
  });

  group('PolicyContext', () {
    test('defaults assemble every fourteen sub-policy', () {
      final context = PolicyContext.defaults();

      expect(context.player.enabled, isTrue);
      expect(context.playback.autoPlay, isTrue);
      expect(context.preload.maxPreloadedPlayers, 2);
      expect(context.concurrency.maxPlayers, 4);
      expect(context.memory.maxPlayerMemoryMB, 512);
      expect(context.thermal.criticalLevel, 85);
      expect(context.audio.defaultVolume, 1.0);
      expect(context.lifecycle.pauseWhenBackground, isTrue);
      expect(context.recovery.maxRetryCount, 3);
      expect(context.visibility.pauseWhenInvisible, isTrue);
      expect(context.cache.canUseMemoryCache(), isTrue);
    });

    test('enabled follows the player sub-policy switch', () {
      final context = PolicyContext.defaults().copyWith(player: const PlayerPolicy(enabled: false));

      expect(context.enabled, isFalse);
      expect(PolicyContext.defaults().enabled, isTrue);
    });

    test('copyWith swaps one slot and keeps the other thirteen', () {
      final context = PolicyContext.defaults();
      final swapped = context.copyWith(thermal: const ThermalPolicy(criticalLevel: 60));

      expect(swapped.thermal.criticalLevel, 60);
      expect(swapped.playback.autoPlay, isTrue); // untouched slot survives
      expect(context.thermal.criticalLevel, 85); // original untouched
    });
  });
}
