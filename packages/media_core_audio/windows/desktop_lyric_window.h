#ifndef MEDIA_CORE_AUDIO_DESKTOP_LYRIC_WINDOW_H_
#define MEDIA_CORE_AUDIO_DESKTOP_LYRIC_WINDOW_H_

// windows.h defines min/max as macros unless this is set, which breaks every
// std::min/std::max/std::clamp in this file.
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>
#include <gdiplus.h>

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace media_core_audio {

/// Everything the overlay draws.
///
/// A whole state rather than deltas: the window lives on its own thread and
/// repaints from this struct under a mutex, so a half-applied update can never
/// be painted.
struct LyricWindowState {
  std::wstring text = L"♪";
  std::wstring translation;
  std::wstring next_line;
  double progress = 0.0;
  // Word-level sweep: char ranges (code units) per word, the word being sung
  // and how far into it the song was at push time. Empty ranges keep the
  // equal-per-character fallback for plain LRC.
  std::vector<std::pair<int, int>> word_ranges;
  int word_index = -1;
  double word_progress = 0.0;
  double word_remain_ms = 0.0;
  // The playing track's name (the control strip's title slot) and the clock
  // for the time labels by the progress bar; duration 0 = unknown, labels
  // stay hidden.
  std::wstring title;
  int position_ms = 0;
  int duration_ms = 0;
  bool playing = false;
  bool locked = false;
  bool has_lyrics = true;
  bool visible = false;
  // The overlay context menu's checkmarks (翻译歌词 / 音译歌词 / 显示繁体
  // 歌词 / 切换单行). Informational for the first three — the text arrives
  // already transformed; `single_line` also drops the upcoming line's height
  // reserve.
  bool show_translation = true;
  bool show_romanization = true;
  bool show_traditional = false;
  bool single_line = false;

  // Style.
  std::wstring font_family = L"Microsoft YaHei UI";
  double font_size = 40.0;
  std::uint32_t text_color = 0xFFFFFFFF;
  // The unsung text's own colour; 0 means "derive from text_color" — a
  // faded copy at 58% — which is what a style without the field gets.
  std::uint32_t unsung_color = 0;
  std::uint32_t stroke_color = 0xFF000000;
  double stroke_width = 2.0;
  double opacity = 1.0;
  std::wstring alignment = L"center";
  double line_gap = 0.0;
  bool bold_line = true;
  bool bold_extended = false;
  bool vertical = false;
  // Bubble background: absolute path of the skin PNG, drawn nine-sliced
  // behind the lyric block; empty draws bare text. The opacity multiplies
  // whatever alpha the skin itself carries. `effect_id` names the lyric
  // effect preset ("auto" / "classic" / shimmer / breathe / starlight /
  // bounce / wave / neon); unknown ids fall back to classic.
  std::wstring bubble_skin_path;
  double bubble_opacity = 1.0;
  std::wstring effect_id = L"auto";

  // Loudness meter (EBU R128, LUFS). Inactive means no probe in the
  // audio chain (or the song is paused) and no bars are painted.
  bool loudness_active = false;
  double loudness_momentary = -70.0;
  double loudness_short_term = -70.0;
};

/// The desktop lyric overlay window on Windows.
///
/// A borderless, always-on-top, per-pixel-alpha (layered) window drawn with
/// GDI+. It is *not* part of the Flutter window: a lyric overlay must sit above
/// other applications while the user works in them, which the Flutter view
/// cannot do from inside its own window.
///
/// It runs on its own thread with its own message loop, because the Flutter
/// platform thread must never be blocked by a second window's message pump.
/// State crosses that boundary through [Update] (mutex + a posted message), and
/// user actions come back through the action callback — which the plugin
/// marshals onto the platform thread before touching any Dart API.
class DesktopLyricWindow {
 public:
  /// Receives `previous`, `toggle`, `next`, `close`, `lock`, `unlock`.
  using ActionCallback = std::function<void(const std::string& action)>;

  explicit DesktopLyricWindow(ActionCallback on_action);
  ~DesktopLyricWindow();

  DesktopLyricWindow(const DesktopLyricWindow&) = delete;
  DesktopLyricWindow& operator=(const DesktopLyricWindow&) = delete;

  /// Windows always has the API; whether the window shows is another matter.
  bool IsSupported() const { return true; }

  /// Creates the window (once) and shows it. False when creation failed.
  bool Show();

  /// Hides the window without destroying it.
  void Hide();

  /// Replaces the drawn state and repaints.
  void Update(const LyricWindowState& state);

  /// Pushes one loudness reading for the meter bars.
  void SetLevels(double momentary, double short_term, bool active);

  /// Moves/resizes the window in physical pixels.
  void SetBounds(int x, int y, int width, int height);

  /// Window procedure entry point; public because the window class is
  /// registered from a file-local helper.
  static LRESULT CALLBACK WindowProcThunk(HWND hwnd, UINT message,
                                          WPARAM wparam, LPARAM lparam);

 private:
  static constexpr UINT kMessageStateChanged = WM_APP + 201;
  static constexpr UINT kMessageBoundsChanged = WM_APP + 202;
  static constexpr UINT kMessageShow = WM_APP + 203;
  static constexpr UINT kMessageHide = WM_APP + 204;
  static constexpr UINT kMessageQuit = WM_APP + 205;

  // Takes the hwnd the message arrived on: during CreateWindowEx the cached
  // hwnd_ is still null, and DefWindowProc called with a null hwnd fails
  // WM_NCCREATE with ERROR_INVALID_WINDOW_HANDLE, which aborts creation.
  LRESULT WindowProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam);

  void ThreadMain();
  void Paint();
  void LayoutControls();
  void UpdateAutoBounds(const LyricWindowState& state);
  void ApplyClickThrough();
  void SetPendingAction(const std::string& action);

  /// The right-click (and strip menu-button) menu: font steps, bubble skins,
  /// lyric-timeline offsets, secondary-track toggles, single line, settings.
  /// Screen coordinates from the mouse, or `-1/-1` for keyboard invocation.
  void ShowContextMenu(int screen_x, int screen_y);

  /// The bubble backdrop behind the lyric block: the skin PNG nine-sliced
  /// (decorative corners, stretchable middle) at [LyricWindowState::
  /// bubble_opacity]. No-op when no skin is set or it cannot load.
  void DrawBubble(Gdiplus::Graphics& graphics, const LyricWindowState& state,
                  float width, float height, float chrome);

  /// The skin bitmap for the current path, loaded on the window thread and
  /// cached until the path changes; null when unset or unloadable.
  Gdiplus::Bitmap* BubbleSkin(const std::wstring& path);

  /// Which effect preset renders the main line: resolves "auto" (a stable
  /// per-track pick from the title hash) and unknown ids.
  static std::wstring ResolveEffect(const LyricWindowState& state);

  /// Snapshots the drawn state; every reader takes this lock.
  LyricWindowState Snapshot();

  /// Hit-tests the controls; returns the action or an empty string.
  std::string HitTestControls(int x, int y) const;

  /// Paints one line of text: a soft shadow beneath, the rim stroke under
  /// the fill, and either a vertical gloss or — when [karaoke] sits in
  /// 0…1 — the sung/unsung sweep read off the line's own progress. The
  /// colour's alpha can carry a crossfade weight; everything inside scales
  /// with it. [effect] decorates the line for the effect presets that ride
  /// on one path (shimmer band, starlight, neon glow, breathe/bounce scale);
  /// `wave` re-lays the glyphs and is drawn by [DrawWaveLine] instead.
  void DrawLine(Gdiplus::Graphics& graphics, const std::wstring& text,
                const Gdiplus::RectF& bounds, float size, bool bold,
                std::uint32_t color, const LyricWindowState& state,
                double karaoke = -1.0,
                const std::wstring& effect = L"classic",
                ULONGLONG now = 0);

  /// The wave effect: per-character sine offsets riding on the karaoke fill —
  /// each glyph bobs out of phase with its neighbours, so the line reads as
  /// undulating. Falls back to [DrawLine] for long lines, where the per-glyph
  /// paths would cost more than the flourish is worth.
  void DrawWaveLine(Gdiplus::Graphics& graphics, const std::wstring& text,
                    const Gdiplus::RectF& bounds, float size,
                    std::uint32_t color, const LyricWindowState& state,
                    double karaoke, double line_fade, ULONGLONG now);

  /// Where the karaoke sung edge sits, in x pixels inside [ink]: word timing
  /// rides the active word and advances on the window's clock between pushes;
  /// plain LRC gives every character an equal slice of [karaoke]. Shared by
  /// both draw paths.
  float KaraokeSweepX(const LyricWindowState& state,
                      const std::vector<float>& edges,
                      const Gdiplus::RectF& ink, int chars, double karaoke);

  /// Draws one slot's text as vertical-rl columns — CJK upright, horizontal
  /// scripts rotated a quarter turn — filling downwards from [top] with
  /// columns flowing right-to-left from [right]. Returns the width consumed.
  float DrawVerticalLine(Gdiplus::Graphics& graphics, const std::wstring& text,
                         float right, float top, float area_height, float size,
                         bool bold, std::uint32_t color,
                         const LyricWindowState& state);

  void DrawControls(Gdiplus::Graphics& graphics, const LyricWindowState& state,
                    float anim);
  void DrawProgress(Gdiplus::Graphics& graphics, const LyricWindowState& state,
                    float chrome);
  void DrawLoudness(Gdiplus::Graphics& graphics, const LyricWindowState& state,
                    float chrome);

  /// The locked-mode grip: a small always-interactive tab on the overlay's
  /// right edge — the one handle a click-through overlay still offers, since
  /// a WS_EX_TRANSPARENT window receives no mouse at all. Hovering it
  /// reveals the control strip; tapping it unlocks.
  void CreateGrip();
  void UpdateGrip();
  void PaintGrip();
  LRESULT GripWindowProc(HWND hwnd, UINT message, WPARAM wparam,
                         LPARAM lparam);

  ActionCallback on_action_;

  std::thread thread_;
  std::atomic<HWND> hwnd_{nullptr};
  std::atomic<bool> created_{false};
  std::atomic<bool> visible_{false};

  std::mutex mutex_;
  LyricWindowState state_;
  RECT bounds_{0, 0, 900, 150};
  bool bounds_explicit_ = false;

  // Interaction state (window thread only).
  bool dragging_ = false;
  POINT drag_origin_{0, 0};
  RECT drag_window_{0, 0, 0, 0};
  bool hovered_ = false;
  std::string pressed_action_;
  bool controls_visible_ = true;
  bool lock_hint_active_ = false;
  ULONGLONG lock_hint_until_ = 0;
  float dpi_scale_ = 1.0f;

  // The line-change crossfade (window thread only: Paint is its only reader).
  std::wstring painted_text_;
  std::wstring fading_text_;
  ULONGLONG fade_started_ = 0;
  static constexpr ULONGLONG kLineFadeMillis = 240;

  // The locked-mode grip and the reveal it drives (window thread only).
  HWND grip_hwnd_ = nullptr;
  bool grip_hovered_ = false;
  bool grip_visible_ = false;
  bool revealed_ = false;
  RECT grip_bounds_{0, 0, 0, 0};

  // The per-character sweep edges of the line they describe — measured once
  // per line, not once per repaint (window thread only).
  std::wstring sweep_text_;
  std::wstring sweep_family_;
  float sweep_size_ = 0.0f;
  bool sweep_bold_ = false;
  std::vector<float> sweep_edges_;

  // When the latest word-sweep context arrived: the window advances the
  // sweep on its own clock from here. Written by Update under the mutex,
  // read by Paint on the window thread.
  ULONGLONG word_stamp_ = 0;

  // The reveal and show/hide animations, and the button highlight (window
  // thread only). `strip_anim_` glides 0…1 towards the chrome target at one
  // 16 ms tick per ninth; `window_alpha_` ramps the layered window's
  // SourceConstantAlpha on show/hide.
  float strip_anim_ = 0.0f;
  int strip_anim_dir_ = 0;
  BYTE window_alpha_ = 255;
  int window_fade_dir_ = 0;
  std::string hovered_action_;

  std::vector<std::pair<std::string, Gdiplus::RectF>> control_hit_areas_;
  Gdiplus::RectF control_pill_rect_{0.0f, 0.0f, 0.0f, 0.0f};
  Gdiplus::RectF control_title_rect_{0.0f, 0.0f, 0.0f, 0.0f};

  // The bubble skin bitmap cache (window thread only: Paint loads and draws
  // it; a path swap invalidates on the next paint).
  std::wstring bubble_skin_loaded_;
  std::unique_ptr<Gdiplus::Bitmap> bubble_skin_;
};

}  // namespace media_core_audio

#endif  // MEDIA_CORE_AUDIO_DESKTOP_LYRIC_WINDOW_H_
