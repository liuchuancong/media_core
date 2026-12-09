#include "desktop_lyric_window.h"

#include <windowsx.h>  // GET_X_LPARAM / GET_Y_LPARAM

#include <algorithm>
#include <cmath>

namespace media_core_audio {
namespace {

constexpr wchar_t kWindowClassName[] = L"MediaCoreDesktopLyricWindow";

/// How long the overlay stays interactive after a lock request, so the user
/// sees what happened before it becomes click-through.
constexpr ULONGLONG kLockHintMillis = 2000;

/// [argb] with its alpha scaled by [scale] (0…1).
Gdiplus::Color WithAlpha(std::uint32_t argb, double scale) {
  const double faded = std::clamp(((argb >> 24) & 0xFF) * scale, 0.0, 255.0);
  return Gdiplus::Color(static_cast<BYTE>(faded),
                        static_cast<BYTE>((argb >> 16) & 0xFF),
                        static_cast<BYTE>((argb >> 8) & 0xFF),
                        static_cast<BYTE>(argb & 0xFF));
}

/// [argb] with its alpha scaled by [scale] (0…1), kept packed — the colour
/// form DrawLine takes, so a crossfade weight rides in through [color].
std::uint32_t ScaledAlpha(std::uint32_t argb, double scale) {
  const double faded = std::clamp(((argb >> 24) & 0xFF) * scale, 0.0, 255.0);
  return (static_cast<std::uint32_t>(static_cast<BYTE>(faded)) << 24) |
         (argb & 0x00FFFFFFu);
}

/// [argb] with its hue rotated by [degrees] — the neon preset's slow colour
/// travel. Alpha and lightness survive; only the hue walks.
std::uint32_t HueRotated(std::uint32_t argb, double degrees) {
  const double r = ((argb >> 16) & 0xFF) / 255.0;
  const double g = ((argb >> 8) & 0xFF) / 255.0;
  const double b = (argb & 0xFF) / 255.0;

  const double max_c = std::max({r, g, b});
  const double min_c = std::min({r, g, b});
  const double delta = max_c - min_c;

  if (delta <= 0.0) {
    return argb;  // a grey has no hue to walk
  }

  double hue;
  if (max_c == r) {
    hue = std::fmod((g - b) / delta, 6.0);
  } else if (max_c == g) {
    hue = (b - r) / delta + 2.0;
  } else {
    hue = (r - g) / delta + 4.0;
  }
  hue *= 60.0;
  hue = std::fmod(hue + degrees + 360.0, 360.0);

  const double lightness = (max_c + min_c) / 2.0;
  // The grey exit above left delta positive, so the denominator never
  // collapses: a colour with a hue has a room between the quarter and the
  // midpoint. The saturation survives the walk — only the hue moves.
  const double saturation = delta / (1.0 - std::abs(2.0 * lightness - 1.0));
  const double a = saturation * std::min(lightness, 1.0 - lightness);

  const auto channel = [hue, a, lightness](double offset) {
    const double k = std::fmod((hue + offset) / 30.0, 12.0);
    const double value =
        lightness - a * std::max(-1.0, std::min({k - 3.0, 9.0 - k, 1.0}));
    return static_cast<std::uint32_t>(
        std::clamp(value * 255.0 + 0.5, 0.0, 255.0));
  };

  return (argb & 0xFF000000u) | (channel(0.0) << 16) |
         (channel(8.0) << 8) | channel(4.0);
}

/// The family to draw with: the requested one when installed, else
/// CJK-capable defaults — a lyric that lands on a Latin-only face turns
/// every CJK glyph into a hollow box.
std::wstring EffectiveFontFamily(const std::wstring& requested) {
  const Gdiplus::FontFamily family(requested.c_str());

  if (family.IsAvailable()) {
    return requested;
  }

  for (const wchar_t* candidate :
       {L"Microsoft YaHei UI", L"Microsoft YaHei", L"Segoe UI"}) {
    const Gdiplus::FontFamily fallback(candidate);

    if (fallback.IsAvailable()) {
      return candidate;
    }
  }

  return requested;
}

/// Width [text] lays out to at [size] — how much pill a title wants.
float MeasureTextWidth(const std::wstring& text, const std::wstring& family,
                       float size) {
  if (text.empty()) {
    return 0.0f;
  }

  HDC dc = ::GetDC(nullptr);
  float width = 0.0f;

  {
    Gdiplus::Graphics graphics(dc);
    const std::wstring resolved = EffectiveFontFamily(family);
    const Gdiplus::FontFamily effective(resolved.c_str());

    Gdiplus::StringFormat format;
    format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                          Gdiplus::StringFormatFlagsNoClip);

    Gdiplus::GraphicsPath path;
    path.AddString(text.c_str(), -1, &effective, Gdiplus::FontStyleRegular,
                   size, Gdiplus::RectF(0.0f, 0.0f, 10000.0f, size * 2.0f),
                   &format);

    Gdiplus::RectF bounds;
    path.GetBounds(&bounds);
    width = bounds.Width;
  }

  ::ReleaseDC(nullptr, dc);

  return width;
}

/// m:ss, the shape a clock label by a lyric bar is expected to take.
std::wstring FormatClock(int ms) {
  const int total = std::max(0, ms / 1000);
  wchar_t buffer[16];
  ::swprintf(buffer, 16, L"%d:%02d", total / 60, total % 60);

  return buffer;
}

/// Starts GDI+ once per process.
///
/// Never shut down on purpose: shutdown during process teardown races threads
/// that may still be painting, and the OS reclaims everything at exit anyway.
void EnsureGdiplus() {
  static bool started = false;

  if (started) {
    return;
  }

  Gdiplus::GdiplusStartupInput input;
  ULONG_PTR token = 0;

  if (Gdiplus::GdiplusStartup(&token, &input, nullptr) == Gdiplus::Ok) {
    started = true;
  }
}

ATOM EnsureWindowClass() {
  static ATOM atom = 0;

  if (atom != 0) {
    return atom;
  }

  WNDCLASS window_class{};
  window_class.lpfnWndProc = DesktopLyricWindow::WindowProcThunk;
  window_class.hInstance = ::GetModuleHandle(nullptr);
  window_class.lpszClassName = kWindowClassName;
  window_class.hCursor = ::LoadCursor(nullptr, IDC_ARROW);

  atom = ::RegisterClass(&window_class);

  return atom;
}

/// Fills a capsule / rounded bar: what every chrome element draws with —
/// hard rectangles read as print against the letterforms' rounded world.
void FillRoundedBar(Gdiplus::Graphics& graphics, float x, float y, float w,
                    float h, float radius, Gdiplus::Brush* brush);

/// Shapes the capsule path; fill and outline both start here.
void BuildRoundedBarPath(Gdiplus::GraphicsPath& path, float x, float y, float w,
                         float h, float radius);

/// Draws one of the overlay's buttons.
///
/// Geometric shapes rather than an icon font: a missing icon font renders as a
/// box, while clean vector geometry scales crisply at any DPI and stays
/// proportional inside its hit target.
void DrawGlyph(Gdiplus::Graphics& graphics, const std::string& action,
               const Gdiplus::RectF& box, const Gdiplus::Color& color,
               float dpi_scale) {
  Gdiplus::SolidBrush brush(color);
  const float stroke = std::max(1.25f, 1.65f * dpi_scale);
  Gdiplus::Pen pen(color, stroke);
  pen.SetLineJoin(Gdiplus::LineJoinRound);
  pen.SetStartCap(Gdiplus::LineCapRound);
  pen.SetEndCap(Gdiplus::LineCapRound);

  graphics.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);

  const float cx = box.X + box.Width / 2.0f;
  const float cy = box.Y + box.Height / 2.0f;
  // Half of the visual glyph box (~48% of the hit target) leaves crisp
  // breathing room inside each circular hover pill.
  const float r = std::min(box.Width, box.Height) * 0.24f;

  if (action == "toggle_play") {
    // Optically shifted slightly right so the triangle looks centred inside
    // its circular button.
    Gdiplus::GraphicsPath path;
    const Gdiplus::PointF points[3] = {
        Gdiplus::PointF(cx - r * 0.42f, cy - r * 0.78f),
        Gdiplus::PointF(cx - r * 0.42f, cy + r * 0.78f),
        Gdiplus::PointF(cx + r * 0.72f, cy)};
    path.AddPolygon(points, 3);
    graphics.FillPath(&brush, &path);
    Gdiplus::Pen round_join(color, std::max(1.0f, 1.2f * dpi_scale));
    round_join.SetLineJoin(Gdiplus::LineJoinRound);
    graphics.DrawPath(&round_join, &path);

    return;
  }

  if (action == "toggle_pause") {
    const float bar_w = r * 0.44f;
    const float bar_h = r * 1.48f;
    const float bar_gap = r * 0.34f;
    const float radius = bar_w * 0.45f;
    FillRoundedBar(graphics, cx - bar_gap * 0.5f - bar_w, cy - bar_h * 0.5f,
                   bar_w, bar_h, radius, &brush);
    FillRoundedBar(graphics, cx + bar_gap * 0.5f, cy - bar_h * 0.5f, bar_w,
                   bar_h, radius, &brush);

    return;
  }

  if (action == "previous" || action == "next") {
    // `previous` points left (|<): bar on the left, triangle tip on the left.
    // `next` points right (>|): triangle tip on the right, bar on the right.
    const float dir = action == "next" ? 1.0f : -1.0f;
    const float bar_w = r * 0.28f;
    const float bar_h = r * 1.44f;
    const float bar_x =
        dir > 0.0f ? (cx + r * 0.52f) : (cx - r * 0.52f - bar_w);
    FillRoundedBar(graphics, bar_x, cy - bar_h * 0.5f, bar_w, bar_h,
                   bar_w * 0.45f, &brush);

    Gdiplus::GraphicsPath path;
    const Gdiplus::PointF points[3] = {
        Gdiplus::PointF(cx - dir * r * 0.74f, cy - r * 0.70f),
        Gdiplus::PointF(cx - dir * r * 0.74f, cy + r * 0.70f),
        Gdiplus::PointF(cx + dir * r * 0.36f, cy)};
    path.AddPolygon(points, 3);
    graphics.FillPath(&brush, &path);
    Gdiplus::Pen round_join(color, std::max(0.9f, 1.0f * dpi_scale));
    round_join.SetLineJoin(Gdiplus::LineJoinRound);
    graphics.DrawPath(&round_join, &path);

    return;
  }

  if (action == "close") {
    const float arm = r * 0.62f;
    graphics.DrawLine(&pen, cx - arm, cy - arm, cx + arm, cy + arm);
    graphics.DrawLine(&pen, cx + arm, cy - arm, cx - arm, cy + arm);

    return;
  }

  if (action == "fontSmaller" || action == "fontLarger") {
    // A letter 'A' at two sizes: the typography vocabulary the reference
    // menus use. The large one stays inside the hit pill; the small one
    // centres on the baseline pair.
    const float glyph_size = action == "fontLarger" ? r * 1.9f : r * 1.3f;
    const Gdiplus::FontFamily preferred(L"Segoe UI");
    const Gdiplus::FontFamily fallback(L"Arial");
    const Gdiplus::FontFamily* family =
        preferred.IsAvailable() ? &preferred : &fallback;

    Gdiplus::StringFormat format;
    format.SetAlignment(Gdiplus::StringAlignmentCenter);
    format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                          Gdiplus::StringFormatFlagsNoClip);

    Gdiplus::GraphicsPath letter;
    letter.AddString(L"A", 1, family, Gdiplus::FontStyleRegular, glyph_size,
                     box, &format);
    graphics.FillPath(&brush, &letter);

    return;
  }

  if (action == "menu") {
    // The kebab: three dots reading as "more".
    const float dot = r * 0.30f;
    const float spacing = r * 0.66f;

    for (int i = -1; i <= 1; ++i) {
      graphics.FillEllipse(&brush, cx - dot * 0.5f, cy + i * spacing - dot * 0.5f,
                           dot, dot);
    }

    return;
  }

  // "lock": proportional padlock — rounded body + centred U-shackle, all
  // well within [-r, +r].
  const float body_w = r * 1.24f;
  const float body_h = r * 0.86f;
  const float body_y = cy - r * 0.04f;
  FillRoundedBar(graphics, cx - body_w * 0.5f, body_y, body_w, body_h,
                 r * 0.22f, &brush);

  const float shackle_w = body_w * 0.60f;
  const float shackle_h = r * 0.88f;
  const float shackle_x = cx - shackle_w * 0.5f;
  const float shackle_y = body_y - shackle_h * 0.62f;
  graphics.DrawArc(&pen, shackle_x, shackle_y, shackle_w, shackle_h, 180.0f,
                   180.0f);
  graphics.DrawLine(&pen, shackle_x, shackle_y + shackle_h * 0.5f, shackle_x,
                    body_y + r * 0.08f);
  graphics.DrawLine(&pen, shackle_x + shackle_w, shackle_y + shackle_h * 0.5f,
                    shackle_x + shackle_w, body_y + r * 0.08f);
}

/// Shapes the capsule path; fill and outline both start here.
void BuildRoundedBarPath(Gdiplus::GraphicsPath& path, float x, float y, float w,
                         float h, float radius) {
  radius = std::min(radius, w / 2.0f);
  radius = std::min(radius, h / 2.0f);

  path.AddArc(x, y, radius * 2.0f, radius * 2.0f, 180.0f, 90.0f);
  path.AddArc(x + w - radius * 2.0f, y, radius * 2.0f, radius * 2.0f, 270.0f,
              90.0f);
  path.AddArc(x + w - radius * 2.0f, y + h - radius * 2.0f, radius * 2.0f,
              radius * 2.0f, 0.0f, 90.0f);
  path.AddArc(x, y + h - radius * 2.0f, radius * 2.0f, radius * 2.0f, 90.0f,
              90.0f);
  path.CloseFigure();
}

/// Fills a capsule / rounded bar: what every chrome element draws with —
/// hard rectangles read as print against the letterforms' rounded world.
void FillRoundedBar(Gdiplus::Graphics& graphics, float x, float y, float w,
                    float h, float radius, Gdiplus::Brush* brush) {
  Gdiplus::GraphicsPath path;
  BuildRoundedBarPath(path, x, y, w, h, radius);
  graphics.FillPath(brush, &path);
}

}  // namespace

DesktopLyricWindow::DesktopLyricWindow(ActionCallback on_action)
    : on_action_(std::move(on_action)) {}

DesktopLyricWindow::~DesktopLyricWindow() {
  const HWND hwnd = hwnd_.load();

  if (hwnd) {
    ::PostMessage(hwnd, kMessageQuit, 0, 0);
  }

  if (thread_.joinable()) {
    thread_.join();
  }

  hwnd_ = nullptr;
  created_ = false;
}

LRESULT CALLBACK DesktopLyricWindow::WindowProcThunk(HWND hwnd, UINT message,
                                                     WPARAM wparam,
                                                     LPARAM lparam) {
  DesktopLyricWindow* self = nullptr;

  if (message == WM_NCCREATE) {
    auto* create = reinterpret_cast<CREATESTRUCT*>(lparam);
    self = static_cast<DesktopLyricWindow*>(create->lpCreateParams);
    ::SetWindowLongPtr(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
  } else {
    self = reinterpret_cast<DesktopLyricWindow*>(
        ::GetWindowLongPtr(hwnd, GWLP_USERDATA));
  }

  if (!self) {
    return ::DefWindowProc(hwnd, message, wparam, lparam);
  }

  return self->WindowProc(hwnd, message, wparam, lparam);
}

LyricWindowState DesktopLyricWindow::Snapshot() {
  std::lock_guard<std::mutex> lock(mutex_);

  return state_;
}

bool DesktopLyricWindow::Show() {
  if (!created_.load()) {
    if (thread_.joinable()) {
      return false;
    }

    thread_ = std::thread([this]() { ThreadMain(); });

    // Window creation happens on the overlay thread; wait briefly so Show()
    // reports a real answer instead of an optimistic true.
    for (int attempt = 0; attempt < 300 && !created_.load(); attempt++) {
      ::Sleep(10);
    }

    if (!created_.load()) {
      return false;
    }
  }

  const HWND hwnd = hwnd_.load();

  if (!hwnd) {
    return false;
  }

  {
    std::lock_guard<std::mutex> lock(mutex_);
    state_.visible = true;
  }

  ::PostMessage(hwnd, kMessageShow, 0, 0);

  return true;
}

void DesktopLyricWindow::Hide() {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    state_.visible = false;
  }

  const HWND hwnd = hwnd_.load();

  if (hwnd) {
    ::PostMessage(hwnd, kMessageHide, 0, 0);
  }
}

void DesktopLyricWindow::SetLevels(double momentary, double short_term,
                                   bool active) {
  const HWND hwnd = hwnd_.load();

  {
    std::lock_guard<std::mutex> lock(mutex_);
    state_.loudness_active = active;
    state_.loudness_momentary = momentary;
    state_.loudness_short_term = short_term;
  }

  if (hwnd) {
    ::PostMessage(hwnd, kMessageStateChanged, 0, 0);
  }
}

void DesktopLyricWindow::Update(const LyricWindowState& state) {
  const HWND hwnd = hwnd_.load();
  bool metrics_changed = false;

  {
    std::lock_guard<std::mutex> lock(mutex_);
    metrics_changed = state_.font_size != state.font_size ||
                      state_.line_gap != state.line_gap ||
                      state_.vertical != state.vertical ||
                      state_.single_line != state.single_line ||
                      state_.bubble_skin_path != state.bubble_skin_path;
    state_.text = state.text;
    state_.translation = state.translation;
    state_.next_line = state.next_line;
    state_.progress = state.progress;

    // A new word-sweep context restarts the window's local clock: the sweep
    // advances from the freshly pushed progress, not from a stale stamp.
    if (state.word_index != state_.word_index ||
        state.word_progress != state_.word_progress ||
        state.word_remain_ms != state_.word_remain_ms ||
        state.word_ranges != state_.word_ranges) {
      word_stamp_ = ::GetTickCount64();
    }

    state_.word_ranges = state.word_ranges;
    state_.word_index = state.word_index;
    state_.word_progress = state.word_progress;
    state_.word_remain_ms = state.word_remain_ms;
    state_.title = state.title;
    state_.position_ms = state.position_ms;
    state_.duration_ms = state.duration_ms;
    state_.playing = state.playing;
    state_.has_lyrics = state.has_lyrics;
    state_.show_translation = state.show_translation;
    state_.show_romanization = state.show_romanization;
    state_.show_traditional = state.show_traditional;
    state_.single_line = state.single_line;
    state_.font_family = state.font_family;
    state_.font_size = state.font_size;
    state_.text_color = state.text_color;
    state_.unsung_color = state.unsung_color;
    state_.stroke_color = state.stroke_color;
    state_.stroke_width = state.stroke_width;
    state_.opacity = state.opacity;
    state_.alignment = state.alignment;
    state_.line_gap = state.line_gap;
    state_.bold_line = state.bold_line;
    state_.bold_extended = state.bold_extended;
    state_.vertical = state.vertical;
    state_.bubble_skin_path = state.bubble_skin_path;
    state_.bubble_opacity = state.bubble_opacity;
    state_.effect_id = state.effect_id;

    // `locked` and `visible` are owned by this class: locking has to run the
    // hint timer here, and visibility belongs to Show()/Hide().
    if (state.locked != state_.locked) {
      state_.locked = state.locked;

      if (state_.locked) {
        lock_hint_active_ = true;
        lock_hint_until_ = ::GetTickCount64() + kLockHintMillis;

        if (hwnd) {
          ::SetTimer(hwnd, 1, 100, nullptr);
        }
      } else {
        lock_hint_active_ = false;
        controls_visible_ = true;

        if (hwnd) {
          ::KillTimer(hwnd, 1);
        }
      }
    }
  }

  if (hwnd) {
    ::PostMessage(hwnd,
                  metrics_changed ? kMessageBoundsChanged : kMessageStateChanged,
                  0, 0);
  }
}

void DesktopLyricWindow::SetBounds(int x, int y, int width, int height) {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    bounds_ = RECT{x, y, x + std::max(200, width), y + std::max(80, height)};
    bounds_explicit_ = true;
  }

  const HWND hwnd = hwnd_.load();

  if (hwnd) {
    ::PostMessage(hwnd, kMessageBoundsChanged, 0, 0);
  }
}

void DesktopLyricWindow::UpdateAutoBounds(const LyricWindowState& state) {
  const HWND hwnd = hwnd_.load();
  if (!hwnd) {
    return;
  }

  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (bounds_explicit_) {
      return;
    }
  }

  RECT work_area{};
  ::SystemParametersInfo(SPI_GETWORKAREA, 0, &work_area, 0);
  const int work_w = std::max(400, static_cast<int>(work_area.right - work_area.left));
  const int work_h = std::max(300, static_cast<int>(work_area.bottom - work_area.top));

  int desired_w = 0;
  int desired_h = 0;
  if (state.vertical) {
    desired_w = std::clamp(
        static_cast<int>((state.font_size * 3.8 + 96.0) * dpi_scale_),
        static_cast<int>(260.0f * dpi_scale_), work_w / 2);
    desired_h = std::clamp(static_cast<int>(520.0f * dpi_scale_),
                           static_cast<int>(360.0f * dpi_scale_),
                           work_h - 80);
  } else {
    desired_w = std::clamp(static_cast<int>(820.0f * dpi_scale_), 420,
                           work_w - 64);
    // Fit the hover control pill (54dp), main lyric line, line gap, secondary
    // line, and the compact hover progress strip (34dp) without clipping.
    // Single-line mode drops the upcoming line's reserve; a bubble adds its
    // own breathing room above and below the text block.
    double needed_dp = 54.0 + state.font_size * 1.35 + state.line_gap +
                       state.font_size * 0.56 + 40.0;
    if (state.single_line) {
      needed_dp -= state.font_size * 0.56 + 16.0;
    }
    if (!state.bubble_skin_path.empty()) {
      needed_dp += 26.0;
    }
    desired_h = std::clamp(static_cast<int>(needed_dp * dpi_scale_),
                           static_cast<int>(184.0f * dpi_scale_),
                           std::max(static_cast<int>(220.0f * dpi_scale_),
                                    work_h / 2));
  }

  RECT current{};
  ::GetWindowRect(hwnd, &current);
  const int cur_w = current.right - current.left;
  const int cur_h = current.bottom - current.top;
  if (std::abs(cur_w - desired_w) < 2 && std::abs(cur_h - desired_h) < 2) {
    return;
  }

  // Keep the window centred horizontally and anchored near its current bottom
  // edge so changing font size feels stable rather than jumping down.
  const int center_x = (current.left + current.right) / 2;
  int next_x = std::clamp(center_x - desired_w / 2,
                          static_cast<int>(work_area.left) + 16,
                          std::max(static_cast<int>(work_area.left) + 16,
                                   static_cast<int>(work_area.right) - desired_w - 16));
  int next_y = std::clamp(static_cast<int>(current.bottom) - desired_h,
                          static_cast<int>(work_area.top) + 16,
                          std::max(static_cast<int>(work_area.top) + 16,
                                   static_cast<int>(work_area.bottom) - desired_h - 16));

  {
    std::lock_guard<std::mutex> lock(mutex_);
    bounds_ = RECT{next_x, next_y, next_x + desired_w, next_y + desired_h};
  }

  ::SetWindowPos(hwnd, HWND_TOPMOST, next_x, next_y, desired_w, desired_h,
                 SWP_NOACTIVATE);
}

void DesktopLyricWindow::ThreadMain() {
  EnsureGdiplus();
  EnsureWindowClass();

  RECT bounds{};

  {
    std::lock_guard<std::mutex> lock(mutex_);

    if (!bounds_explicit_) {
      // Default: centred horizontally, a bit above the bottom of the primary
      // work area — where a lyric bar is expected and clear of a taskbar.
      RECT work_area{};
      ::SystemParametersInfo(SPI_GETWORKAREA, 0, &work_area, 0);

      HDC screen_dc = ::GetDC(nullptr);
      const float initial_dpi =
          screen_dc ? static_cast<float>(::GetDeviceCaps(screen_dc, LOGPIXELSX)) / 96.0f
                    : 1.0f;
      if (screen_dc) {
        ::ReleaseDC(nullptr, screen_dc);
      }

      const int work_w = std::max(400, static_cast<int>(work_area.right - work_area.left));
      const int work_h = std::max(300, static_cast<int>(work_area.bottom - work_area.top));
      const int width = std::clamp(static_cast<int>(820.0f * initial_dpi), 420,
                                   work_w - 64);
      const double needed_dp = 54.0 + state_.font_size * 1.35 + state_.line_gap +
                               state_.font_size * 0.56 + 40.0;
      const int height = std::clamp(static_cast<int>(needed_dp * initial_dpi),
                                    static_cast<int>(184.0f * initial_dpi),
                                    work_h / 2);
      const int x = work_area.left + (work_w - width) / 2;
      const int y = work_area.bottom - height - static_cast<int>(work_h * 0.10);

      bounds_ = RECT{x, y, x + width, y + height};
    }

    bounds = bounds_;
  }

  const HWND hwnd = ::CreateWindowEx(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
      kWindowClassName, L"MediaCore Desktop Lyric", WS_POPUP, bounds.left,
      bounds.top, bounds.right - bounds.left, bounds.bottom - bounds.top,
      nullptr, nullptr, ::GetModuleHandle(nullptr), this);

  if (!hwnd) {
    created_ = true;  // Reports failure through hwnd_ == nullptr.

    return;
  }

  hwnd_ = hwnd;
  dpi_scale_ = static_cast<float>(::GetDpiForWindow(hwnd)) / 96.0f;
  created_ = true;

  Paint();

  MSG message{};

  while (::GetMessage(&message, nullptr, 0, 0)) {
    ::TranslateMessage(&message);
    ::DispatchMessage(&message);
  }

  hwnd_ = nullptr;
}

void DesktopLyricWindow::ApplyClickThrough() {
  const HWND hwnd = hwnd_.load();

  if (!hwnd) {
    return;
  }

  const bool click_through =
      state_.locked && !lock_hint_active_ && !revealed_;

  LONG_PTR ex_style = ::GetWindowLongPtr(hwnd, GWL_EXSTYLE);

  if (click_through) {
    ex_style |= WS_EX_TRANSPARENT;
  } else {
    ex_style &= ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
  }

  ::SetWindowLongPtr(hwnd, GWL_EXSTYLE, ex_style);

  controls_visible_ = !state_.locked || lock_hint_active_ || revealed_;
}

void DesktopLyricWindow::CreateGrip() {
  const HWND hwnd = hwnd_.load();

  if (!hwnd || grip_hwnd_) {
    return;
  }

  const int width = static_cast<int>(30.0f * dpi_scale_);
  const int height = static_cast<int>(36.0f * dpi_scale_);

  grip_hwnd_ = ::CreateWindowEx(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
      kWindowClassName, L"MediaCore Desktop Lyric Grip", WS_POPUP, 0, 0, width,
      height, nullptr, nullptr, ::GetModuleHandle(nullptr), this);
}

void DesktopLyricWindow::UpdateGrip() {
  const HWND hwnd = hwnd_.load();

  if (!hwnd) {
    return;
  }

  const bool wanted = visible_.load() && state_.locked && !lock_hint_active_;

  if (!wanted) {
    if (grip_hwnd_ && grip_visible_) {
      ::ShowWindow(grip_hwnd_, SW_HIDE);
      grip_visible_ = false;
      grip_hovered_ = false;

      // The grip going away takes its reveal with it.
      revealed_ = false;
      ApplyClickThrough();
    }

    return;
  }

  CreateGrip();

  if (!grip_hwnd_) {
    return;
  }

  RECT main{};
  ::GetWindowRect(hwnd, &main);

  const int rest_width = static_cast<int>(30.0f * dpi_scale_);
  const int height = static_cast<int>(36.0f * dpi_scale_);
  const int gap = static_cast<int>(6.0f * dpi_scale_);
  const RECT wanted_bounds{
      main.right + gap,
      main.top + ((main.bottom - main.top) - height) / 2,
      main.right + gap + rest_width,
      main.top + ((main.bottom - main.top) + height) / 2,
  };

  if (grip_visible_ && ::EqualRect(&wanted_bounds, &grip_bounds_)) {
    return;
  }

  grip_bounds_ = wanted_bounds;

  ::SetWindowPos(grip_hwnd_, HWND_TOPMOST, wanted_bounds.left,
                 wanted_bounds.top, rest_width, height, SWP_NOACTIVATE);

  if (!grip_visible_) {
    ::ShowWindow(grip_hwnd_, SW_SHOWNOACTIVATE);
    grip_visible_ = true;
    PaintGrip();
  }
}

void DesktopLyricWindow::PaintGrip() {
  if (!grip_hwnd_) {
    return;
  }

  RECT window_rect{};
  ::GetWindowRect(grip_hwnd_, &window_rect);

  const int width = window_rect.right - window_rect.left;
  const int height = window_rect.bottom - window_rect.top;
  const float inset = 1.0f * dpi_scale_;
  const float pill_w = std::max(1.0f, static_cast<float>(width) - inset * 2.0f);
  const float pill_h = std::max(1.0f, static_cast<float>(height) - inset * 2.0f);
  const float radius = pill_h * 0.5f;

  HDC screen_dc = ::GetDC(nullptr);
  HDC memory_dc = ::CreateCompatibleDC(screen_dc);

  BITMAPINFO bitmap_info{};
  bitmap_info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bitmap_info.bmiHeader.biWidth = width;
  bitmap_info.bmiHeader.biHeight = -height;
  bitmap_info.bmiHeader.biPlanes = 1;
  bitmap_info.bmiHeader.biBitCount = 32;
  bitmap_info.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  HBITMAP bitmap =
      ::CreateDIBSection(memory_dc, &bitmap_info, DIB_RGB_COLORS, &bits,
                         nullptr, 0);

  if (!bitmap) {
    ::DeleteDC(memory_dc);
    ::ReleaseDC(nullptr, screen_dc);

    return;
  }

  HGDIOBJ previous = ::SelectObject(memory_dc, bitmap);

  {
    Gdiplus::Graphics graphics(memory_dc);
    graphics.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    graphics.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAlias);
    graphics.Clear(Gdiplus::Color(0, 0, 0, 0));

    // One unified dark-glass capsule: compact lock chip at rest, expands
    // smoothly into `[🔒 点击解锁]` on hover without any seam.
    Gdiplus::GraphicsPath capsule;
    BuildRoundedBarPath(capsule, inset, inset, pill_w, pill_h, radius);

    const BYTE bg_alpha = grip_hovered_ ? 0xDC : 0x8C;
    Gdiplus::LinearGradientBrush fill(
        Gdiplus::RectF(inset, inset, pill_w, pill_h),
        Gdiplus::Color(bg_alpha, 28, 32, 42),
        Gdiplus::Color(bg_alpha, 16, 19, 26),
        Gdiplus::LinearGradientModeVertical);
    graphics.FillPath(&fill, &capsule);

    Gdiplus::Pen edge(
        Gdiplus::Color(grip_hovered_ ? 0x46 : 0x28, 255, 255, 255),
        std::max(1.0f, dpi_scale_));
    graphics.DrawPath(&edge, &capsule);

    const float icon_slot = 28.0f * dpi_scale_;
    const Gdiplus::RectF glyph_box(
        grip_hovered_ ? (6.0f * dpi_scale_) : ((width - icon_slot) * 0.5f),
        (height - icon_slot) * 0.5f, icon_slot, icon_slot);
    DrawGlyph(graphics, "lock", glyph_box,
              grip_hovered_ ? Gdiplus::Color(0xFF, 147, 197, 253)
                            : Gdiplus::Color(0xD8, 226, 232, 244),
              dpi_scale_);

    if (grip_hovered_) {
      // "点击解锁" as universal-character escapes.
      const wchar_t* label = L"\u70b9\u51fb\u89e3\u9501";
      const std::wstring resolved = EffectiveFontFamily(state_.font_family);
      const Gdiplus::FontFamily effective(resolved.c_str());

      Gdiplus::StringFormat format;
      format.SetAlignment(Gdiplus::StringAlignmentNear);
      format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                            Gdiplus::StringFormatFlagsNoClip);

      const float text_x = glyph_box.X + glyph_box.Width - 2.0f * dpi_scale_;
      const float text_w =
          std::max(1.0f, static_cast<float>(width) - text_x - 10.0f * dpi_scale_);
      Gdiplus::GraphicsPath text;
      text.AddString(label, -1, &effective, Gdiplus::FontStyleRegular,
                     12.0f * dpi_scale_,
                     Gdiplus::RectF(text_x, inset, text_w, pill_h), &format);

      Gdiplus::SolidBrush text_brush(Gdiplus::Color(0xF0, 241, 245, 249));
      graphics.FillPath(&text_brush, &text);
    }
  }

  POINT destination{grip_bounds_.left, grip_bounds_.top};
  POINT source{0, 0};
  SIZE size{width, height};
  BLENDFUNCTION blend{};
  blend.BlendOp = AC_SRC_OVER;
  blend.SourceConstantAlpha = 255;
  blend.AlphaFormat = AC_SRC_ALPHA;

  ::UpdateLayeredWindow(grip_hwnd_, screen_dc, &destination, &size, memory_dc,
                        &source, 0, &blend, ULW_ALPHA);

  ::SelectObject(memory_dc, previous);
  ::DeleteObject(bitmap);
  ::DeleteDC(memory_dc);
  ::ReleaseDC(nullptr, screen_dc);
}

LRESULT DesktopLyricWindow::GripWindowProc(HWND hwnd, UINT message,
                                           WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_MOUSEMOVE: {
      if (!grip_hovered_) {
        grip_hovered_ = true;
        revealed_ = true;

        TRACKMOUSEEVENT track{};
        track.cbSize = sizeof(track);
        track.dwFlags = TME_LEAVE;
        track.hwndTrack = hwnd;
        ::TrackMouseEvent(&track);

        // Expand the capsule to fit `[🔒 点击解锁]` cleanly.
        const float text_width = MeasureTextWidth(
            L"\u70b9\u51fb\u89e3\u9501", state_.font_family,
            12.0f * dpi_scale_);
        const int width = static_cast<int>(44.0f * dpi_scale_ + text_width);
        ::SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, width,
                       static_cast<int>(36.0f * dpi_scale_),
                       SWP_NOMOVE | SWP_NOACTIVATE);

        ApplyClickThrough();
        Paint();
        PaintGrip();
      }

      return 0;
    }

    case WM_MOUSELEAVE: {
      grip_hovered_ = false;
      ::SetWindowPos(hwnd, HWND_TOPMOST, 0, 0,
                     static_cast<int>(30.0f * dpi_scale_),
                     static_cast<int>(36.0f * dpi_scale_),
                     SWP_NOMOVE | SWP_NOACTIVATE);
      PaintGrip();

      // The cursor may have moved straight onto the overlay; the reveal
      // then ends when the overlay's own leave fires, not here.
      POINT cursor{};
      ::GetCursorPos(&cursor);

      RECT main{};
      const HWND main_hwnd = hwnd_.load();

      if (main_hwnd) {
        ::GetWindowRect(main_hwnd, &main);
      }

      if (!main_hwnd || !::PtInRect(&main, cursor)) {
        revealed_ = false;
        ApplyClickThrough();
        Paint();
      }

      return 0;
    }

    case WM_LBUTTONUP: {
      SetPendingAction("unlock");

      return 0;
    }

    case WM_DESTROY: {
      // The main window's WM_DESTROY posts the quit; the grip says nothing.
      return 0;
    }
  }

  return ::DefWindowProc(hwnd, message, wparam, lparam);
}

std::string DesktopLyricWindow::HitTestControls(int x, int y) const {
  if (!controls_visible_) {
    return std::string();
  }

  for (const auto& entry : control_hit_areas_) {
    const Gdiplus::RectF& box = entry.second;

    if (x >= box.X && x <= box.X + box.Width && y >= box.Y &&
        y <= box.Y + box.Height) {
      return entry.first;
    }
  }

  return std::string();
}

LRESULT DesktopLyricWindow::WindowProc(HWND hwnd, UINT message,
                                       WPARAM wparam, LPARAM lparam) {
  if (hwnd == grip_hwnd_) {
    return GripWindowProc(hwnd, message, wparam, lparam);
  }

  switch (message) {
    case kMessageStateChanged:
    case kMessageBoundsChanged:
    case kMessageShow: {
      if (!hwnd) {
        return 0;
      }

      if (message == kMessageBoundsChanged) {
        RECT bounds{};
        bool is_explicit = false;
        LyricWindowState snapshot;

        {
          std::lock_guard<std::mutex> lock(mutex_);
          bounds = bounds_;
          is_explicit = bounds_explicit_;
          snapshot = state_;
        }

        if (is_explicit) {
          // SWP_NOACTIVATE keeps the overlay from stealing focus.
          ::SetWindowPos(hwnd, HWND_TOPMOST, bounds.left, bounds.top,
                         bounds.right - bounds.left, bounds.bottom - bounds.top,
                         SWP_NOACTIVATE);
        } else {
          UpdateAutoBounds(snapshot);
        }
      }

      if (message == kMessageShow) {
        if (!visible_.load()) {
          // Fade in from transparent: an overlay that flashes on reads as a
          // glitch; one that surfaces reads as intentional.
          window_alpha_ = 0;
          window_fade_dir_ = 1;
          ::SetTimer(hwnd, 3, 16, nullptr);
          ::ShowWindow(hwnd, SW_SHOWNOACTIVATE);
          visible_ = true;
        }
      }

      if (visible_.load()) {
        // Re-assert topmost: another topmost window may have appeared since.
        ::SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                       SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
      }

      Paint();

      return 0;
    }

    case kMessageHide: {
      if (hwnd && visible_.load()) {
        // Fade out first; the timer's last step performs the hide itself.
        window_fade_dir_ = -1;
        ::SetTimer(hwnd, 3, 16, nullptr);
      } else if (hwnd) {
        ::ShowWindow(hwnd, SW_HIDE);
      }

      visible_ = false;
      UpdateGrip();

      return 0;
    }

    case kMessageQuit: {
      if (hwnd) {
        ::DestroyWindow(hwnd);
      }

      return 0;
    }

    case WM_MOUSEMOVE: {
      if (dragging_) {
        // A grab cursor while the overlay follows the hand.
        ::SetCursor(::LoadCursor(nullptr, IDC_SIZEALL));

        POINT cursor{};
        ::GetCursorPos(&cursor);

        ::SetWindowPos(hwnd, HWND_TOPMOST,
                       drag_window_.left + (cursor.x - drag_origin_.x),
                       drag_window_.top + (cursor.y - drag_origin_.y),
                       drag_window_.right - drag_window_.left,
                       drag_window_.bottom - drag_window_.top,
                       SWP_NOACTIVATE);

        return 0;
      }

      const int x = GET_X_LPARAM(lparam);
      const int y = GET_Y_LPARAM(lparam);
      const std::string action = HitTestControls(x, y);
      const bool highlight_changed = action != hovered_action_;

      hovered_action_ = action;

      if (!hovered_) {
        hovered_ = true;

        TRACKMOUSEEVENT track{};
        track.cbSize = sizeof(track);
        track.dwFlags = TME_LEAVE;
        track.hwndTrack = hwnd;
        ::TrackMouseEvent(&track);

        Paint();
      } else if (highlight_changed) {
        Paint();
      }

      return 0;
    }

    case WM_MOUSELEAVE: {
      hovered_ = false;
      hovered_action_.clear();

      if (revealed_) {
        // The reveal came from the grip; leaving the overlay ends it.
        revealed_ = false;
        ApplyClickThrough();
      }

      Paint();

      return 0;
    }

    case WM_LBUTTONDOWN: {
      const int x = GET_X_LPARAM(lparam);
      const int y = GET_Y_LPARAM(lparam);

      pressed_action_ = HitTestControls(x, y);

      if (!pressed_action_.empty()) {
        Paint();
        return 0;
      }

      if (!Snapshot().locked) {
        dragging_ = true;
        ::GetCursorPos(&drag_origin_);

        RECT window{};
        ::GetWindowRect(hwnd, &window);
        drag_window_ = window;
        ::SetCapture(hwnd);
      }

      return 0;
    }

    case WM_LBUTTONUP: {
      if (dragging_) {
        dragging_ = false;
        ::ReleaseCapture();

        return 0;
      }

      if (!pressed_action_.empty()) {
        const std::string action = pressed_action_;
        pressed_action_.clear();
        Paint();

        if (action == "menu") {
          // The strip's menu button pops the same menu the right click does,
          // anchored just under the button.
          for (const auto& entry : control_hit_areas_) {
            if (entry.first == "menu") {
              const Gdiplus::RectF& box = entry.second;
              POINT origin{static_cast<int>(box.X), static_cast<int>(box.Y + box.Height + 4.0f)};
              ::ClientToScreen(hwnd, &origin);
              ShowContextMenu(origin.x, origin.y);

              return 0;
            }
          }
        }

        SetPendingAction(action);
      }

      return 0;
    }

    case WM_CONTEXTMENU: {
      // lparam carries screen coordinates; -1/-1 means keyboard-invoked
      // (Shift+F10 / menu key) — anchor near the overlay's mid-left then.
      ShowContextMenu(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));

      return 0;
    }

    case WM_TIMER: {
      if (wparam == 1) {
        if (::GetTickCount64() < lock_hint_until_) {
          break;
        }

        ::KillTimer(hwnd, 1);
        lock_hint_active_ = false;
        ApplyClickThrough();
        Paint();

        return 0;
      }

      if (wparam == 2) {
        // The chrome reveal: one ninth of the travel per 16 ms tick — about
        // 150 ms end to end.
        strip_anim_ = std::clamp(
            strip_anim_ + (strip_anim_dir_ > 0 ? 1.0f / 9.0f : -1.0f / 9.0f),
            0.0f, 1.0f);

        if (strip_anim_ <= 0.0f || strip_anim_ >= 1.0f) {
          ::KillTimer(hwnd, 2);
          strip_anim_dir_ = 0;
        }

        Paint();

        return 0;
      }

      if (wparam == 3) {
        // The window fade: seventeen alpha steps a tick, about 240 ms.
        window_alpha_ = static_cast<BYTE>(std::clamp(
            static_cast<int>(window_alpha_) + window_fade_dir_ * 17, 0, 255));

        if (window_alpha_ == 0 || window_alpha_ == 255) {
          ::KillTimer(hwnd, 3);

          if (window_alpha_ == 0) {
            // The fade-out's last step lands the actual hide.
            ::ShowWindow(hwnd, SW_HIDE);
            window_fade_dir_ = 0;
          } else {
            window_fade_dir_ = 0;
          }
        }

        Paint();

        return 0;
      }

      break;
    }

    case WM_DESTROY:
      if (grip_hwnd_) {
        ::DestroyWindow(grip_hwnd_);
        grip_hwnd_ = nullptr;
      }

      ::PostQuitMessage(0);

      return 0;

    case WM_NCHITTEST:
      return HTCLIENT;

    default:
      break;
  }

  return ::DefWindowProc(hwnd, message, wparam, lparam);
}

void DesktopLyricWindow::SetPendingAction(const std::string& action) {
  // The overlay's buttons speak the same action vocabulary as the Dart
  // protocol; only the play/pause pair is drawn from the playing state and has
  // to collapse back to "toggle".
  std::string resolved = action;

  if (resolved == "toggle_play" || resolved == "toggle_pause") {
    resolved = "toggle";
  }

  if (on_action_) {
    on_action_(resolved);
  }
}

// Menu item ids — never shown, only mapped back to action names.
enum ContextMenuItem {
  kMenuFontSmaller = 1,
  kMenuFontLarger,
  kMenuBubbleOff,
  kMenuBubbleSpace,
  kMenuBubbleOcean,
  kMenuBubbleSnow,
  kMenuBubbleRomance,
  kMenuBubbleForest,
  kMenuSeekBack,
  kMenuSeekForward,
  kMenuResetOffset,
  kMenuPrevious,
  kMenuToggle,
  kMenuNext,
  kMenuToggleTranslation,
  kMenuToggleRomanization,
  kMenuToggleTraditional,
  kMenuToggleSingleLine,
  kMenuOpenSettings,
};

void DesktopLyricWindow::ShowContextMenu(int screen_x, int screen_y) {
  const HWND hwnd = hwnd_.load();

  if (!hwnd || Snapshot().locked) {
    return;
  }

  // Snapshot once: the flags and the play/pause wording must read coherently.
  const LyricWindowState state = Snapshot();

  const HMENU menu = ::CreatePopupMenu();

  if (!menu) {
    return;
  }

  // Labels hardcoded in Chinese, matching the grip's 点击解锁 toast: the
  // overlay window lives outside the Flutter tree and has no access to the
  // app's localization.
  ::AppendMenuW(menu, MF_STRING, kMenuFontSmaller, L"\u5b57\u4f53\u5927\u5c0f \u2212");
  ::AppendMenuW(menu, MF_STRING, kMenuFontLarger, L"\u5b57\u4f53\u5927\u5c0f +");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

  const HMENU bubble_menu = ::CreatePopupMenu();
  ::AppendMenuW(bubble_menu, MF_STRING | (state.bubble_skin_path.empty() ? MF_CHECKED : 0u),
                kMenuBubbleOff, L"\u5173\u95ed\u6b4c\u8bcd\u6c14\u6ce1");
  ::AppendMenuW(bubble_menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(bubble_menu, MF_STRING, kMenuBubbleSpace, L"\u795e\u79d8\u592a\u7a7a");
  ::AppendMenuW(bubble_menu, MF_STRING, kMenuBubbleOcean, L"\u84dd\u8272\u6d77\u6d0b");
  ::AppendMenuW(bubble_menu, MF_STRING, kMenuBubbleSnow, L"\u51ac\u96ea\u7eb7\u98de");
  ::AppendMenuW(bubble_menu, MF_STRING, kMenuBubbleRomance, L"\u6d6a\u6f2b\u7231\u60c5");
  ::AppendMenuW(bubble_menu, MF_STRING, kMenuBubbleForest, L"\u68ee\u6797\u6e05\u6668");
  ::AppendMenuW(menu, MF_STRING | MF_POPUP, reinterpret_cast<UINT_PTR>(bubble_menu),
                L"\u6c14\u6ce1\u76ae\u80a4");

  const HMENU lyric_menu = ::CreatePopupMenu();
  ::AppendMenuW(lyric_menu, MF_STRING, kMenuSeekBack, L"\u6b4c\u8bcd\u540e\u9000 0.5\u79d2");
  ::AppendMenuW(lyric_menu, MF_STRING, kMenuSeekForward, L"\u6b4c\u8bcd\u524d\u8fdb 0.5\u79d2");
  ::AppendMenuW(lyric_menu, MF_STRING, kMenuResetOffset, L"\u6b4c\u8bcd\u504f\u79fb\u5f52\u96f6");
  ::AppendMenuW(lyric_menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(lyric_menu, MF_STRING, kMenuPrevious, L"\u4e0a\u4e00\u9996");
  ::AppendMenuW(lyric_menu, MF_STRING, kMenuToggle,
                state.playing ? L"\u6682\u505c" : L"\u64ad\u653e");
  ::AppendMenuW(lyric_menu, MF_STRING, kMenuNext, L"\u4e0b\u4e00\u9996");
  ::AppendMenuW(menu, MF_STRING | MF_POPUP, reinterpret_cast<UINT_PTR>(lyric_menu),
                L"\u6b4c\u8bcd\u64cd\u4f5c");

  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING | (state.show_translation ? MF_CHECKED : 0u),
                kMenuToggleTranslation, L"\u7ffb\u8bd1\u6b4c\u8bcd");
  ::AppendMenuW(menu, MF_STRING | (state.show_romanization ? MF_CHECKED : 0u),
                kMenuToggleRomanization, L"\u97f3\u8bd1\u6b4c\u8bcd");
  ::AppendMenuW(menu, MF_STRING | (state.show_traditional ? MF_CHECKED : 0u),
                kMenuToggleTraditional, L"\u663e\u793a\u7e41\u4f53\u6b4c\u8bcd");
  // The product has no furigana annotator yet; the reference menus show it
  // greyed, and so does ours — the slot says the feature was considered.
  ::AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, L"\u65e5\u8bed\u5047\u540d\u673a\u5668\u6807\u6ce8");
  ::AppendMenuW(menu, MF_STRING | (state.single_line ? MF_CHECKED : 0u),
                kMenuToggleSingleLine, L"\u5207\u6362\u5355\u884c");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kMenuOpenSettings, L"\u66f4\u591a\u8bbe\u7f6e");

  POINT pt{screen_x, screen_y};

  if (pt.x < 0 && pt.y < 0) {
    RECT window{};
    ::GetWindowRect(hwnd, &window);
    pt.x = window.left + 40;
    pt.y = (window.top + window.bottom) / 2;
  }

  // TrackPopupMenu needs a foreground window or it will not dismiss on an
  // outside click; the overlay never activates itself, so borrow it just for
  // the menu's lifetime.
  ::SetForegroundWindow(hwnd);

  const int chosen =
      ::TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                       pt.x, pt.y, 0, hwnd, nullptr);
  ::PostMessage(hwnd, WM_NULL, 0, 0);
  ::DestroyMenu(menu);

  const char* action = nullptr;

  switch (chosen) {
    case kMenuFontSmaller:
      action = "fontSmaller";
      break;
    case kMenuFontLarger:
      action = "fontLarger";
      break;
    case kMenuBubbleOff:
      action = "bubbleOff";
      break;
    case kMenuBubbleSpace:
      action = "bubbleSkinSpace";
      break;
    case kMenuBubbleOcean:
      action = "bubbleSkinOcean";
      break;
    case kMenuBubbleSnow:
      action = "bubbleSkinSnow";
      break;
    case kMenuBubbleRomance:
      action = "bubbleSkinRomance";
      break;
    case kMenuBubbleForest:
      action = "bubbleSkinForest";
      break;
    case kMenuSeekBack:
      action = "seekLyricBack";
      break;
    case kMenuSeekForward:
      action = "seekLyricForward";
      break;
    case kMenuResetOffset:
      action = "resetLyricOffset";
      break;
    case kMenuPrevious:
      action = "previous";
      break;
    case kMenuToggle:
      action = "toggle";
      break;
    case kMenuNext:
      action = "next";
      break;
    case kMenuToggleTranslation:
      action = "toggleTranslation";
      break;
    case kMenuToggleRomanization:
      action = "toggleRomanization";
      break;
    case kMenuToggleTraditional:
      action = "toggleTraditional";
      break;
    case kMenuToggleSingleLine:
      action = "toggleSingleLine";
      break;
    case kMenuOpenSettings:
      action = "openSettings";
      break;
    default:
      break;
  }

  if (action) {
    SetPendingAction(action);
  }
}

Gdiplus::Bitmap* DesktopLyricWindow::BubbleSkin(const std::wstring& path) {
  if (path.empty()) {
    bubble_skin_.reset();
    bubble_skin_loaded_.clear();

    return nullptr;
  }

  if (path == bubble_skin_loaded_ && bubble_skin_) {
    return bubble_skin_.get();
  }

  bubble_skin_.reset(Gdiplus::Bitmap::FromFile(path.c_str(), FALSE));
  bubble_skin_loaded_ = path;

  if (bubble_skin_ && bubble_skin_->GetLastStatus() != Gdiplus::Ok) {
    // A missing or corrupt file leaves the text bare rather than drawing
    // garbage; the next path swap retries.
    bubble_skin_.reset();
    bubble_skin_loaded_.clear();
  }

  return bubble_skin_.get();
}

void DesktopLyricWindow::DrawBubble(Gdiplus::Graphics& graphics,
                                    const LyricWindowState& state, float width,
                                    float height, float chrome) {
  Gdiplus::Bitmap* skin = BubbleSkin(state.bubble_skin_path);

  if (!skin) {
    return;
  }

  // The bubble hugs the text block: under the control strip's headroom, down
  // to just above the hover progress strip (or a thin margin at rest).
  const float top = (lock_hint_active_ ? 50.0f : (12.0f + 44.0f * chrome)) * dpi_scale_;
  const float bottom_reserve = (chrome > 0.004f ? 42.0f : 16.0f) * dpi_scale_;
  const float bubble_x = 10.0f * dpi_scale_;
  const float bubble_y = top - 10.0f * dpi_scale_;
  const float bubble_w = std::max(40.0f, width - bubble_x * 2.0f);
  const float bubble_h =
      std::max(40.0f, height - bubble_y - bottom_reserve);
  const float radius = 20.0f * dpi_scale_;

  // Clip to the capsule so a stretched edge never pokes outside the rounded
  // silhouette, and keep a state snapshot: the clip must not outlive this
  // call even when the caller keeps painting (the grip, the toast).
  const Gdiplus::GraphicsState saved = graphics.Save();
  {
    Gdiplus::GraphicsPath capsule;
    BuildRoundedBarPath(capsule, bubble_x, bubble_y, bubble_w, bubble_h, radius);
    graphics.SetClip(&capsule, Gdiplus::CombineModeReplace);

    const double fade =
        std::clamp(state.opacity * std::clamp(state.bubble_opacity, 0.0, 1.0),
                   0.0, 1.0);

    // The skin fades with the text: an alpha-only colour matrix rides the
    // nine-slice draws, so the bubble never outshines a dimmed lyric.
    Gdiplus::ColorMatrix skin_fade = {{
        1.0f, 0.0f, 0.0f, 0.0f, 0.0f,
        0.0f, 1.0f, 0.0f, 0.0f, 0.0f,
        0.0f, 0.0f, 1.0f, 0.0f, 0.0f,
        0.0f, 0.0f, 0.0f, static_cast<Gdiplus::REAL>(fade), 0.0f,
        0.0f, 0.0f, 0.0f, 0.0f, 1.0f,
    }};
    Gdiplus::ImageAttributes skin_attributes;
    skin_attributes.SetColorMatrix(&skin_fade);

    // Nine-slice: 30% of the shorter side caps the fixed borders, so the
    // decorative corners stay proportional from the smallest to the widest
    // window.
    using Gdiplus::REAL;
    const REAL src_w = static_cast<REAL>(skin->GetWidth());
    const REAL src_h = static_cast<REAL>(skin->GetHeight());
    const REAL border = std::min(src_w, src_h) * 0.30f;
    const REAL mid_w = std::max(0.0f, src_w - border * 2.0f);
    const REAL mid_h = std::max(0.0f, src_h - border * 2.0f);
    const REAL dst_border = border * (bubble_w / std::max(1.0f, static_cast<float>(src_w)));
    const REAL dst_border_y =
        border * (bubble_h / std::max(1.0f, static_cast<float>(src_h)));
    const REAL inset_x = std::min(dst_border, bubble_w * 0.35f);
    const REAL inset_y = std::min(dst_border_y, bubble_h * 0.35f);
    const REAL center_w = std::max(1.0f, bubble_w - inset_x * 2.0f);
    const REAL center_h = std::max(1.0f, bubble_h - inset_y * 2.0f);

    const REAL sx[3] = {0.0f, border, border + mid_w};
    const REAL sy[3] = {0.0f, border, border + mid_h};
    const REAL sw[3] = {border, mid_w, border};
    const REAL sh[3] = {border, mid_h, border};
    const REAL dx[3] = {bubble_x, bubble_x + inset_x, bubble_x + inset_x + center_w};
    const REAL dy[3] = {bubble_y, bubble_y + inset_y, bubble_y + inset_y + center_h};
    const REAL dw[3] = {inset_x, center_w, inset_x};
    const REAL dh[3] = {inset_y, center_h, inset_y};

    for (int row = 0; row < 3; ++row) {
      for (int col = 0; col < 3; ++col) {
        if (sw[col] <= 0.0f || sh[row] <= 0.0f) {
          continue;
        }

        Gdiplus::RectF source(sx[col], sy[row], sw[col], sh[row]);
        Gdiplus::RectF destination(dx[col], dy[row], dw[col], dh[row]);
        // The float overload spells the source box as four REALs — there is
        // no (dest RectF, src RectF, unit) spelling in the SDK's headers.
        graphics.DrawImage(skin, destination, source.X, source.Y,
                           source.Width, source.Height, Gdiplus::UnitPixel,
                           &skin_attributes);
      }
    }
  }
  graphics.Restore(saved);
}

std::wstring DesktopLyricWindow::ResolveEffect(const LyricWindowState& state) {
  if (state.effect_id.empty() || state.effect_id == L"classic") {
    return L"classic";
  }

  if (state.effect_id != L"auto") {
    return state.effect_id;
  }

  // 智能推荐: a stable per-track flourish — the title hash picks among the
  // ambient presets, so the same song keeps its look across line changes.
  const std::wstring& seed = state.title.empty() ? state.text : state.title;
  std::uint32_t hash = 2166136261u;

  for (const wchar_t ch : seed) {
    hash ^= static_cast<std::uint32_t>(ch);
    hash *= 16777619u;
  }

  switch (hash % 4) {
    case 0:
      return L"shimmer";
    case 1:
      return L"breathe";
    case 2:
      return L"starlight";
    default:
      return L"wave";
  }
}

void DesktopLyricWindow::Paint() {
  const HWND hwnd = hwnd_.load();

  if (!hwnd) {
    return;
  }

  RECT window{};
  ::GetWindowRect(hwnd, &window);

  const int width = window.right - window.left;
  const int height = window.bottom - window.top;

  if (width <= 0 || height <= 0) {
    return;
  }

  const LyricWindowState state = Snapshot();

  ApplyClickThrough();

  HDC screen_dc = ::GetDC(nullptr);
  HDC memory_dc = ::CreateCompatibleDC(screen_dc);

  BITMAPINFO bitmap_info{};
  bitmap_info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bitmap_info.bmiHeader.biWidth = width;
  bitmap_info.bmiHeader.biHeight = -height;  // Top-down.
  bitmap_info.bmiHeader.biPlanes = 1;
  bitmap_info.bmiHeader.biBitCount = 32;
  bitmap_info.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  HBITMAP bitmap = ::CreateDIBSection(memory_dc, &bitmap_info, DIB_RGB_COLORS,
                                      &bits, nullptr, 0);

  if (!bitmap) {
    ::DeleteDC(memory_dc);
    ::ReleaseDC(nullptr, screen_dc);

    return;
  }

  HGDIOBJ previous = ::SelectObject(memory_dc, bitmap);

  {
    Gdiplus::Graphics graphics(memory_dc);
    graphics.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    graphics.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAlias);
    // The DIB arrives uninitialised; without clearing, the transparent parts
    // of the overlay show garbage.
    graphics.Clear(Gdiplus::Color(0, 0, 0, 0));

    // The backdrop only appears when the viewer is on the overlay: a lyric
    // bar floating over the desktop needs no grey card behind the words —
    // the text's own shadow carries legibility — but the control strip
    // reads better with something behind it. The chrome *glides*: an eased
    // amount 0…1 drives the backdrop, the strip and how far the text sits
    // from the top, so hover reads as the bar sliding out, not snapping in.
    const bool wants_chrome =
        controls_visible_ && (hovered_ || revealed_) && !lock_hint_active_;
    const float chrome_target = wants_chrome ? 1.0f : 0.0f;

    if (strip_anim_ != chrome_target) {
      const int wanted_dir = chrome_target > strip_anim_ ? 1 : -1;

      if (strip_anim_dir_ != wanted_dir) {
        strip_anim_dir_ = wanted_dir;

        if (hwnd) {
          ::SetTimer(hwnd, 2, 16, nullptr);
        }
      }
    }

    const float eased =
        strip_anim_ * strip_anim_ * (3.0f - 2.0f * strip_anim_);

    // Subtle rounded drag surface on hover so the draggable bounds are clear;
    // at rest (`eased == 0`) the lyrics float directly over the desktop.
    if (eased > 0.004f) {
      const float frame_inset = 4.0f * dpi_scale_;
      const float frame_w = std::max(1.0f, static_cast<float>(width) - frame_inset * 2.0f);
      const float frame_h = std::max(1.0f, static_cast<float>(height) - frame_inset * 2.0f);
      Gdiplus::GraphicsPath frame;
      BuildRoundedBarPath(frame, frame_inset, frame_inset, frame_w, frame_h,
                          16.0f * dpi_scale_);
      Gdiplus::SolidBrush frame_fill(
          Gdiplus::Color(static_cast<BYTE>(44 * eased), 12, 15, 22));
      graphics.FillPath(&frame_fill, &frame);
      Gdiplus::Pen frame_edge(
          Gdiplus::Color(static_cast<BYTE>(28 * eased), 255, 255, 255),
          std::max(1.0f, dpi_scale_));
      graphics.DrawPath(&frame_edge, &frame);
    }

    // The bubble skin sits under the words but over the hover frame.
    if (!state.bubble_skin_path.empty()) {
      DrawBubble(graphics, state, static_cast<float>(width),
                 static_cast<float>(height), eased);
    }

    LayoutControls();

    const float base = static_cast<float>(state.font_size) * dpi_scale_;
    // Reserve clean headroom for the 42dp floating pill when hovered (or the
    // 34dp lock toast while locking) so text never collides with chrome.
    const float top_chrome_offset =
        lock_hint_active_ ? 46.0f : (10.0f + 44.0f * eased);
    const float top = top_chrome_offset * dpi_scale_;

    if (eased > 0.004f) {
      DrawControls(graphics, state, eased);
    }

    // Harmonize secondary text tint softly with the user's chosen lyric colour.
    const auto blend_secondary = [](std::uint32_t primary, BYTE alpha) {
      const BYTE pr = static_cast<BYTE>((primary >> 16) & 0xFF);
      const BYTE pg = static_cast<BYTE>((primary >> 8) & 0xFF);
      const BYTE pb = static_cast<BYTE>(primary & 0xFF);
      const BYTE r = static_cast<BYTE>((255 * 3 + pr) / 4);
      const BYTE g = static_cast<BYTE>((255 * 3 + pg) / 4);
      const BYTE b = static_cast<BYTE>((255 * 3 + pb) / 4);
      return (static_cast<std::uint32_t>(alpha) << 24) |
             (static_cast<std::uint32_t>(r) << 16) |
             (static_cast<std::uint32_t>(g) << 8) |
             static_cast<std::uint32_t>(b);
    };
    const std::uint32_t translation_color = blend_secondary(state.text_color, 0xDC);
    const std::uint32_t next_line_color = blend_secondary(state.text_color, 0x8A);

    const float text_height = base * 1.28f;
    const float line_gap = static_cast<float>(state.line_gap) * dpi_scale_;
    const float bottom_reserve = (eased > 0.004f ? 34.0f : 12.0f) * dpi_scale_;
    const float bottom_limit = static_cast<float>(height) - bottom_reserve;

    if (state.vertical) {
      // Vertical-rl: the slots sit side by side, the current line owning the
      // right edge, each slot's columns flowing leftwards.
      const float column_area =
          std::max(40.0f * dpi_scale_, bottom_limit - top);
      const float inset = 18.0f * dpi_scale_;
      float right = static_cast<float>(width) - inset;

      const float main_taken = DrawVerticalLine(
          graphics, state.text, right, top, column_area, base,
          state.bold_line, state.text_color, state);
      right -= main_taken + line_gap;

      if (state.has_lyrics && !state.translation.empty()) {
        const float taken = DrawVerticalLine(
            graphics, state.translation, right, top, column_area,
            base * 0.44f, state.bold_extended, translation_color, state);
        right -= taken + line_gap;
      }

      if (state.has_lyrics && !state.single_line && !state.next_line.empty() &&
          width > 140) {
        DrawVerticalLine(graphics, state.next_line, right, top, column_area,
                         base * 0.36f, false, next_line_color, state);
      }
    } else {
      // A new line crossfades in place over the old one: a lyric that snaps
      // mid-bar reads as a glitch, a quarter-second dissolve reads as the
      // song moving on. The fade rides in through the colour's alpha.
      const ULONGLONG now = ::GetTickCount64();

      if (state.text != painted_text_) {
        fading_text_ = painted_text_;
        fade_started_ = now;
        painted_text_ = state.text;
      }

      const double line_fade = std::clamp(
          (now - fade_started_) / static_cast<double>(kLineFadeMillis), 0.0,
          1.0);
      const Gdiplus::RectF main_bounds(
          0.0f, top, static_cast<Gdiplus::REAL>(width), text_height);
      const double main_karaoke = state.has_lyrics ? state.progress : -1.0;
      // Effects dress the main line only; the vertical layout keeps its plain
      // columns (a flourish there has no ink box to ride on).
      const std::wstring effect = ResolveEffect(state);

      if (line_fade < 1.0 && !fading_text_.empty()) {
        DrawLine(graphics, fading_text_, main_bounds, base, state.bold_line,
                 ScaledAlpha(state.text_color, 1.0 - line_fade), state,
                 main_karaoke);
      }

      // The current line sweeps with the song when the words are timed;
      // translation and the next line stay plain.
      if (effect == L"wave") {
        DrawWaveLine(graphics, state.text, main_bounds, base,
                     line_fade < 1.0 ? ScaledAlpha(state.text_color, line_fade)
                                     : state.text_color,
                     state, main_karaoke, line_fade, now);
      } else {
        DrawLine(graphics, state.text, main_bounds, base, state.bold_line,
                 line_fade < 1.0 ? ScaledAlpha(state.text_color, line_fade)
                                 : state.text_color,
                 state, main_karaoke, effect, now);
      }

      float cursor = top + text_height + line_gap;

      if (state.has_lyrics && !state.translation.empty()) {
        const float trans_h = base * 0.54f;
        if (cursor + trans_h * 0.6f <= bottom_limit) {
          DrawLine(graphics, state.translation,
                   Gdiplus::RectF(0.0f, cursor, static_cast<Gdiplus::REAL>(width),
                                  trans_h),
                   base * 0.44f, state.bold_extended, translation_color, state);
          cursor += trans_h + line_gap * 0.7f;
        }
      }

      if (state.has_lyrics && !state.single_line && !state.next_line.empty()) {
        const float next_h = base * 0.46f;
        if (cursor + next_h <= bottom_limit) {
          DrawLine(graphics, state.next_line,
                   Gdiplus::RectF(0.0f, cursor, static_cast<Gdiplus::REAL>(width),
                                  next_h),
                   base * 0.36f, false, next_line_color, state);
        }
      }
    }

    if (lock_hint_active_) {
      // Sleek dark-glass toast capsule: "已锁定 · 悬停右侧锁标解锁"
      const wchar_t* hint =
          L"\u5df2\u9501\u5b9a \u00b7 \u60ac\u505c\u53f3\u4fa7\u9501\u6807\u89e3\u9501";
      const float hint_size = 12.0f * dpi_scale_;
      const float hint_text_w =
          MeasureTextWidth(hint, state.font_family, hint_size);
      const float pill_w =
          std::min(static_cast<float>(width) - 24.0f * dpi_scale_,
                   hint_text_w + 34.0f * dpi_scale_);
      const float pill_h = 32.0f * dpi_scale_;
      const float pill_x = (static_cast<float>(width) - pill_w) * 0.5f;
      const float pill_y = 8.0f * dpi_scale_;

      Gdiplus::GraphicsPath toast;
      BuildRoundedBarPath(toast, pill_x, pill_y, pill_w, pill_h, pill_h * 0.5f);
      Gdiplus::SolidBrush toast_fill(Gdiplus::Color(0xDC, 18, 22, 30));
      graphics.FillPath(&toast_fill, &toast);
      Gdiplus::Pen toast_edge(Gdiplus::Color(0x46, 147, 197, 253),
                              std::max(1.0f, dpi_scale_));
      graphics.DrawPath(&toast_edge, &toast);

      const std::wstring resolved = EffectiveFontFamily(state.font_family);
      const Gdiplus::FontFamily effective(resolved.c_str());
      Gdiplus::StringFormat format;
      format.SetAlignment(Gdiplus::StringAlignmentCenter);
      format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                            Gdiplus::StringFormatFlagsNoClip);

      Gdiplus::GraphicsPath label_path;
      label_path.AddString(hint, -1, &effective, Gdiplus::FontStyleRegular,
                           hint_size,
                           Gdiplus::RectF(pill_x, pill_y, pill_w, pill_h),
                           &format);
      Gdiplus::SolidBrush label_brush(Gdiplus::Color(0xF2, 226, 238, 255));
      graphics.FillPath(&label_brush, &label_path);
    }

    // Hover reveals the compact progress & loudness meters cleanly; at rest
    // the desktop stays uncluttered with lyrics alone.
    if (eased > 0.004f) {
      DrawProgress(graphics, state, eased);
      DrawLoudness(graphics, state, eased);
    }
  }

  // Lock state and bounds may have changed with this repaint; the grip
  // follows them. (No-op unless locked.)
  UpdateGrip();

  POINT destination{window.left, window.top};
  POINT source{0, 0};
  SIZE size{width, height};
  BLENDFUNCTION blend{};
  blend.BlendOp = AC_SRC_OVER;
  blend.SourceConstantAlpha = window_alpha_;
  blend.AlphaFormat = AC_SRC_ALPHA;

  ::UpdateLayeredWindow(hwnd, screen_dc, &destination, &size, memory_dc, &source,
                        0, &blend, ULW_ALPHA);

  ::SelectObject(memory_dc, previous);
  ::DeleteObject(bitmap);
  ::DeleteDC(memory_dc);
  ::ReleaseDC(nullptr, screen_dc);
}

void DesktopLyricWindow::LayoutControls() {
  control_hit_areas_.clear();

  RECT window{};
  const HWND hwnd = hwnd_.load();

  if (hwnd) {
    ::GetWindowRect(hwnd, &window);
  }

  const float width = static_cast<float>(window.right - window.left);
  const float btn_size = 28.0f * dpi_scale_;
  const float play_size = 32.0f * dpi_scale_;
  const float btn_gap = 6.0f * dpi_scale_;
  const float group_gap = 16.0f * dpi_scale_;  // holds the vertical hairline
  const float pad_x = 14.0f * dpi_scale_;
  const float pill_h = 42.0f * dpi_scale_;
  const float pill_y = 6.0f * dpi_scale_;
  const float center_y = pill_y + pill_h * 0.5f;

  // Transport group (previous, toggle_play, next) + divider + utility (lock,
  // close) + divider + lyric tools (font −/+, the context-menu button).
  const float buttons_w =
      btn_size * 7.0f + play_size + btn_gap * 6.0f + group_gap * 2.0f;

  // Song title left of the buttons when available, capped cleanly so the pill
  // stays well inside the window width.
  float title_slot_w = 0.0f;
  const float title_gap = 14.0f * dpi_scale_;
  const float max_title_w =
      std::max(0.0f, std::min(176.0f * dpi_scale_,
                              width - buttons_w - pad_x * 2.0f - 48.0f * dpi_scale_));

  if (!state_.title.empty() && max_title_w >= 48.0f * dpi_scale_) {
    const float measured =
        MeasureTextWidth(state_.title, state_.font_family, 12.0f * dpi_scale_);
    title_slot_w = std::min(measured + title_gap, max_title_w);
  }

  const float total = buttons_w + pad_x * 2.0f + title_slot_w;
  const float pill_x = (width - total) * 0.5f;
  float x = pill_x + pad_x;

  if (title_slot_w > 0.0f) {
    control_title_rect_ = Gdiplus::RectF(
        x, pill_y, std::max(1.0f, title_slot_w - title_gap), pill_h);
    x += title_slot_w;
  } else {
    control_title_rect_ = Gdiplus::RectF(0.0f, 0.0f, 0.0f, 0.0f);
  }

  const auto push_btn = [&](const char* name, float s, float extra_gap) {
    control_hit_areas_.emplace_back(
        std::string(name), Gdiplus::RectF(x, center_y - s * 0.5f, s, s));
    x += s + extra_gap;
  };

  push_btn("previous", btn_size, btn_gap);
  push_btn("toggle_play", play_size, btn_gap);
  push_btn("next", btn_size, group_gap);
  push_btn("lock", btn_size, btn_gap);
  push_btn("close", btn_size, group_gap);
  push_btn("fontSmaller", btn_size, btn_gap);
  push_btn("fontLarger", btn_size, btn_gap);
  push_btn("menu", btn_size, 0.0f);

  control_pill_rect_ = Gdiplus::RectF(pill_x, pill_y, total, pill_h);
}

void DesktopLyricWindow::DrawControls(Gdiplus::Graphics& graphics,
                                      const LyricWindowState& state,
                                      float anim) {
  const Gdiplus::RectF& box = control_pill_rect_;
  const float radius = box.Height * 0.5f;

  // Soft ambient shadow beneath the floating control pill.
  {
    Gdiplus::GraphicsPath shadow;
    BuildRoundedBarPath(shadow, box.X, box.Y + 3.0f * dpi_scale_, box.Width,
                        box.Height, radius);
    Gdiplus::SolidBrush shadow_brush(
        Gdiplus::Color(static_cast<BYTE>(64 * anim), 0, 0, 0));
    graphics.FillPath(&shadow_brush, &shadow);
  }

  // Dark-frosted glass capsule with subtle vertical depth + top-lit rim.
  {
    Gdiplus::GraphicsPath pill;
    BuildRoundedBarPath(pill, box.X, box.Y, box.Width, box.Height, radius);

    Gdiplus::LinearGradientBrush fill(
        box, Gdiplus::Color(static_cast<BYTE>(226 * anim), 28, 32, 42),
        Gdiplus::Color(static_cast<BYTE>(238 * anim), 16, 19, 26),
        Gdiplus::LinearGradientModeVertical);
    graphics.FillPath(&fill, &pill);

    Gdiplus::Pen edge(
        Gdiplus::Color(static_cast<BYTE>(46 * anim), 255, 255, 255),
        std::max(1.0f, dpi_scale_));
    graphics.DrawPath(&edge, &pill);
  }

  const float divider_h = 16.0f * dpi_scale_;
  const float divider_top = box.Y + (box.Height - divider_h) * 0.5f;
  Gdiplus::Pen divider(
      Gdiplus::Color(static_cast<BYTE>(38 * anim), 255, 255, 255),
      std::max(1.0f, dpi_scale_));

  // Song title, left of the transport buttons.
  if (control_title_rect_.Width > 1.0f) {
    const std::wstring resolved = EffectiveFontFamily(state_.font_family);
    const Gdiplus::FontFamily effective(resolved.c_str());

    Gdiplus::StringFormat format;
    format.SetAlignment(Gdiplus::StringAlignmentNear);
    format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
    format.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);

    Gdiplus::GraphicsPath title_path;
    title_path.AddString(state_.title.c_str(), -1, &effective,
                         Gdiplus::FontStyleRegular, 12.0f * dpi_scale_,
                         control_title_rect_, &format);

    Gdiplus::SolidBrush brush(
        Gdiplus::Color(static_cast<BYTE>(214 * anim), 232, 236, 246));
    graphics.FillPath(&brush, &title_path);

    const float divider_x =
        control_title_rect_.X + control_title_rect_.Width + 7.0f * dpi_scale_;
    graphics.DrawLine(&divider, divider_x, divider_top, divider_x,
                      divider_top + divider_h);
  }

  // Group divider between transport (`next`) and window tools (`lock`), and
  // the second one between the tools and the lyric tools (font −/+ / menu).
  if (control_hit_areas_.size() >= 4) {
    const Gdiplus::RectF& next_box = control_hit_areas_[2].second;
    const Gdiplus::RectF& lock_box = control_hit_areas_[3].second;
    const float sep_x = (next_box.X + next_box.Width + lock_box.X) * 0.5f;
    graphics.DrawLine(&divider, sep_x, divider_top, sep_x,
                      divider_top + divider_h);
  }

  if (control_hit_areas_.size() >= 8) {
    const Gdiplus::RectF& close_box = control_hit_areas_[4].second;
    const Gdiplus::RectF& smaller_box = control_hit_areas_[5].second;
    const float sep_x = (close_box.X + close_box.Width + smaller_box.X) * 0.5f;
    graphics.DrawLine(&divider, sep_x, divider_top, sep_x,
                      divider_top + divider_h);
  }

  // Extract lyric colour to gently accent the hero Play/Pause pill when a
  // chromatic text colour is selected.
  const BYTE lr = static_cast<BYTE>((state.text_color >> 16) & 0xFF);
  const BYTE lg = static_cast<BYTE>((state.text_color >> 8) & 0xFF);
  const BYTE lb = static_cast<BYTE>(state.text_color & 0xFF);
  const bool chromatic =
      (std::max({lr, lg, lb}) - std::min({lr, lg, lb})) > 24;

  for (const auto& entry : control_hit_areas_) {
    const std::string& hit_id = entry.first;
    std::string glyph_id = hit_id;
    if (glyph_id == "toggle_play") {
      glyph_id = state.playing ? "toggle_pause" : "toggle_play";
    }

    // Match hover/pressed against the canonical hit id so pause still lights up.
    const bool hot = hit_id == hovered_action_;
    const bool pressed = hit_id == pressed_action_;
    const Gdiplus::RectF& rect = entry.second;
    const float cx = rect.X + rect.Width * 0.5f;
    const float cy = rect.Y + rect.Height * 0.5f;
    const float chip_r = rect.Width * 0.5f;

    Gdiplus::Color glyph_color(static_cast<BYTE>((hot ? 255 : 222) * anim), 240,
                               244, 252);

    if (hit_id == "toggle_play") {
      // Hero play/pause circular button with soft resting pill + bright hover.
      const BYTE fill_a = static_cast<BYTE>((pressed ? 92 : (hot ? 74 : 42)) * anim);
      const BYTE ring_a = static_cast<BYTE>((hot ? 112 : 62) * anim);
      Gdiplus::SolidBrush chip(chromatic
                                   ? Gdiplus::Color(fill_a, lr, lg, lb)
                                   : Gdiplus::Color(fill_a, 255, 255, 255));
      graphics.FillEllipse(&chip, cx - chip_r, cy - chip_r, chip_r * 2.0f,
                           chip_r * 2.0f);
      Gdiplus::Pen ring(chromatic ? Gdiplus::Color(ring_a, lr, lg, lb)
                                  : Gdiplus::Color(ring_a, 255, 255, 255),
                        std::max(1.0f, dpi_scale_));
      graphics.DrawEllipse(&ring, cx - chip_r, cy - chip_r, chip_r * 2.0f,
                           chip_r * 2.0f);
      glyph_color = Gdiplus::Color(static_cast<BYTE>(255 * anim), 255, 255, 255);
    } else if (hit_id == "close") {
      if (hot || pressed) {
        Gdiplus::SolidBrush chip(Gdiplus::Color(
            static_cast<BYTE>((pressed ? 108 : 76) * anim), 239, 68, 68));
        graphics.FillEllipse(&chip, cx - chip_r, cy - chip_r, chip_r * 2.0f,
                             chip_r * 2.0f);
        glyph_color =
            Gdiplus::Color(static_cast<BYTE>(255 * anim), 254, 226, 226);
      } else {
        glyph_color =
            Gdiplus::Color(static_cast<BYTE>(200 * anim), 226, 232, 244);
      }
    } else if (hit_id == "lock") {
      if (hot || pressed) {
        Gdiplus::SolidBrush chip(Gdiplus::Color(
            static_cast<BYTE>((pressed ? 92 : 60) * anim), 96, 165, 250));
        graphics.FillEllipse(&chip, cx - chip_r, cy - chip_r, chip_r * 2.0f,
                             chip_r * 2.0f);
        glyph_color =
            Gdiplus::Color(static_cast<BYTE>(255 * anim), 219, 234, 254);
      } else if (state.locked) {
        glyph_color =
            Gdiplus::Color(static_cast<BYTE>(255 * anim), 147, 197, 253);
      } else {
        glyph_color =
            Gdiplus::Color(static_cast<BYTE>(210 * anim), 226, 232, 244);
      }
    } else if (hot || pressed) {
      Gdiplus::SolidBrush chip(Gdiplus::Color(
          static_cast<BYTE>((pressed ? 68 : 44) * anim), 255, 255, 255));
      graphics.FillEllipse(&chip, cx - chip_r, cy - chip_r, chip_r * 2.0f,
                           chip_r * 2.0f);
      glyph_color = Gdiplus::Color(static_cast<BYTE>(255 * anim), 255, 255, 255);
    }

    DrawGlyph(graphics, glyph_id, rect, glyph_color, dpi_scale_);
  }
}

void DesktopLyricWindow::DrawProgress(Gdiplus::Graphics& graphics,
                                      const LyricWindowState& state,
                                      float chrome) {
  if (!state.has_lyrics || chrome <= 0.004f) {
    return;
  }

  RECT window{};
  const HWND hwnd = hwnd_.load();

  if (hwnd) {
    ::GetWindowRect(hwnd, &window);
  }

  const float width = static_cast<float>(window.right - window.left);
  const float height = static_cast<float>(window.bottom - window.top);
  const float progress =
      static_cast<float>(std::clamp(state.progress, 0.0, 1.0));

  const bool show_clock = state.duration_ms > 0;
  const float label_size = 10.5f * dpi_scale_;
  const float label_w = show_clock ? 40.0f * dpi_scale_ : 0.0f;
  const float label_gap = show_clock ? 8.0f * dpi_scale_ : 0.0f;
  const float max_total = std::min(width - 44.0f * dpi_scale_, 420.0f * dpi_scale_);
  const float track_width =
      std::max(60.0f * dpi_scale_, max_total - (label_w + label_gap) * 2.0f);
  const float total_w = track_width + (label_w + label_gap) * 2.0f;
  const float start_x = (width - total_w) * 0.5f;
  const float track_x = start_x + label_w + label_gap;

  const float bar_height = 3.0f * dpi_scale_;
  const float center_y = height - 16.0f * dpi_scale_;
  const float y = center_y - bar_height * 0.5f;

  // Match the fill softly to the lyric's own hue.
  const BYTE lr = static_cast<BYTE>((state.text_color >> 16) & 0xFF);
  const BYTE lg = static_cast<BYTE>((state.text_color >> 8) & 0xFF);
  const BYTE lb = static_cast<BYTE>(state.text_color & 0xFF);

  Gdiplus::SolidBrush track(
      Gdiplus::Color(static_cast<BYTE>(0x38 * chrome), 255, 255, 255));
  Gdiplus::SolidBrush fill(
      Gdiplus::Color(static_cast<BYTE>(0xE6 * chrome), lr, lg, lb));

  FillRoundedBar(graphics, track_x, y, track_width, bar_height,
                 bar_height * 0.5f, &track);

  if (progress > 0.0f) {
    const float fill_width = std::max(bar_height, track_width * progress);
    FillRoundedBar(graphics, track_x, y, fill_width, bar_height,
                   bar_height * 0.5f, &fill);
  }

  if (show_clock) {
    const float label_h = label_size * 1.4f;
    const float label_y = center_y - label_h * 0.5f;

    const std::wstring resolved = EffectiveFontFamily(state.font_family);
    const Gdiplus::FontFamily effective(resolved.c_str());

    Gdiplus::StringFormat right_align;
    right_align.SetAlignment(Gdiplus::StringAlignmentFar);
    right_align.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    right_align.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                               Gdiplus::StringFormatFlagsNoClip);

    Gdiplus::StringFormat left_align;
    left_align.SetAlignment(Gdiplus::StringAlignmentNear);
    left_align.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    left_align.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                              Gdiplus::StringFormatFlagsNoClip);

    Gdiplus::SolidBrush label_brush(
        Gdiplus::Color(static_cast<BYTE>(0xB8 * chrome), 226, 232, 244));

    Gdiplus::GraphicsPath left_path;
    left_path.AddString(FormatClock(state.position_ms).c_str(), -1, &effective,
                        Gdiplus::FontStyleRegular, label_size,
                        Gdiplus::RectF(start_x, label_y, label_w, label_h),
                        &right_align);
    graphics.FillPath(&label_brush, &left_path);

    Gdiplus::GraphicsPath right_path;
    right_path.AddString(
        FormatClock(state.duration_ms).c_str(), -1, &effective,
        Gdiplus::FontStyleRegular, label_size,
        Gdiplus::RectF(track_x + track_width + label_gap, label_y, label_w,
                       label_h),
        &left_align);
    graphics.FillPath(&label_brush, &right_path);
  }
}

/// Maps -60…0 LUFS onto 0…1 of the bar; quieter paints as empty.
static float LoudnessFraction(double lufs) {
  return static_cast<float>(std::clamp((lufs + 60.0) / 60.0, 0.0, 1.0));
}

void DesktopLyricWindow::DrawLoudness(Gdiplus::Graphics& graphics,
                                      const LyricWindowState& state,
                                      float chrome) {
  if (!state.loudness_active || !state.playing || chrome <= 0.004f) {
    return;
  }

  RECT window{};
  const HWND hwnd = hwnd_.load();

  if (hwnd) {
    ::GetWindowRect(hwnd, &window);
  }

  const float width = static_cast<float>(window.right - window.left);
  const float height = static_cast<float>(window.bottom - window.top);

  const float bar_height = 2.0f * dpi_scale_;
  const float gap = 2.0f * dpi_scale_;
  const float top = height - 28.0f * dpi_scale_;
  if (top < 56.0f * dpi_scale_) {
    return;
  }

  const float track_width =
      std::min(width - 140.0f * dpi_scale_, 260.0f * dpi_scale_);
  if (track_width <= 40.0f * dpi_scale_) {
    return;
  }
  const float x = (width - track_width) * 0.5f;

  Gdiplus::SolidBrush track(
      Gdiplus::Color(static_cast<BYTE>(0x24 * chrome), 255, 255, 255));
  Gdiplus::SolidBrush momentary_fill(
      Gdiplus::Color(static_cast<BYTE>(0x99 * chrome), 255, 255, 255));
  Gdiplus::SolidBrush short_term_fill(
      Gdiplus::Color(static_cast<BYTE>(0x66 * chrome), 255, 255, 255));

  const float momentary = LoudnessFraction(state.loudness_momentary);
  const float short_term = LoudnessFraction(state.loudness_short_term);

  FillRoundedBar(graphics, x, top, track_width, bar_height, bar_height * 0.5f,
                 &track);
  if (momentary > 0.0f) {
    FillRoundedBar(graphics, x, top,
                   std::max(bar_height, track_width * momentary), bar_height,
                   bar_height * 0.5f, &momentary_fill);
  }

  const float second_y = top + bar_height + gap;
  FillRoundedBar(graphics, x, second_y, track_width, bar_height,
                 bar_height * 0.5f, &track);
  if (short_term > 0.0f) {
    FillRoundedBar(graphics, x, second_y,
                   std::max(bar_height, track_width * short_term), bar_height,
                   bar_height * 0.5f, &short_term_fill);
  }
}

float DesktopLyricWindow::DrawVerticalLine(Gdiplus::Graphics& graphics,
                                           const std::wstring& text,
                                           float right, float top,
                                           float area_height, float size,
                                           bool bold, std::uint32_t color,
                                           const LyricWindowState& state) {
  if (text.empty() || size <= 0.0f || area_height <= size) {
    return 0.0f;
  }

  const INT style = bold ? Gdiplus::FontStyleBold : Gdiplus::FontStyleRegular;
  const std::wstring family_name = EffectiveFontFamily(state.font_family);
  const Gdiplus::FontFamily effective(family_name.c_str());

  const float pitch = size * 1.3f;
  const float bottom = top + area_height;
  const double fade = std::clamp(state.opacity, 0.0, 1.0);
  const bool draw_stroke = state.stroke_width > 0.01;

  Gdiplus::SolidBrush brush(WithAlpha(color, fade));
  Gdiplus::Pen pen(WithAlpha(state.stroke_color, fade),
                   static_cast<Gdiplus::REAL>(
                       std::max(0.5, state.stroke_width) * dpi_scale_));
  pen.SetLineJoin(Gdiplus::LineJoinRound);

  Gdiplus::StringFormat format;
  format.SetAlignment(Gdiplus::StringAlignmentCenter);
  format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                        Gdiplus::StringFormatFlagsNoClip);

  float column = right - pitch;  // the column's left edge
  float y = top;

  for (const wchar_t ch : text) {
    const bool upright =
        (ch >= 0x2E80 && ch <= 0x9FFF) || (ch >= 0xAC00 && ch <= 0xD7AF) ||
        (ch >= 0xF900 && ch <= 0xFAFF) || (ch >= 0xFF00 && ch <= 0xFF60) ||
        (ch >= 0x3000 && ch <= 0x303F);

    // A one-glyph path measured for its ink box decides the glyph's slot.
    const std::wstring glyph(1, ch);
    Gdiplus::GraphicsPath measure;
    measure.AddString(glyph.c_str(), -1, &effective, style,
                      static_cast<Gdiplus::REAL>(size),
                      Gdiplus::RectF(-size, -size, size * 2.0f, size * 2.0f),
                      &format);
    Gdiplus::RectF ink;
    measure.GetBounds(&ink);

    const float step = upright ? std::max(ink.Height, size * 0.6f)
                               : std::max(ink.Width, size * 0.3f);
    if (y + step > bottom) {
      column -= pitch;
      y = top;
      if (column < -pitch) {
        break;  // the slot spent the whole window width; clipping is honest
      }
    }

    Gdiplus::GraphicsPath path;
    if (upright) {
      path.AddString(glyph.c_str(), -1, &effective, style,
                     static_cast<Gdiplus::REAL>(size),
                     Gdiplus::RectF(column, y, pitch, step), &format);
    } else {
      // Horizontal scripts rotate a quarter turn clockwise, so the line reads
      // downwards the way vertical-rl sets Latin text.
      Gdiplus::Matrix saved;
      graphics.GetTransform(&saved);
      graphics.TranslateTransform(column + pitch * 0.5f, y + step * 0.5f);
      graphics.RotateTransform(90.0f);
      path.AddString(glyph.c_str(), -1, &effective, style,
                     static_cast<Gdiplus::REAL>(size),
                     Gdiplus::RectF(-step * 0.5f, -pitch * 0.5f, step, pitch),
                     &format);
      if (draw_stroke) {
        graphics.DrawPath(&pen, &path);
      }
      graphics.FillPath(&brush, &path);
      graphics.SetTransform(&saved);
      y += step;
      continue;
    }

    if (draw_stroke) {
      graphics.DrawPath(&pen, &path);
    }
    graphics.FillPath(&brush, &path);
    y += step;
  }

  const float consumed = right - column;
  return consumed > 0.0f ? consumed : 0.0f;
}

void DesktopLyricWindow::DrawLine(Gdiplus::Graphics& graphics,
                                  const std::wstring& text,
                                  const Gdiplus::RectF& bounds, float size,
                                  bool bold, std::uint32_t color,
                                  const LyricWindowState& state,
                                  double karaoke,
                                  const std::wstring& effect,
                                  ULONGLONG now) {
  if (text.empty()) {
    return;
  }

  const INT style = bold ? Gdiplus::FontStyleBold : Gdiplus::FontStyleRegular;

  // The installed GDI+ only offers AddString(FontFamily*, style, emSize, …) —
  // there is no Font*-based overload — so the family, style and size are passed
  // separately, and the family is chosen before the call.
  const std::wstring family_name = EffectiveFontFamily(state.font_family);
  const Gdiplus::FontFamily effective(family_name.c_str());

  Gdiplus::StringFormat format;
  // The host chooses the anchoring; "center" is the default a lyric line is
  // expected to use, but a left/right setting has to actually do something.
  format.SetAlignment(state.alignment == L"left"
                          ? Gdiplus::StringAlignmentNear
                          : state.alignment == L"right" ? Gdiplus::StringAlignmentFar
                                                        : Gdiplus::StringAlignmentCenter);
  format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  format.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);

  // Inset so left/right anchored text does not touch the panel edge.
  const float inset = 24.0f * dpi_scale_;
  Gdiplus::RectF layout(bounds.X + inset, bounds.Y,
                        std::max(1.0f, bounds.Width - inset * 2.0f),
                        bounds.Height);

  Gdiplus::GraphicsPath path;
  path.AddString(text.c_str(), -1, &effective, style,
                 static_cast<Gdiplus::REAL>(size), layout, &format);

  const double fade = std::clamp(state.opacity, 0.0, 1.0);
  // The weight this line carries: a crossfade rides in through the colour's
  // alpha, and the shadow and rim have to dissolve with the fill — an
  // outgoing outline that outlives its words reads as a ghost.
  const double line_weight = static_cast<double>((color >> 24) & 0xFF) / 255.0;

  // The scale presets wrap the whole draw: breathe pulses the line in place
  // (one breath every 3.4 s), bounce is an entrance overshoot keyed to the
  // line-fade clock — a line arriving with the crossfade also swells past
  // its rest scale and settles.
  float effect_scale = 1.0f;

  if (effect == L"breathe") {
    const double phase =
        (now % 3400) / 3400.0 * 3.14159265358979 * 2.0;
    effect_scale = 1.0f + static_cast<float>(std::sin(phase)) * 0.016f;
  } else if (effect == L"bounce") {
    const double age =
        std::clamp((now - fade_started_) / 300.0, 0.0, 1.0);
    const double t = age - 1.0;
    const double back = t * t * (2.70158 * t + 1.70158);
    effect_scale = 1.0f + static_cast<float>(back * 0.12);
  }

  const bool scaled = effect_scale != 1.0f;
  const Gdiplus::GraphicsState scale_state = scaled ? graphics.Save() : 0;

  if (scaled) {
    const float cx = bounds.X + bounds.Width * 0.5f;
    const float cy = bounds.Y + bounds.Height * 0.5f;
    graphics.TranslateTransform(cx, cy);
    graphics.ScaleTransform(effect_scale, effect_scale);
    graphics.TranslateTransform(-cx, -cy);
  }

  // A low halo of the line's own colour: what keeps the words present over a
  // bright wallpaper without a thicker rim — two pen rings dissolving
  // outwards around the letterforms.
  const Gdiplus::GraphicsState glow_state = graphics.Save();
  {
    const float ring_widths[2] = {7.0f, 3.0f};
    const double ring_alphas[2] = {0.10, 0.20};

    for (int ring = 0; ring < 2; ++ring) {
      Gdiplus::Pen glow(
          WithAlpha(color, ring_alphas[ring] * fade * line_weight),
          ring_widths[ring] * dpi_scale_);
      glow.SetLineJoin(Gdiplus::LineJoinRound);
      graphics.DrawPath(&glow, &path);
    }
  }
  graphics.Restore(glow_state);

  // The soft shadow: three fills a breath apart, drifting down-right. What
  // keeps a word legible over any wallpaper without the hard ring a wide
  // stroke draws around it.
  const Gdiplus::GraphicsState shadow_state = graphics.Save();
  const float drift = 1.5f * dpi_scale_;
  for (const int layer_alpha : {0x4E, 0x28, 0x14}) {
    Gdiplus::SolidBrush layer(
        Gdiplus::Color(static_cast<BYTE>(layer_alpha * fade * line_weight), 0,
                       0, 0));
    graphics.TranslateTransform(drift * 0.7f, drift);
    graphics.FillPath(&layer, &path);
  }
  graphics.Restore(shadow_state);

  // The rim sits *under* the letterforms: a fill drawn afterwards covers the
  // stroke's inner half, so even a wide setting reads as an edge rather than
  // an outline traced over the glyphs. Skip completely when width is 0.
  if (state.stroke_width > 0.01) {
    Gdiplus::Pen pen(WithAlpha(state.stroke_color, fade * line_weight),
                     static_cast<Gdiplus::REAL>(
                         state.stroke_width * 2.0 * dpi_scale_));
    pen.SetLineJoin(Gdiplus::LineJoinRound);
    graphics.DrawPath(&pen, &path);
  }

  // The neon preset's halo: a hue-cycling ring pulsing around the letters,
  // drawn under the fill the same way the rim is, so both the sweep and the
  // plain gloss keep it.
  if (effect == L"neon") {
    Gdiplus::RectF ink;
    path.GetBounds(&ink);

    if (ink.Width >= 1.0f) {
      const double degrees = (now % 6400) / 6400.0 * 360.0;
      const double pulse = 0.5 + 0.5 * std::sin(now / 460.0);
      const std::uint32_t shifted = HueRotated(color, degrees);
      const BYTE ring_alpha =
          static_cast<BYTE>((96 + 74 * pulse) * fade * line_weight);

      Gdiplus::Pen ring(
          Gdiplus::Color(ring_alpha,
                         static_cast<BYTE>((shifted >> 16) & 0xFF),
                         static_cast<BYTE>((shifted >> 8) & 0xFF),
                         static_cast<BYTE>(shifted & 0xFF)),
          static_cast<Gdiplus::REAL>(
              (state.stroke_width * 2.0 + 6.0) * dpi_scale_));
      ring.SetLineJoin(Gdiplus::LineJoinRound);
      graphics.DrawPath(&ring, &path);
    }
  }

  // The karaoke sweep: what the song has sung fills bright, what lies ahead
  // sits in its own hue when the style gives one, or a crisp frosted tint so
  // chromatic colours (yellow/cyan/pink/green) glow cleanly as they sweep.
  if (karaoke >= 0.0 && karaoke <= 1.0) {
    Gdiplus::RectF ink;
    path.GetBounds(&ink);

    const double sung_edge = std::clamp(karaoke, 0.0, 1.0);
    const Gdiplus::Color sung = WithAlpha(color, fade);
    const BYTE cr = static_cast<BYTE>((color >> 16) & 0xFF);
    const BYTE cg = static_cast<BYTE>((color >> 8) & 0xFF);
    const BYTE cb = static_cast<BYTE>(color & 0xFF);
    const bool chromatic =
        (std::max({cr, cg, cb}) - std::min({cr, cg, cb})) > 24;
    const Gdiplus::Color unsung =
        state.unsung_color != 0
            ? WithAlpha(state.unsung_color, fade * line_weight)
            : chromatic ? WithAlpha(0xFFFFFFFF, fade * line_weight * 0.72)
                        : WithAlpha(color, fade * 0.56);

    // Degenerate ink (a line of punctuation alone) sweeps as one solid fill.
    if (ink.Width < 1.0f) {
      Gdiplus::SolidBrush brush(sung_edge >= 1.0 ? sung : unsung);
      graphics.FillPath(&brush, &path);

      return;
    }

    // Where the sung edge sits: plain LRC carries no word timing, so each
    // character takes an equal slice of the line's progress and the edge
    // lands on the glyph being sung — a constant-pixel sweep races ahead of
    // a long word and crawls through a short one. The edges are measured
    // once per line: a repaint every beat must not re-shape the string.
    const int chars = static_cast<int>(text.length());

    if (chars > 0 &&
        (text != sweep_text_ || size != sweep_size_ || bold != sweep_bold_ ||
         state.font_family != sweep_family_)) {
      std::vector<float> measured_edges(static_cast<size_t>(chars) + 1);

      for (int count = 0; count <= chars; ++count) {
        Gdiplus::GraphicsPath piece;
        piece.AddString(text.c_str(), count, &effective, style,
                        static_cast<Gdiplus::REAL>(size), layout, &format);

        Gdiplus::RectF box;
        piece.GetBounds(&box);
        measured_edges[static_cast<size_t>(count)] = box.Width;
      }

      sweep_text_ = text;
      sweep_family_ = state.font_family;
      sweep_size_ = size;
      sweep_bold_ = bold;
      sweep_edges_ = std::move(measured_edges);
    }

    const std::vector<float>& edges = sweep_edges_;
    const float sweep_x = KaraokeSweepX(state, edges, ink, chars, karaoke);

    // The sweep edge is a short gradient band rather than a razor: a clip
    // edge reads as paint crossing the word, a soft band reads as the song
    // filling it.
    const float band = 12.0f * dpi_scale_;
    const float band_start =
        std::clamp((sweep_x - band / 2.0f - ink.X) / ink.Width, 0.0f, 1.0f);
    const float band_end =
        std::max(std::clamp((sweep_x + band / 2.0f - ink.X) / ink.Width,
                            0.0f, 1.0f),
                 band_start + 0.001f);

    // One fill whose brush carries the whole sweep: bright, a soft fall-off
    // across the band, then the unsung tone. Positions are fractions of the
    // ink's width, matching how [karaoke] maps onto it.
    Gdiplus::Color preset[4] = {sung, sung, unsung, unsung};
    const Gdiplus::REAL stops[4] = {0.0f, band_start, band_end, 1.0f};

    Gdiplus::LinearGradientBrush brush(
        Gdiplus::RectF(ink.X, ink.Y, ink.Width, std::max(1.0f, ink.Height)),
        sung, unsung, Gdiplus::LinearGradientModeHorizontal);
    brush.SetInterpolationColors(preset, stops, 4);

    graphics.FillPath(&brush, &path);

    // Decorations that ride on the finished letterforms. Each clips itself
    // to the glyphs, so a flourish can never bleed onto the wallpaper.
    if (effect == L"shimmer") {
      const Gdiplus::GraphicsState saved = graphics.Save();
      graphics.SetClip(&path, Gdiplus::CombineModeIntersect);

      const float band_w = std::max(20.0f, ink.Width * 0.16f);
      const double cycle = (now % 2600) / 2600.0;
      const float x =
          ink.X - band_w + static_cast<float>(cycle) * (ink.Width + band_w * 2.0f);

      Gdiplus::Color shine[3] = {
          Gdiplus::Color(0, 255, 255, 255),
          Gdiplus::Color(static_cast<BYTE>(120 * fade), 255, 255, 255),
          Gdiplus::Color(0, 255, 255, 255)};
      const Gdiplus::REAL shine_stops[3] = {0.0f, 0.5f, 1.0f};
      Gdiplus::LinearGradientBrush shine_band(
          Gdiplus::RectF(x, ink.Y, band_w, std::max(1.0f, ink.Height)),
          shine[0], shine[2], Gdiplus::LinearGradientModeHorizontal);
      shine_band.SetInterpolationColors(shine, shine_stops, 3);
      graphics.FillRectangle(&shine_band, x, ink.Y, band_w,
                             std::max(1.0f, ink.Height));
      graphics.Restore(saved);
    } else if (effect == L"starlight") {
      // Twinkles: a handful of pseudo-random dots inside the ink box, each
      // blinking on its own phase — seeded by the text, so the same line
      // always carries the same star field.
      std::uint32_t seed = 2166136261u;
      for (const wchar_t ch : text) {
        seed ^= static_cast<std::uint32_t>(ch);
        seed *= 16777619u;
      }

      const int count = 10;
      for (int i = 0; i < count; ++i) {
        seed = seed * 1664525u + 1013904223u;
        const float fx = ((seed >> 8) & 0xFFFF) / 65535.0f;
        seed = seed * 1664525u + 1013904223u;
        const float fy = ((seed >> 8) & 0xFFFF) / 65535.0f;
        seed = seed * 1664525u + 1013904223u;
        const double phase = ((seed >> 8) & 0xFFFF) / 65535.0 * 6.2831853;
        const double twinkle =
            0.5 + 0.5 * std::sin(now / 380.0 + phase);
        const float dot = (0.8f + 2.0f * static_cast<float>(twinkle)) * dpi_scale_;
        const float x = ink.X + fx * ink.Width;
        const float y = ink.Y + fy * ink.Height;

        Gdiplus::SolidBrush star(Gdiplus::Color(
            static_cast<BYTE>(210 * twinkle * fade), 255, 252, 240));
        graphics.FillEllipse(&star, x - dot * 0.5f, y - dot * 0.5f, dot, dot);
      }
    }

    if (scaled) {
      graphics.Restore(scale_state);
    }

    return;
  }

  // The plain line: a vertical gloss — the viewer's colour at the top
  // falling away towards the baseline — where a flat fill read as print.
  Gdiplus::LinearGradientBrush gloss(
      Gdiplus::RectF(layout.X, layout.Y, std::max(1.0f, layout.Width),
                     std::max(1.0f, layout.Height)),
      WithAlpha(color, fade), WithAlpha(color, fade * 0.74),
      Gdiplus::LinearGradientModeVertical);
  graphics.FillPath(&gloss, &path);

  if (scaled) {
    graphics.Restore(scale_state);
  }
}

float DesktopLyricWindow::KaraokeSweepX(const LyricWindowState& state,
                                        const std::vector<float>& edges,
                                        const Gdiplus::RectF& ink,
                                        int chars, double karaoke) {
  // Word timing wins: the edge rides the word being sung, and between pushes
  // it advances on the window's own clock — a 200 ms push cadence must not
  // freeze the highlight mid-word. Plain LRC falls back to an equal slice of
  // the line per character.
  if (!state.word_ranges.empty()) {
    const int count = static_cast<int>(state.word_ranges.size());
    const int active =
        state.word_index >= 0 ? std::clamp(state.word_index, 0, count - 1) : 0;
    float frac = state.word_index >= 0
                     ? static_cast<float>(std::clamp(state.word_progress, 0.0, 1.0))
                     : 0.0f;

    if (state.playing && state.word_remain_ms > 0.0) {
      const double elapsed =
          static_cast<double>(::GetTickCount64() - word_stamp_);
      frac = std::clamp(frac + static_cast<float>(elapsed / state.word_remain_ms),
                        0.0f, 1.0f);
    }

    const auto& range = state.word_ranges[static_cast<size_t>(active)];
    const int begin = std::clamp(range.first, 0, chars);
    const int finish = std::clamp(range.second, begin, chars);
    const float from = ink.X + edges[static_cast<size_t>(begin)];
    const float to = ink.X + edges[static_cast<size_t>(finish)];

    return from + (to - from) * frac;
  }

  const double sung_edge = std::clamp(karaoke, 0.0, 1.0);
  const float char_pos = static_cast<float>(sung_edge) * chars;
  const int index = std::clamp(static_cast<int>(char_pos), 0, chars - 1);
  const float into_char =
      std::clamp(char_pos - static_cast<float>(index), 0.0f, 1.0f);
  const float advance = std::max(0.0f, edges[index + 1] - edges[index]);

  return ink.X + edges[index] + advance * into_char;
}

void DesktopLyricWindow::DrawWaveLine(Gdiplus::Graphics& graphics,
                                      const std::wstring& text,
                                      const Gdiplus::RectF& bounds, float size,
                                      std::uint32_t color,
                                      const LyricWindowState& state,
                                      double karaoke, double line_fade,
                                      ULONGLONG now) {
  const int chars = static_cast<int>(text.length());

  if (chars == 0) {
    return;
  }

  // The wave draws the main line only, so the weight comes from the style's
  // main-line bold flag rather than a parameter.
  const bool bold = state.bold_line;
  const INT style = bold ? Gdiplus::FontStyleBold : Gdiplus::FontStyleRegular;
  const std::wstring family_name = EffectiveFontFamily(state.font_family);
  const Gdiplus::FontFamily effective(family_name.c_str());

  Gdiplus::StringFormat format;
  format.SetAlignment(state.alignment == L"left"
                          ? Gdiplus::StringAlignmentNear
                          : state.alignment == L"right" ? Gdiplus::StringAlignmentFar
                                                        : Gdiplus::StringAlignmentCenter);
  format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                        Gdiplus::StringFormatFlagsNoClip);

  const float inset = 24.0f * dpi_scale_;
  Gdiplus::RectF layout(bounds.X + inset, bounds.Y,
                        std::max(1.0f, bounds.Width - inset * 2.0f),
                        bounds.Height);

  Gdiplus::GraphicsPath whole;
  whole.AddString(text.c_str(), -1, &effective, style,
                  static_cast<Gdiplus::REAL>(size), layout, &format);
  Gdiplus::RectF ink;
  whole.GetBounds(&ink);

  if (ink.Width < 1.0f) {
    return;
  }

  // The same once-per-line edge measurement the sweep uses positions each
  // glyph's slice.
  if (text != sweep_text_ || size != sweep_size_ || bold != sweep_bold_ ||
      state.font_family != sweep_family_) {
    std::vector<float> measured_edges(static_cast<size_t>(chars) + 1);

    for (int count = 0; count <= chars; ++count) {
      Gdiplus::GraphicsPath piece;
      piece.AddString(text.c_str(), count, &effective, style,
                      static_cast<Gdiplus::REAL>(size), layout, &format);

      Gdiplus::RectF box;
      piece.GetBounds(&box);
      measured_edges[static_cast<size_t>(count)] = box.Width;
    }

    sweep_text_ = text;
    sweep_family_ = state.font_family;
    sweep_size_ = size;
    sweep_bold_ = bold;
    sweep_edges_ = std::move(measured_edges);
  }

  const std::vector<float>& edges = sweep_edges_;
  const float sweep_x =
      karaoke >= 0.0 ? KaraokeSweepX(state, edges, ink, chars, karaoke) : -1.0e6f;

  const double fade = std::clamp(state.opacity, 0.0, 1.0) *
                      std::clamp(line_fade, 0.0, 1.0);
  const double line_weight = static_cast<double>((color >> 24) & 0xFF) / 255.0;
  const BYTE cr = static_cast<BYTE>((color >> 16) & 0xFF);
  const BYTE cg = static_cast<BYTE>((color >> 8) & 0xFF);
  const BYTE cb = static_cast<BYTE>(color & 0xFF);
  const bool chromatic = (std::max({cr, cg, cb}) - std::min({cr, cg, cb})) > 24;
  const Gdiplus::Color sung = WithAlpha(color, fade);
  const Gdiplus::Color unsung =
      state.unsung_color != 0
          ? WithAlpha(state.unsung_color, fade * line_weight)
          : chromatic ? WithAlpha(0xFFFFFFFF, fade * line_weight * 0.72)
                      : WithAlpha(color, fade * 0.56);

  Gdiplus::SolidBrush sung_brush(sung);
  Gdiplus::SolidBrush unsung_brush(unsung);
  Gdiplus::Pen stroke_pen(WithAlpha(state.stroke_color, fade * line_weight),
                          static_cast<Gdiplus::REAL>(
                              std::max(0.5, state.stroke_width) * dpi_scale_));
  stroke_pen.SetLineJoin(Gdiplus::LineJoinRound);
  const bool draw_stroke = state.stroke_width > 0.01;

  // Phase per glyph: each neighbour lags half a radian, the whole line rolls
  // on a ~1.7 s cycle, and the amplitude fades with the crossfade weight.
  const float amplitude = 3.2f * dpi_scale_;
  const int limit = std::min(chars, 64);

  for (int i = 0; i < limit; ++i) {
    const float left = edges[static_cast<size_t>(i)];
    const float width_i = std::max(1.0f, edges[static_cast<size_t>(i + 1)] - left);
    const float dy =
        static_cast<float>(std::sin(now / 270.0 + i * 0.55)) * amplitude;

    Gdiplus::GraphicsPath glyph;
    glyph.AddString(text.c_str() + i, 1, &effective, style,
                    static_cast<Gdiplus::REAL>(size),
                    Gdiplus::RectF(ink.X + left, layout.Y + dy, width_i,
                                   layout.Height),
                    &format);

    if (draw_stroke) {
      graphics.DrawPath(&stroke_pen, &glyph);
    }

    const float center_x = ink.X + left + width_i * 0.5f;
    graphics.FillPath(center_x <= sweep_x ? &sung_brush : &unsung_brush, &glyph);
  }
}

}  // namespace media_core_audio
