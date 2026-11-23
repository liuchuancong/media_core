import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/platform/library.dart';

void main() {
  group('PlatformType', () {
    test('fromString answers every named platform', () {
      expect(PlatformType.fromString('android'), PlatformType.android);
      expect(PlatformType.fromString('ios'), PlatformType.ios);
      expect(PlatformType.fromString('windows'), PlatformType.windows);
      expect(PlatformType.fromString('macos'), PlatformType.macos);
      expect(PlatformType.fromString('linux'), PlatformType.linux);
      expect(PlatformType.fromString('web'), PlatformType.web);
      expect(PlatformType.fromString('tv'), PlatformType.tv);
    });

    test('fromString reads either casing and forgives nothing else', () {
      expect(PlatformType.fromString('Android'), PlatformType.android);
      expect(PlatformType.fromString('Linux'), PlatformType.linux);

      expect(PlatformType.fromString('android_tv'), PlatformType.unknown); // not a named spelling
      expect(PlatformType.fromString(''), PlatformType.unknown);
    });

    test('the classification rows partition the named platforms', () {
      expect(PlatformType.android.isMobile, isTrue);
      expect(PlatformType.ios.isMobile, isTrue);
      expect(PlatformType.tv.isMobile, isFalse); // tv is its own family

      expect(PlatformType.windows.isDesktop, isTrue);
      expect(PlatformType.macos.isDesktop, isTrue);
      expect(PlatformType.linux.isDesktop, isTrue);
      expect(PlatformType.web.isDesktop, isFalse);

      expect(PlatformType.tv.isTv, isTrue);
      expect(PlatformType.web.isWeb, isTrue);
      expect(PlatformType.unknown.isUnknown, isTrue);

      expect(PlatformType.android.isDesktop, isFalse);
      expect(PlatformType.windows.isMobile, isFalse);
    });

    test('two types with the same value are one value', () {
      expect(PlatformType.fromString('android'), PlatformType.android);
      expect(PlatformType.android, isNot(PlatformType.ios));
      expect(PlatformType.tv.toString(), 'tv');
    });
  });

  group('PlatformInfo', () {
    test('a type-only info carries no metadata', () {
      const info = PlatformInfo(type: PlatformType.android);

      expect(info.type, PlatformType.android);
      expect(info.name, isNull);
      expect(info.version, isNull);
      expect(info.buildNumber, isNull);
      expect(info.architecture, isNull);
      expect(info.deviceModel, isNull);
      expect(info.isEmulator, isFalse);
    });

    test('the identity rows read their type', () {
      const info = PlatformInfo(type: PlatformType.android);

      expect(info.isAndroid, isTrue);
      expect(info.isIos, isFalse);
      expect(info.isMobile, isTrue);
      expect(info.isDesktop, isFalse);
      expect(info.isTv, isFalse);
      expect(info.isWeb, isFalse);

      expect(const PlatformInfo(type: PlatformType.macos).isDesktop, isTrue);
      expect(const PlatformInfo(type: PlatformType.tv).isTv, isTrue);
      expect(const PlatformInfo(type: PlatformType.web).isWeb, isTrue);
    });

    test('copyWith replaces the rows it names and cannot clear them', () {
      const info = PlatformInfo(type: PlatformType.android, name: 'Android', version: '15', isEmulator: true);

      final moved = info.copyWith(version: '16');

      expect(moved.version, '16');
      expect(moved.name, 'Android'); // kept
      expect(moved.isEmulator, isTrue); // kept

      // Declaration shape: optional strings have no clearing path.
      final renamed = info.copyWith(name: 'LineageOS');

      expect(renamed.name, 'LineageOS');
      expect(info.copyWith(), info);
    });

    test('two infos with the same rows are one value', () {
      const info = PlatformInfo(type: PlatformType.windows, version: '11', architecture: 'x64');

      expect(info, const PlatformInfo(type: PlatformType.windows, version: '11', architecture: 'x64'));
      expect(info, isNot(const PlatformInfo(type: PlatformType.windows, version: '10', architecture: 'x64')));
      expect(info.toString(), contains('type=windows'));
      expect(info.toString(), contains('arch=x64'));
    });
  });

  group('PlatformCapabilities', () {
    test('the default answers are optimistic and unreported', () {
      const caps = PlatformCapabilities();

      expect(caps.hardwareDecode, isTrue);
      expect(caps.softwareDecode, isTrue);
      expect(caps.videoRendering, isTrue);
      expect(caps.audioPlayback, isTrue);
      expect(caps.subtitleRendering, isTrue);
      expect(caps.pictureInPicture, isFalse);
      expect(caps.fullscreen, isTrue);
      expect(caps.externalDisplay, isFalse);
      expect(caps.backgroundPlayback, isFalse);
      expect(caps.networkPlayback, isTrue);
      expect(caps.localPlayback, isTrue);
      expect(caps.reported, isFalse); // "nobody asked", not "the platform said no"
    });

    test('the derived rows compose the flags', () {
      expect(const PlatformCapabilities().canDecodeVideo, isTrue);
      expect(const PlatformCapabilities(hardwareDecode: false, softwareDecode: false).canDecodeVideo, isFalse);
      expect(const PlatformCapabilities(videoRendering: false).canPlayVideo, isFalse);
      expect(const PlatformCapabilities(hardwareDecode: false).canPlayVideo, isTrue); // software still plays

      expect(const PlatformCapabilities(audioPlayback: false).canPlayAudio, isFalse);
      expect(const PlatformCapabilities(networkPlayback: false).canPlayNetwork, isFalse);
      expect(const PlatformCapabilities(localPlayback: false).canPlayLocal, isFalse);
    });

    test('copyWith replaces the rows it names and keeps the probe receipt', () {
      const caps = PlatformCapabilities(reported: true);

      final pip = caps.copyWith(pictureInPicture: true);

      expect(pip.pictureInPicture, isTrue);
      // The reported flag distinguishes "the platform said yes" from
      // "nobody asked" — a modified copy of a probed answer is still a
      // probed answer. The old copyWith dropped the row and every derived
      // capability copy silently turned unreported.
      expect(pip.reported, isTrue);
      expect(caps.copyWith().reported, isTrue);

      // A deliberately unreported copy is still expressible.
      expect(caps.copyWith(reported: false).reported, isFalse);
    });

    test('two capabilities with the same rows are one value', () {
      expect(const PlatformCapabilities(reported: true), const PlatformCapabilities(reported: true));
      expect(
        const PlatformCapabilities(reported: true),
        isNot(const PlatformCapabilities(reported: true, fullscreen: false)),
      );
      expect(const PlatformCapabilities(pictureInPicture: true).toString(), contains('pip=true'));
    });
  });

  group('PlatformDeviceProfile', () {
    test('the unknown profile is healthy precisely because nobody probed', () {
      const profile = PlatformDeviceProfile.unknown;

      expect(profile.cpuCores, 0);
      expect(profile.totalRamMb, isNull);
      expect(profile.lowRamDevice, isFalse);
      expect(profile.supports64BitAbi, isTrue);
      expect(profile.reported, isFalse);
      expect(profile.isKnown, isFalse);
      expect(profile.isLowEnd, isFalse); // unknown is not low-end
      expect(profile.softwareDecodeThreads, 2); // the lower bound, not a guess scaled up
    });

    test('a reported weak device reads as low-end through every door', () {
      expect(const PlatformDeviceProfile(cpuCores: 2, reported: true).isLowEnd, isTrue);
      expect(const PlatformDeviceProfile(cpuCores: 1, reported: true).isLowEnd, isTrue);
      expect(const PlatformDeviceProfile(cpuCores: 4, totalRamMb: 2048, reported: true).isLowEnd, isTrue);
      expect(const PlatformDeviceProfile(cpuCores: 4, lowRamDevice: true, reported: true).isLowEnd, isTrue);
      expect(const PlatformDeviceProfile(cpuCores: 4, supports64BitAbi: false, reported: true).isLowEnd, isTrue);
    });

    test('the same facts unreported never tune anything down', () {
      expect(const PlatformDeviceProfile(cpuCores: 1).isLowEnd, isFalse);
      expect(const PlatformDeviceProfile(lowRamDevice: true).isLowEnd, isFalse);
      // The platform flag stands on its own even without a probe — but the
      // documented gate for tuning is the probe receipt, so isLowEnd stays
      // false until `reported` says someone actually asked.
      expect(const PlatformDeviceProfile(cpuCores: 1).isLowEnd, isFalse);
    });

    test('a reported healthy device stays above every threshold', () {
      expect(const PlatformDeviceProfile(cpuCores: 3, reported: true).isLowEnd, isFalse);
      expect(const PlatformDeviceProfile(cpuCores: 8, totalRamMb: 4096, reported: true).isLowEnd, isFalse);
      // Exactly at the ceiling still counts as low (a 2 GB box cannot hold
      // the 1080p pipeline; 2049 escapes it).
      expect(const PlatformDeviceProfile(cpuCores: 8, totalRamMb: 2048, reported: true).isLowEnd, isTrue);
      expect(const PlatformDeviceProfile(cpuCores: 8, totalRamMb: 2049, reported: true).isLowEnd, isFalse);
    });

    test('softwareDecodeThreads clamps instead of scaling', () {
      expect(const PlatformDeviceProfile(cpuCores: 1, reported: true).softwareDecodeThreads, 2);
      expect(const PlatformDeviceProfile(cpuCores: 3, reported: true).softwareDecodeThreads, 3);
      expect(const PlatformDeviceProfile(cpuCores: 4, reported: true).softwareDecodeThreads, 4);
      expect(const PlatformDeviceProfile(cpuCores: 16, reported: true).softwareDecodeThreads, 6);
      expect(const PlatformDeviceProfile(reported: true).softwareDecodeThreads, 2);
      expect(
        const PlatformDeviceProfile(cpuCores: -2, reported: true).softwareDecodeThreads,
        2,
      ); // unknown, not negative
    });

    test('fromMap falls a partial payload back to the unknown profile', () {
      // The class doc promises a partial payload can never turn into a
      // tuned-down device. The old `reported ?? true` broke that twice: it
      // contradicted the unknown-profile fallback, and {cpuCores: 1} alone
      // read as a *measured* 1-core box — low-end.
      final partial = PlatformDeviceProfile.fromMap(const {'cpuCores': 1});

      expect(partial.cpuCores, 1);
      expect(partial.totalRamMb, isNull);
      expect(partial.lowRamDevice, isFalse);
      expect(partial.supports64BitAbi, isTrue);
      expect(partial.reported, isFalse);
      expect(partial.isLowEnd, isFalse); // not a measured 1-core box

      final empty = PlatformDeviceProfile.fromMap(const <String, Object?>{});

      expect(empty, PlatformDeviceProfile.unknown);
    });

    test('fromMap carries the whole report and round-trips through toMap', () {
      const profile = PlatformDeviceProfile(cpuCores: 8, totalRamMb: 4096, reported: true);

      final round = PlatformDeviceProfile.fromMap(profile.toMap());

      expect(round, profile); // Equatable map props compare deeply

      const weak = PlatformDeviceProfile(cpuCores: 4, lowRamDevice: true, supports64BitAbi: false, reported: true);

      expect(PlatformDeviceProfile.fromMap(weak.toMap()), weak);
    });

    test('fromMap accepts num spellings for the counts', () {
      final profile = PlatformDeviceProfile.fromMap(const {'cpuCores': 8.0, 'totalRamMb': 4096.0});

      expect(profile.cpuCores, 8);
      expect(profile.totalRamMb, 4096);
    });

    test('copyWith replaces the rows it names', () {
      const profile = PlatformDeviceProfile(cpuCores: 4, reported: true);

      final moved = profile.copyWith(totalRamMb: 1024);

      expect(moved.totalRamMb, 1024);
      expect(moved.cpuCores, 4);
      expect(moved.reported, isTrue); // preserved like every copyWith row
      expect(profile.copyWith(), profile);
    });

    test('two profiles with the same rows are one value', () {
      expect(
        const PlatformDeviceProfile(cpuCores: 4, reported: true),
        const PlatformDeviceProfile(cpuCores: 4, reported: true),
      );
      expect(const PlatformDeviceProfile(cpuCores: 4, reported: true), isNot(const PlatformDeviceProfile(cpuCores: 4)));
      expect(const PlatformDeviceProfile(cpuCores: 4, totalRamMb: 1024).toString(), contains('ramMb: 1024'));
    });
  });
}
