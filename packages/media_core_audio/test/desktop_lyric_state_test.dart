import 'package:flutter_test/flutter_test.dart';
import 'package:media_core_audio/media_core_audio.dart';

void main() {
  group('DesktopLyricWordSpan.spansFor', () {
    test('maps word texts onto the displayed line in order', () {
      const words = <LyricWord>[
        LyricWord(start: Duration(seconds: 1), text: '你说'),
        LyricWord(start: Duration(seconds: 2), text: '爱过'),
      ];

      final spans = DesktopLyricWordSpan.spansFor(words, '你说爱过');

      expect(spans, isNotNull);
      expect(spans![0].start, 0);
      expect(spans[0].end, 2);
      expect(spans[1].start, 2);
      expect(spans[1].end, 4);
    });

    test('survives the line being trimmed against the word texts', () {
      // The parser trims the joined word texts into the line's text, so the
      // first word may carry leading spacing the displayed line lost.
      const words = <LyricWord>[
        LyricWord(start: Duration(seconds: 1), text: ' 你说'),
        LyricWord(start: Duration(seconds: 2), text: '爱过'),
      ];

      final spans = DesktopLyricWordSpan.spansFor(words, '你说爱过');

      expect(spans, isNotNull);
      expect(spans![0].start, 0);
      expect(spans[0].end, 2);
      expect(spans[1].start, 2);
      expect(spans[1].end, 4);
    });

    test('returns null when a word cannot be placed', () {
      const words = <LyricWord>[
        LyricWord(start: Duration(seconds: 1), text: '你说'),
      ];

      expect(DesktopLyricWordSpan.spansFor(words, '别的句子'), isNull);
      expect(
        DesktopLyricWordSpan.spansFor(const <LyricWord>[], '任意'),
        isNull,
      );
    });
  });

  group('DesktopLyricState serialization', () {
    test('carries the word sweep to the channel map', () {
      const state = DesktopLyricState(
        text: '你说爱过',
        words: <DesktopLyricWordSpan>[
          DesktopLyricWordSpan(start: 0, end: 2),
          DesktopLyricWordSpan(start: 2, end: 4),
        ],
        wordIndex: 1,
        wordProgress: 0.5,
        wordRemainMs: 120,
        title: '歌手 - 歌名',
        positionMs: 61000,
        durationMs: 213000,
      );

      final map = state.toMap();

      expect(map['words'], <List<int>>[
        <int>[0, 2],
        <int>[2, 4],
      ]);
      expect(map['wordIndex'], 1);
      expect(map['wordProgress'], 0.5);
      expect(map['wordRemainMs'], 120);
      expect(map['title'], '歌手 - 歌名');
      expect(map['positionMs'], 61000);
      expect(map['durationMs'], 213000);
    });

    test('a line without word timing omits the field and stays neutral', () {
      final map = const DesktopLyricState(text: '♪').toMap();

      expect(map.containsKey('words'), isFalse);
      expect(map.containsKey('title'), isFalse);
      expect(map['wordIndex'], -1);
      expect(map['wordProgress'], 0);
      expect(map['wordRemainMs'], 0);
      expect(map['positionMs'], 0);
      expect(map['durationMs'], 0);
    });

    test('carries the menu checkmarks and single-line mode to the channel map', () {
      const state = DesktopLyricState(
        text: '你说爱过',
        showRomanization: false,
        showTraditional: true,
        singleLine: true,
      );

      final map = state.toMap();

      expect(map['showTranslation'], isTrue);
      expect(map['showRomanization'], isFalse);
      expect(map['showTraditional'], isTrue);
      expect(map['singleLine'], isTrue);
    });

    test('defaults keep the classic two-line karaoke look', () {
      final map = const DesktopLyricState(text: '你说爱过').toMap();

      expect(map['showTranslation'], isTrue);
      expect(map['showRomanization'], isTrue);
      expect(map['showTraditional'], isFalse);
      expect(map['singleLine'], isFalse);
    });
  });

  group('DesktopLyricStyle serialization', () {
    test('defaults draw bare text with the auto effect', () {
      const style = DesktopLyricStyle();
      final map = style.toMap();

      expect(map.containsKey('bubbleSkinPath'), isFalse);
      expect(map['bubbleOpacity'], 1.0);
      expect(map['effectId'], DesktopLyricStyle.effectAuto);
    });

    test('carries the bubble skin, its opacity and the effect preset', () {
      const style = DesktopLyricStyle(
        bubbleSkinPath: r'C:\skins\space.png',
        bubbleOpacity: 0.7,
        effectId: 'shimmer',
      );
      final map = style.toMap();

      expect(map['bubbleSkinPath'], r'C:\skins\space.png');
      expect(map['bubbleOpacity'], 0.7);
      expect(map['effectId'], 'shimmer');
    });

    test('copyWith clears the bubble skin and swaps the effect', () {
      const style = DesktopLyricStyle(
        bubbleSkinPath: r'C:\skins\snow.png',
        bubbleOpacity: 0.4,
        effectId: DesktopLyricStyle.effectClassic,
      );

      final cleared = style.copyWith(bubbleSkinPath: null);
      expect(cleared.bubbleSkinPath, isNull);
      // Clearing the skin keeps the rest of the bubble look.
      expect(cleared.bubbleOpacity, 0.4);
      expect(cleared.effectId, DesktopLyricStyle.effectClassic);

      final swapped = style.copyWith(effectId: 'bounce', fontSize: 48);
      expect(swapped.effectId, 'bounce');
      expect(swapped.fontSize, 48);
      expect(swapped.bubbleSkinPath, r'C:\skins\snow.png');
    });
  });
}
