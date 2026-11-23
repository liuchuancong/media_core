import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/platform/library.dart';

void main() {
  group('VideoCodec.tryParse', () {
    test('the hevc family answers under every engine spelling', () {
      expect(VideoCodec.tryParse('hevc'), VideoCodec.hevc);
      expect(VideoCodec.tryParse('h265'), VideoCodec.hevc);
      expect(VideoCodec.tryParse('h.265'), VideoCodec.hevc);
      expect(VideoCodec.tryParse('video/hevc'), VideoCodec.hevc);
      expect(VideoCodec.tryParse('hevc (Main 10)'), VideoCodec.hevc);
      expect(VideoCodec.tryParse('HEVC'), VideoCodec.hevc); // casing forgiven
    });

    test('the avc family answers before its neighbours', () {
      expect(VideoCodec.tryParse('avc'), VideoCodec.h264);
      expect(VideoCodec.tryParse('avc1.640028'), VideoCodec.h264);
      expect(VideoCodec.tryParse('h264'), VideoCodec.h264);
      expect(VideoCodec.tryParse('h.264'), VideoCodec.h264);
      expect(VideoCodec.tryParse('video/avc'), VideoCodec.h264);
    });

    test('the remaining vocabulary answers by its tokens', () {
      expect(VideoCodec.tryParse('vp9'), VideoCodec.vp9);
      expect(VideoCodec.tryParse('vp09.00.10.08'), VideoCodec.vp9);
      expect(VideoCodec.tryParse('av1'), VideoCodec.av1);
      expect(VideoCodec.tryParse('av01.0.04M.08'), VideoCodec.av1);
      expect(VideoCodec.tryParse('mpeg4'), VideoCodec.mpeg4);
      expect(VideoCodec.tryParse('mp4v.20'), VideoCodec.mpeg4);
      expect(VideoCodec.tryParse('mpeg2'), VideoCodec.mpeg2);
      expect(VideoCodec.tryParse('mp2v'), VideoCodec.mpeg2);
      expect(VideoCodec.tryParse('vc1'), VideoCodec.vc1);
      expect(VideoCodec.tryParse('vc-1'), VideoCodec.vc1);
    });

    test('names outside the vocabulary answer null', () {
      expect(VideoCodec.tryParse(null), isNull);
      expect(VideoCodec.tryParse(''), isNull);
      expect(VideoCodec.tryParse('wmv3'), isNull);
      expect(VideoCodec.tryParse('video/mp4'), isNull); // a container, not a codec token
    });

    test('the heavy codecs are the ones software decoding cannot absorb', () {
      expect(VideoCodec.hevc.isHeavyWithoutHardware, isTrue);
      expect(VideoCodec.av1.isHeavyWithoutHardware, isTrue);
      expect(VideoCodec.vp9.isHeavyWithoutHardware, isTrue);
      expect(VideoCodec.h264.isHeavyWithoutHardware, isFalse);
      expect(VideoCodec.mpeg4.isHeavyWithoutHardware, isFalse);
      expect(VideoCodec.mpeg2.isHeavyWithoutHardware, isFalse);
      expect(VideoCodec.vc1.isHeavyWithoutHardware, isFalse);
      expect(VideoCodec.other.isHeavyWithoutHardware, isFalse);
    });
  });

  group('CodecDecodeSupport', () {
    test('the software factory reports no hardware and no limits', () {
      const support = CodecDecodeSupport.software(VideoCodec.hevc);

      expect(support.codec, VideoCodec.hevc);
      expect(support.hardware, isFalse);
      expect(support.maxWidth, 0);
      expect(support.maxHeight, 0);
      expect(support.maxFrameRate, 0);
      expect(support.hasSizeLimits, isFalse);
    });

    test('fromMap carries the rows and forgives their absence', () {
      final full = CodecDecodeSupport.fromMap(VideoCodec.hevc, const {
        'hardware': true,
        'maxWidth': 3840.0, // num spelling
        'maxHeight': 2160,
        'maxFrameRate': 60,
      });

      expect(full.hardware, isTrue);
      expect(full.maxWidth, 3840);
      expect(full.maxHeight, 2160);
      expect(full.maxFrameRate, 60);
      expect(full.hasSizeLimits, isTrue);

      final empty = CodecDecodeSupport.fromMap(VideoCodec.vp9, const <String, Object?>{});

      expect(empty.hardware, isFalse); // silence is "no hardware", never a guess of yes
      expect(empty.hasSizeLimits, isFalse);
    });

    test('supportsResolution refuses without hardware outright', () {
      const software = CodecDecodeSupport.software(VideoCodec.av1);

      expect(software.supportsResolution(width: 1920, height: 1080), isFalse);
      expect(software.supportsResolution(width: 0, height: 0), isFalse);
    });

    test('supportsResolution accepts unknown limits and unknown sizes', () {
      const unbounded = CodecDecodeSupport(codec: VideoCodec.av1, hardware: true);

      // "We do not know the limit" is not "the limit is zero".
      expect(unbounded.supportsResolution(width: 7680, height: 4320), isTrue);
      expect(unbounded.supportsResolution(width: 0, height: 0), isTrue);

      const bounded = CodecDecodeSupport(codec: VideoCodec.av1, hardware: true, maxWidth: 1920, maxHeight: 1080);

      expect(bounded.supportsResolution(width: 0, height: 1080), isTrue); // unknown size, known decoder
      expect(bounded.supportsResolution(width: 1920, height: 1080), isTrue); // at the cap
      expect(bounded.supportsResolution(width: 1921, height: 1080), isFalse);
      expect(bounded.supportsResolution(width: 1920, height: 1081), isFalse);
    });

    test('copyWith replaces the rows it names and keeps the codec', () {
      const support = CodecDecodeSupport(codec: VideoCodec.av1, hardware: true, maxWidth: 1920, maxHeight: 1080);

      final raised = support.copyWith(maxWidth: 3840);

      expect(raised.maxWidth, 3840);
      expect(raised.maxHeight, 1080);
      expect(raised.codec, VideoCodec.av1);
      expect(support.copyWith(), support);
    });

    test('two records with the same rows are one value', () {
      expect(
        const CodecDecodeSupport(codec: VideoCodec.vp9, hardware: true, maxWidth: 1920),
        const CodecDecodeSupport(codec: VideoCodec.vp9, hardware: true, maxWidth: 1920),
      );
      expect(
        const CodecDecodeSupport(codec: VideoCodec.vp9, hardware: true),
        isNot(const CodecDecodeSupport(codec: VideoCodec.vp9, hardware: false)),
      );
      expect(
        const CodecDecodeSupport(codec: VideoCodec.vp9, hardware: true, maxWidth: 1920, maxHeight: 1080).toString(),
        contains('max=1920x1080'),
      );
      expect(
        const CodecDecodeSupport(codec: VideoCodec.vp9, hardware: true, maxFrameRate: 60).toString(),
        contains('maxFps=60'),
      );
    });
  });

  group('PlatformCodecCapabilities', () {
    test('the unknown capabilities answer every query with silence', () {
      const caps = PlatformCodecCapabilities.unknown;

      expect(caps.reported, isFalse);
      expect(caps.isKnown, isFalse);
      expect(caps.isEmpty, isTrue);
      expect(caps[VideoCodec.h264], isNull);
      expect(caps.hardwareCodecs, isEmpty);
      expect(caps.hasAnyHardwareDecoder, isFalse);
      expect(caps.canDecodeInHardware(VideoCodec.h264), isNull);
    });

    test('canDecodeInHardware keeps "no answer" apart from "no"', () {
      const caps = PlatformCodecCapabilities(
        video: {
          VideoCodec.h264: CodecDecodeSupport(codec: VideoCodec.h264, hardware: true, maxWidth: 1920, maxHeight: 1080),
          VideoCodec.hevc: CodecDecodeSupport.software(VideoCodec.hevc),
        },
        reported: true,
      );

      expect(caps.canDecodeInHardware(VideoCodec.h264), isTrue);
      expect(caps.canDecodeInHardware(VideoCodec.h264, width: 1920, height: 1080), isTrue);
      expect(caps.canDecodeInHardware(VideoCodec.h264, width: 3840, height: 2160), isFalse);
      expect(caps.canDecodeInHardware(VideoCodec.hevc), isFalse);
      expect(caps.canDecodeInHardware(VideoCodec.av1), isNull); // probed, but this codec was not in the report

      // Unreported: silence even though entries exist.
      expect(PlatformCodecCapabilities(video: caps.video).canDecodeInHardware(VideoCodec.h264), isNull);
    });

    test('canDecodeCodecName parses before it asks', () {
      const caps = PlatformCodecCapabilities(
        video: {VideoCodec.h264: CodecDecodeSupport(codec: VideoCodec.h264, hardware: true)},
        reported: true,
      );

      expect(caps.canDecodeCodecName('avc1.640028'), isTrue);
      expect(caps.canDecodeCodecName('video/hevc'), isNull); // hevc absent from the report
      expect(caps.canDecodeCodecName('wmv3'), isNull); // not in the vocabulary at all
      expect(caps.canDecodeCodecName(null), isNull);
    });

    test('fromMap parses MIME keys and skips rows it cannot read', () {
      final caps = PlatformCodecCapabilities.fromMap(const {
        'reported': true,
        'video': {
          'video/hevc': {'hardware': true, 'maxWidth': 3840, 'maxHeight': 2160},
          'h264': {'hardware': false},
          'not-a-map': 'junk',
        },
      });

      expect(caps.reported, isTrue);
      expect(caps[VideoCodec.hevc]!.hardware, isTrue);
      expect(caps[VideoCodec.h264]!.hardware, isFalse);
      expect(caps.video, hasLength(2));
    });

    test('fromMap folds unknown codec names into other instead of dropping them', () {
      // The VideoCodec vocabulary promises that a codec it does not name is
      // folded into `other` so "the device decodes something we do not name"
      // stays visible. The old fromMap dropped the row outright.
      final caps = PlatformCodecCapabilities.fromMap(const {
        'video': {
          'h264': {'hardware': true},
          'wmv3': {'hardware': true},
        },
      });

      expect(caps.video, hasLength(2));
      expect(caps[VideoCodec.other]!.hardware, isTrue);
      expect(caps.hasAnyHardwareDecoder, isTrue);
    });

    test('fromMap infers reported from a non-empty report unless told otherwise', () {
      expect(
        PlatformCodecCapabilities.fromMap(const {
          'video': {
            'h264': {'hardware': true},
          },
        }).reported,
        isTrue,
      );
      expect(PlatformCodecCapabilities.fromMap(const {'video': <String, Object?>{}}).reported, isFalse);
      expect(PlatformCodecCapabilities.fromMap(const <String, Object?>{}).reported, isFalse);
      // An explicit receipt wins over the inference in both directions.
      expect(
        PlatformCodecCapabilities.fromMap(const {
          'reported': false,
          'video': {
            'h264': {'hardware': true},
          },
        }).reported,
        isFalse,
      );
    });

    test('toMap and fromMap round-trip one value', () {
      const caps = PlatformCodecCapabilities(
        video: {
          VideoCodec.h264: CodecDecodeSupport(
            codec: VideoCodec.h264,
            hardware: true,
            maxWidth: 1920,
            maxHeight: 1080,
            maxFrameRate: 60,
          ),
          VideoCodec.hevc: CodecDecodeSupport.software(VideoCodec.hevc),
        },
        reported: true,
      );

      final round = PlatformCodecCapabilities.fromMap(caps.toMap());

      expect(round, caps); // Map props compare deeply (equatable 3)
      expect(round.video[VideoCodec.h264]!.maxFrameRate, 60);
    });

    test('two capabilities with the same report are one value', () {
      const caps = PlatformCodecCapabilities(
        video: {VideoCodec.vp9: CodecDecodeSupport(codec: VideoCodec.vp9, hardware: true)},
      );

      expect(
        caps,
        const PlatformCodecCapabilities(
          video: {VideoCodec.vp9: CodecDecodeSupport(codec: VideoCodec.vp9, hardware: true)},
        ),
      );
      expect(
        caps,
        isNot(
          const PlatformCodecCapabilities(
            video: {VideoCodec.vp9: CodecDecodeSupport(codec: VideoCodec.vp9, hardware: false)},
          ),
        ),
      );
    });

    test('copyWith replaces the rows it names', () {
      const caps = PlatformCodecCapabilities(
        video: {VideoCodec.av1: CodecDecodeSupport(codec: VideoCodec.av1, hardware: true)},
      );

      final reported = caps.copyWith(reported: true);

      expect(reported.reported, isTrue);
      expect(reported.video, caps.video);

      final replaced = reported.copyWith(
        video: {VideoCodec.vp9: const CodecDecodeSupport(codec: VideoCodec.vp9, hardware: true)},
      );

      expect(replaced.video.keys, [VideoCodec.vp9]);
      expect(replaced.reported, isTrue); // preserved like every copyWith row
    });
  });
}
