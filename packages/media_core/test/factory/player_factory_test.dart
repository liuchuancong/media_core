import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/core/model/player_identity.dart';
import 'package:media_core/src/factory/default_player_factory.dart';
import 'package:media_core/src/factory/player_factory.dart';
import 'package:media_core/src/factory/player_factory_config.dart';
import 'package:media_core/src/identity/player_id.dart';
import 'package:media_core/src/policy/session/player_policy.dart';

void main() {
  group('PlayerFactoryConfig defaults', () {
    test('a bare config starts with the runtime-friendly defaults', () {
      const config = PlayerFactoryConfig();

      expect(config.preferredBackend, isNull);
      expect(config.platform, isNull);
      expect(config.autoInitialize, isTrue);
      expect(config.enableDiagnostics, isFalse);
      expect(config.enableHardwareDecode, isTrue);
      expect(config.enableFallback, isTrue);
      expect(config.policy, isNull);
      expect(config.hasPreferredBackend, isFalse);
    });

    test('a config carries every option it is handed', () {
      const policy = PlayerPolicy();
      const config = PlayerFactoryConfig(
        preferredBackend: 'media_kit',
        platform: 'windows',
        autoInitialize: false,
        enableDiagnostics: true,
        enableHardwareDecode: false,
        enableFallback: false,
      );

      expect(config.preferredBackend, 'media_kit');
      expect(config.platform, 'windows');
      expect(config.autoInitialize, isFalse);
      expect(config.enableDiagnostics, isTrue);
      expect(config.enableHardwareDecode, isFalse);
      expect(config.enableFallback, isFalse);
      expect(config.policy, isNull); // policy is set through the non-const path
      expect(policy, isNotNull);
    });

    test('a config can carry a policy', () {
      const policy = PlayerPolicy();
      const config = PlayerFactoryConfig(policy: policy);

      expect(config.policy, same(policy));
    });
  });

  group('PlayerFactoryConfig.hasPreferredBackend', () {
    test('an absent backend is no choice', () {
      const config = PlayerFactoryConfig();

      expect(config.hasPreferredBackend, isFalse);
    });

    test('an empty backend is no choice', () {
      const config = PlayerFactoryConfig(preferredBackend: '');

      expect(config.hasPreferredBackend, isFalse);
    });

    test('a blank backend is no choice either', () {
      // Whitespace left by an unset field is not a selection.
      const config = PlayerFactoryConfig(preferredBackend: '   ');

      expect(config.hasPreferredBackend, isFalse);
    });

    test('a named backend is a choice', () {
      const config = PlayerFactoryConfig(preferredBackend: 'media_kit');

      expect(config.hasPreferredBackend, isTrue);
      expect(const PlayerFactoryConfig(preferredBackend: ' vlc ').hasPreferredBackend, isTrue);
    });
  });

  group('PlayerFactoryConfig.copyWith', () {
    test('copyWith replaces only the fields it names', () {
      const base = PlayerFactoryConfig(
        preferredBackend: 'media_kit',
        platform: 'windows',
        autoInitialize: false,
        enableDiagnostics: true,
      );

      final tuned = base.copyWith(enableFallback: false, enableHardwareDecode: false);

      expect(tuned.enableFallback, isFalse);
      expect(tuned.enableHardwareDecode, isFalse);
      expect(tuned.preferredBackend, 'media_kit');
      expect(tuned.platform, 'windows');
      expect(tuned.autoInitialize, isFalse);
      expect(tuned.enableDiagnostics, isTrue);
    });

    test('copyWith keeps a field when handed null', () {
      const base = PlayerFactoryConfig(preferredBackend: 'media_kit', platform: 'windows');

      final kept = base.copyWith();

      // Declared shape: copyWith replaces, it cannot clear — clearing means
      // building a new config without the field.
      expect(kept.preferredBackend, 'media_kit');
      expect(kept.platform, 'windows');
    });

    test('copyWith can adopt a policy', () {
      const policy = PlayerPolicy();
      const base = PlayerFactoryConfig();

      final withPolicy = base.copyWith(policy: policy);

      expect(withPolicy.policy, same(policy));
    });
  });

  group('PlayerFactoryConfig.toString', () {
    test('toString names the backend, platform and diagnostics switch', () {
      const config = PlayerFactoryConfig(preferredBackend: 'vlc', platform: 'android', enableDiagnostics: true);

      final text = config.toString();

      expect(text, startsWith('PlayerFactoryConfig('));
      expect(text, contains('backend=vlc'));
      expect(text, contains('platform=android'));
      expect(text, contains('diagnostics=true'));
    });
  });

  group('DefaultPlayerFactory', () {
    test('a fresh factory creates players on demand', () {
      const factory = DefaultPlayerFactory();

      final first = factory.create();
      final second = factory.create();

      expect(first, isA<PlayerIdentity>());
      expect(second, isA<PlayerIdentity>());
      expect(first.isDifferentPlayer(second), isTrue); // every create mints a new identity
    });

    test('create accepts a config without letting it lie about the result', () {
      const factory = DefaultPlayerFactory();
      const config = PlayerFactoryConfig(preferredBackend: 'media_kit', autoInitialize: false);

      final identity = factory.create(config: config);

      // The default factory mints identities only: backend selection and
      // wiring belong to the kernel layer, so the config does not reach
      // the identity's fields.
      expect(identity.id, isA<PlayerId>());
      expect(identity.createdAt, isNotNull);
    });

    test('two identities from the same factory agree only in shape', () {
      const factory = DefaultPlayerFactory();

      final a = factory.create();
      final b = factory.create();

      expect(a.isSamePlayer(b), isFalse);
      expect(a, isNot(b));
    });

    test('create under a fixed clock stamps that moment', () {
      // The default factory is a thin mint: the identity carries the
      // creation time read from the clock.
      const factory = DefaultPlayerFactory();
      final moment = DateTime(2026, 5);

      final identity = withClock(Clock.fixed(moment), () => factory.create(config: const PlayerFactoryConfig()));

      expect(identity.createdAt, moment);
    });
  });

  group('PlayerFactory interface', () {
    test('a host can install its own factory', () {
      final fixed = PlayerIdentity(id: PlayerId('fixed-player'), createdAt: DateTime(2026));

      final factory = _StubFactory(fixed);

      final identity = factory.create();

      expect(identity, same(fixed));
      expect(identity.isSamePlayer(fixed), isTrue);
    });

    test('the interface passes the config through to the implementation', () {
      final factory = _StubFactory(PlayerIdentity(id: PlayerId('stub'), createdAt: DateTime(2026)));
      const config = PlayerFactoryConfig(platform: 'macos');

      factory.create(config: config);

      expect(factory.lastConfig, same(config));
    });
  });
}

class _StubFactory implements PlayerFactory {
  _StubFactory(this.identity);

  final PlayerIdentity identity;
  PlayerFactoryConfig? lastConfig;

  @override
  PlayerIdentity create({PlayerFactoryConfig? config}) {
    lastConfig = config;
    return identity;
  }
}
