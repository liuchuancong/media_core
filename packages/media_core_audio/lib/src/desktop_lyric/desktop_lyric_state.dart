import 'package:media_core_audio/src/lyric/lyric_line.dart';

/// Visual/textual properties of a desktop lyric overlay.
///
/// Style lives here because it has to *survive the window*: the host draws the
/// overlay with its own toolkit (a Win32 layered window, an Android
/// `TYPE_APPLICATION_OVERLAY` view), so the only thing this package can own is
/// the description of what should be shown and how.
final class DesktopLyricStyle {
  /// Creates a style.
  const DesktopLyricStyle({
    this.fontFamily,
    this.fontSize = 40,
    this.textColor = 0xFFFFFFFF,
    this.unsungColor,
    this.strokeColor = 0xFF000000,
    this.strokeWidth = 2,
    this.opacity = 1.0,
    this.alignment = DesktopLyricAlignment.center,
    this.lineGap = 0,
    this.boldLine = true,
    this.boldExtended = false,
    this.vertical = false,
    this.bubbleSkinPath,
    this.bubbleOpacity = 1.0,
    this.effectId = DesktopLyricStyle.effectAuto,
  });

  /// The built-in "auto" lyric effect: the window picks a flourish per track.
  static const String effectAuto = 'auto';

  /// The built-in classic effect: the plain karaoke sweep, no flourish.
  static const String effectClassic = 'classic';

  /// Font family, when the host can resolve one.
  final String? fontFamily;

  /// Font size in logical pixels.
  final double fontSize;

  /// Text colour as 0xAARRGGBB (overlay windows take platform colours, not
  /// Flutter `Color`s, and a host must not have to parse Flutter types).
  final int textColor;

  /// The not-yet-sung text's own colour as 0xAARRGGBB — the two-tone look
  /// where the line ahead sits in a dimmer hue instead of a faded copy of
  /// [textColor]. Null keeps the classic single-colour sweep: the karaoke
  /// edge then brightens [textColor] itself.
  ///
  /// Consumed where the overlay actually sweeps per character (Windows);
  /// hosts that draw the line in one colour ignore it.
  final int? unsungColor;

  /// Outline colour as 0xAARRGGBB.
  final int strokeColor;

  /// Outline width in logical pixels.
  final double strokeWidth;

  /// Overlay opacity, 0.0–1.0.
  final double opacity;

  /// Horizontal anchoring of the text.
  final DesktopLyricAlignment alignment;

  /// Vertical gap between the stacked lines, in logical pixels.
  final double lineGap;

  /// Whether the main line draws bold.
  final bool boldLine;

  /// Whether the translation line draws bold.
  final bool boldExtended;

  /// Whether the lyric reads top-to-bottom in right-to-left columns — the
  /// reference's `writing-mode: vertical-rl`: CJK glyphs stay upright,
  /// horizontal-script glyphs rotate, lines stack as columns.
  final bool vertical;

  /// Absolute path of the bubble background image (PNG), baked by the host
  /// from its skin registry. Null draws the bare text with no bubble. The
  /// image is drawn nine-sliced behind the lyric block — design skins with
  /// decorative corners and a stretchable middle.
  final String? bubbleSkinPath;

  /// Bubble opacity multiplier applied to the skin image, 0.0–1.0 — the
  /// viewer's 气泡透明度 on top of whatever alpha the skin itself carries.
  final double bubbleOpacity;

  /// Which lyric effect preset renders the line. One of the `effect*`
  /// constants above or a host-defined id; an unknown id falls back to
  /// [effectClassic] on the window side. `'auto'` lets the window pick a
  /// flourish per track.
  final String effectId;

  /// Creates a copy with selected fields replaced.
  DesktopLyricStyle copyWith({
    Object? fontFamily = _sentinel,
    double? fontSize,
    int? textColor,
    Object? unsungColor = _sentinel,
    int? strokeColor,
    double? strokeWidth,
    double? opacity,
    DesktopLyricAlignment? alignment,
    double? lineGap,
    bool? boldLine,
    bool? boldExtended,
    bool? vertical,
    Object? bubbleSkinPath = _sentinel,
    double? bubbleOpacity,
    String? effectId,
  }) {
    return DesktopLyricStyle(
      fontFamily: identical(fontFamily, _sentinel) ? this.fontFamily : fontFamily as String?,
      fontSize: fontSize ?? this.fontSize,
      textColor: textColor ?? this.textColor,
      unsungColor: identical(unsungColor, _sentinel) ? this.unsungColor : unsungColor as int?,
      strokeColor: strokeColor ?? this.strokeColor,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      opacity: opacity ?? this.opacity,
      alignment: alignment ?? this.alignment,
      lineGap: lineGap ?? this.lineGap,
      boldLine: boldLine ?? this.boldLine,
      boldExtended: boldExtended ?? this.boldExtended,
      vertical: vertical ?? this.vertical,
      bubbleSkinPath: identical(bubbleSkinPath, _sentinel) ? this.bubbleSkinPath : bubbleSkinPath as String?,
      bubbleOpacity: bubbleOpacity ?? this.bubbleOpacity,
      effectId: effectId ?? this.effectId,
    );
  }

  /// Serializes for the platform channel.
  Map<String, Object?> toMap() {
    return <String, Object?>{
      if (fontFamily != null) 'fontFamily': fontFamily,
      'fontSize': fontSize,
      'textColor': textColor,
      if (unsungColor != null) 'unsungColor': unsungColor,
      'strokeColor': strokeColor,
      'strokeWidth': strokeWidth,
      'opacity': opacity,
      'alignment': alignment.name,
      'lineGap': lineGap,
      'boldLine': boldLine,
      'boldExtended': boldExtended,
      'vertical': vertical,
      if (bubbleSkinPath != null) 'bubbleSkinPath': bubbleSkinPath,
      'bubbleOpacity': bubbleOpacity,
      'effectId': effectId,
    };
  }

  static const Object _sentinel = Object();
}

/// Horizontal anchoring of a desktop lyric line.
enum DesktopLyricAlignment {
  /// Left-aligned.
  left,

  /// Centered.
  center,

  /// Right-aligned.
  right,
}

/// One word's slice of the displayed line, in UTF-16 code-unit offsets.
///
/// The controller computes these against the exact text the window draws, so
/// the native side never parses or aligns anything: a range indexes straight
/// into the per-character widths it already measured.
final class DesktopLyricWordSpan {
  /// Creates a span.
  const DesktopLyricWordSpan({required this.start, required this.end});

  /// First code unit of the word inside the displayed line.
  final int start;

  /// One past the word's last code unit.
  final int end;

  /// Maps [words] onto [text] — the exact string the overlay draws — as code
  /// unit ranges, or null when a word cannot be placed: a mismatching text
  /// leaves the sweep on its equal-per-character fallback rather than
  /// highlighting the wrong glyph.
  static List<DesktopLyricWordSpan>? spansFor(List<LyricWord> words, String text) {
    if (words.isEmpty) {
      return null;
    }

    final spans = <DesktopLyricWordSpan>[];
    var cursor = 0;

    for (final word in words) {
      var piece = word.text;

      if (piece.isEmpty) {
        continue;
      }

      var start = text.indexOf(piece, cursor);

      if (start < 0) {
        // The line text is the joined word texts *trimmed* (the parser's
        // shape), so a space hanging off the word itself may be absent from
        // what the window draws. Match the trimmed word before giving up.
        piece = piece.trim();

        if (piece.isEmpty) {
          continue;
        }

        start = text.indexOf(piece, cursor);

        if (start < 0) {
          return null;
        }
      }

      spans.add(DesktopLyricWordSpan(start: start, end: start + piece.length));
      cursor = start + piece.length;
    }

    return spans.isEmpty ? null : spans;
  }
}

/// What the overlay should display right now.
///
/// A full description rather than a delta: overlay windows live in another
/// process on Android (and another thread on Windows), where partial updates
/// are a source of visual desync. Sending the whole state costs nothing at a
/// few dozen bytes and makes the host trivially stateless.
final class DesktopLyricState {
  /// Creates a state.
  const DesktopLyricState({
    required this.text,
    this.translation,
    this.nextLine,
    this.progress = 0,
    this.words = const <DesktopLyricWordSpan>[],
    this.wordIndex = -1,
    this.wordProgress = 0,
    this.wordRemainMs = 0,
    this.title,
    this.positionMs = 0,
    this.durationMs = 0,
    this.playing = false,
    this.locked = false,
    this.clickThrough = true,
    this.visible = true,
    this.style = const DesktopLyricStyle(),
    this.hasLyrics = true,
    this.showTranslation = true,
    this.showRomanization = true,
    this.showTraditional = false,
    this.singleLine = false,
  });

  /// Current line text.
  final String text;

  /// Current line translation, when available.
  final String? translation;

  /// The line after the current one, for a two-line overlay.
  final String? nextLine;

  /// Progress through the current line, 0.0–1.0.
  final double progress;

  /// Where each word sits in [text], in code-unit offsets — empty when the
  /// line carries no word timing, which is the window's cue to keep its
  /// equal-per-character sweep.
  final List<DesktopLyricWordSpan> words;

  /// Index of the word being sung, `-1` before the first one.
  final int wordIndex;

  /// Progress through the word being sung, 0.0–1.0.
  final double wordProgress;

  /// How many milliseconds were left in the word being sung when this state
  /// was built. The window advances the sweep on its own clock between
  /// pushes — a 200 ms push cadence must not freeze it mid-word.
  final int wordRemainMs;

  /// The playing track's name, for the control strip's title slot. Null
  /// leaves the strip buttons-centred with no text.
  final String? title;

  /// Playback position, in milliseconds — the time labels by the progress
  /// bar. `durationMs == 0` means the engine has not reported a length yet
  /// and the labels stay hidden.
  final int positionMs;

  /// Track duration, in milliseconds; `0` until the engine reports one.
  final int durationMs;

  /// Whether audio is playing (drives the host's play/pause glyph).
  final bool playing;

  /// Whether the overlay is locked (mouse input passes through).
  final bool locked;

  /// Whether the host should ignore pointer events.
  final bool clickThrough;

  /// Whether the overlay is visible.
  final bool visible;

  /// Styling.
  final DesktopLyricStyle style;

  /// Whether a lyric is loaded at all; when false the host shows its
  /// "no lyrics" placeholder instead of an empty box.
  final bool hasLyrics;

  /// Whether translations are being shown — feeds the overlay context menu's
  /// checkmark for 翻译歌词. Purely informational: the text itself already
  /// arrives transformed.
  final bool showTranslation;

  /// Whether romanizations are being shown — the 音译歌词 checkmark.
  final bool showRomanization;

  /// Whether the displayed text is traditionalized — the 显示繁体歌词
  /// checkmark. The host transforms the text before pushing; the window only
  /// mirrors the flag.
  final bool showTraditional;

  /// Whether only the current line is shown (the upcoming line hidden) — the
  /// 切换单行 checkmark. Unlike the flags above this also changes layout: the
  /// window reserves a single line's height.
  final bool singleLine;

  /// Serializes for the platform channel.
  Map<String, Object?> toMap() {
    return <String, Object?>{
      'text': text,
      if (translation != null) 'translation': translation,
      if (nextLine != null) 'nextLine': nextLine,
      'progress': progress,
      if (words.isNotEmpty)
        'words': <List<int>>[
          for (final span in words) <int>[span.start, span.end],
        ],
      'wordIndex': wordIndex,
      'wordProgress': wordProgress,
      'wordRemainMs': wordRemainMs,
      if (title != null) 'title': title,
      'positionMs': positionMs,
      'durationMs': durationMs,
      'playing': playing,
      'locked': locked,
      'clickThrough': clickThrough,
      'visible': visible,
      'hasLyrics': hasLyrics,
      'showTranslation': showTranslation,
      'showRomanization': showRomanization,
      'showTraditional': showTraditional,
      'singleLine': singleLine,
      'style': style.toMap(),
    };
  }

  @override
  String toString() => 'DesktopLyricState("$text"${locked ? ', locked' : ''}${visible ? '' : ', hidden'})';
}
