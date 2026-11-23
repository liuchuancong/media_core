#include "desktop_lyric_window.h"

#include <windowsx.h>  // GET_X_LPARAM / GET_Y_LPARAM

#include <algorithm>

namespace media_core_audio {
namespace {

constexpr wchar_t kWindowClassName[] = L"MediaCoreDesktopLyricWindow";

/// How long the overlay stays interactive after a lock request, so the user
/// sees what happened before it becomes click-through.
constexpr ULONGLONG kLockHintMillis = 2000;

Gdiplus::Color ToColor(std::uint32_t argb) {
  return Gdiplus::Color(static_cast<BYTE>((argb >> 24) & 0xFF),
                        static_cast<BYTE>((argb >> 16) & 0xFF),
                        static_cast<BYTE>((argb >> 8) & 0xFF),
                        static_cast<BYTE>(argb & 0xFF));
}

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
/// box, while a triangle plus a bar always reads as "play" and "skip".
void DrawGlyph(Gdiplus::Graphics& graphics, const std::string& action,
               const Gdiplus::RectF& box, const Gdiplus::Color& color) {
  Gdiplus::SolidBrush brush(color);
  Gdiplus::Pen pen(color, 2.0f);
  pen.SetLineJoin(Gdiplus::LineJoinRound);

  graphics.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);

  const float cx = box.X + box.Width / 2.0f;
  const float cy = box.Y + box.Height / 2.0f;
  const float size = std::min(box.Width, box.Height) * 0.5f;

  if (action == "toggle_play") {
    Gdiplus::GraphicsPath path;
    const Gdiplus::PointF points[3] = {
        Gdiplus::PointF(cx - size * 0.6f, cy - size),
        Gdiplus::PointF(cx - size * 0.6f, cy + size),
        Gdiplus::PointF(cx + size * 0.9f, cy)};
    path.AddPolygon(points, 3);
    graphics.FillPath(&brush, &path);

    return;
  }

  if (action == "toggle_pause") {
    FillRoundedBar(graphics, cx - size * 0.7f, cy - size, size * 0.5f,
                   size * 2.0f, size * 0.14f, &brush);
    FillRoundedBar(graphics, cx + size * 0.2f, cy - size, size * 0.5f,
                   size * 2.0f, size * 0.14f, &brush);

    return;
  }

  if (action == "previous" || action == "next") {
    const float direction = action == "previous" ? -1.0f : 1.0f;

    Gdiplus::GraphicsPath path;
    const Gdiplus::PointF points[3] = {
        Gdiplus::PointF(cx + direction * size * 0.9f, cy - size),
        Gdiplus::PointF(cx + direction * size * 0.9f, cy + size),
        Gdiplus::PointF(cx - direction * size * 0.4f, cy)};
    path.AddPolygon(points, 3);
    graphics.FillPath(&brush, &path);

    // The bar that turns a triangle into a skip button.
    graphics.FillRectangle(&brush,
                           cx - direction * size * 1.1f - size * 0.12f,
                           cy - size, size * 0.24f, size * 2.0f);

    return;
  }

  if (action == "close") {
    pen.SetStartCap(Gdiplus::LineCapRound);
    pen.SetEndCap(Gdiplus::LineCapRound);
    graphics.DrawLine(&pen, cx - size * 0.6f, cy - size * 0.6f,
                      cx + size * 0.6f, cy + size * 0.6f);
    graphics.DrawLine(&pen, cx + size * 0.6f, cy - size * 0.6f,
                      cx - size * 0.6f, cy + size * 0.6f);

    return;
  }

  // "lock": a padlock — body plus shackle.
  const float body_width = size * 1.3f;
  const float body_height = size * 0.9f;

  FillRoundedBar(graphics, cx - body_width / 2.0f, cy - body_height * 0.15f,
                 body_width, body_height, size * 0.14f, &brush);

  const Gdiplus::RectF shackle(cx - body_width * 0.35f, cy - size * 1.15f,
                               body_width * 0.7f, body_height * 1.4f);
  graphics.DrawArc(&pen, shackle, 180.0f, 180.0f);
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

  {
    std::lock_guard<std::mutex> lock(mutex_);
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
    ::PostMessage(hwnd, kMessageStateChanged, 0, 0);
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

      // RECT members are LONG, so the expression has to come back to int for
      // std::min to find an overload.
      const int width = std::min(
          900, static_cast<int>(work_area.right - work_area.left) - 80);
      const int height = 150;
      const int x =
          work_area.left + ((work_area.right - work_area.left) - width) / 2;
      const int y = work_area.bottom - height -
                    static_cast<int>((work_area.bottom - work_area.top) * 0.12);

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

  const int width = static_cast<int>(18.0f * dpi_scale_);
  const int height = static_cast<int>(64.0f * dpi_scale_);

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

  const int width = static_cast<int>(18.0f * dpi_scale_);
  const int height = static_cast<int>(64.0f * dpi_scale_);
  const RECT wanted_bounds{
      main.right,
      main.top + ((main.bottom - main.top) - height) / 2,
      main.right + width,
      main.top + ((main.bottom - main.top) + height) / 2,
  };

  if (grip_visible_ && ::EqualRect(&wanted_bounds, &grip_bounds_)) {
    return;
  }

  grip_bounds_ = wanted_bounds;

  ::SetWindowPos(grip_hwnd_, HWND_TOPMOST, wanted_bounds.left,
                 wanted_bounds.top, width, height, SWP_NOACTIVATE);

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
  const float tab_width = 18.0f * dpi_scale_;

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
    graphics.Clear(Gdiplus::Color(0, 0, 0, 0));

    // The tab: a dark pill — present but never loud.
    const float radius = tab_width / 2.0f;
    Gdiplus::GraphicsPath pill;
    pill.AddArc(0.0f, 0.0f, radius * 2.0f, radius * 2.0f, 180.0f, 90.0f);
    pill.AddArc(tab_width - radius * 2.0f, 0.0f, radius * 2.0f, radius * 2.0f,
                270.0f, 90.0f);
    pill.AddArc(tab_width - radius * 2.0f,
                static_cast<Gdiplus::REAL>(height) - radius * 2.0f,
                radius * 2.0f, radius * 2.0f, 0.0f, 90.0f);
    pill.AddArc(0.0f, static_cast<Gdiplus::REAL>(height) - radius * 2.0f,
                radius * 2.0f, radius * 2.0f, 90.0f, 90.0f);
    pill.CloseFigure();

    const BYTE pill_alpha = grip_hovered_ ? 0x66 : 0x3C;
    Gdiplus::SolidBrush background(Gdiplus::Color(pill_alpha, 0, 0, 0));
    graphics.FillPath(&background, &pill);

    const BYTE glyph_alpha = grip_hovered_ ? 0xFF : 0xC0;
    const Gdiplus::RectF glyph_box(tab_width * 0.25f, height * 0.3f,
                                   tab_width * 0.5f, height * 0.4f);
    DrawGlyph(graphics, "lock", glyph_box,
              Gdiplus::Color(glyph_alpha, 255, 255, 255));

    if (grip_hovered_) {
      // The tab grows a bubble naming what the tap does — an affordance
      // nobody has to guess at.
      const float bubble_x = tab_width - 6.0f * dpi_scale_;
      const float bubble_height = 32.0f * dpi_scale_;
      const float bubble_y = (height - bubble_height) / 2.0f;
      const float bubble_width =
          static_cast<float>(width) - bubble_x - 2.0f * dpi_scale_;

      Gdiplus::GraphicsPath bubble;
      BuildRoundedBarPath(bubble, bubble_x, bubble_y, bubble_width,
                          bubble_height, 9.0f * dpi_scale_);

      Gdiplus::SolidBrush bubble_fill(Gdiplus::Color(0xB4, 14, 16, 20));
      graphics.FillPath(&bubble_fill, &bubble);

      Gdiplus::Pen bubble_edge(Gdiplus::Color(0x30, 255, 255, 255),
                               dpi_scale_);
      graphics.DrawPath(&bubble_edge, &bubble);

      // "点击解锁" as universal-character escapes: the source stays
      // ASCII-clean whatever code page the compiler picks.
      const wchar_t* label = L"\u70b9\u51fb\u89e3\u9501";
      const std::wstring resolved = EffectiveFontFamily(state_.font_family);
      const Gdiplus::FontFamily effective(resolved.c_str());

      Gdiplus::StringFormat format;
      format.SetAlignment(Gdiplus::StringAlignmentCenter);
      format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                            Gdiplus::StringFormatFlagsNoClip);

      Gdiplus::GraphicsPath text;
      text.AddString(label, -1, &effective, Gdiplus::FontStyleRegular,
                     12.0f * dpi_scale_,
                     Gdiplus::RectF(bubble_x, bubble_y, bubble_width,
                                    bubble_height),
                     &format);

      Gdiplus::SolidBrush text_brush(Gdiplus::Color(0xE6, 255, 255, 255));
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

        // The tab grows a bubble naming the tap; it shrinks back on leave.
        const float text_width = MeasureTextWidth(
            L"\u70b9\u51fb\u89e3\u9501", state_.font_family,
            12.0f * dpi_scale_);
        const int width = static_cast<int>(18.0f * dpi_scale_ + text_width +
                                           20.0f * dpi_scale_);
        ::SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, width,
                       static_cast<int>(64.0f * dpi_scale_),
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
                     static_cast<int>(18.0f * dpi_scale_),
                     static_cast<int>(64.0f * dpi_scale_),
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

        {
          std::lock_guard<std::mutex> lock(mutex_);
          bounds = bounds_;
        }

        // SWP_NOACTIVATE keeps the overlay from stealing focus.
        ::SetWindowPos(hwnd, HWND_TOPMOST, bounds.left, bounds.top,
                       bounds.right - bounds.left, bounds.bottom - bounds.top,
                       SWP_NOACTIVATE);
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

        SetPendingAction(action);
      }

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
        controls_visible_ && (hovered_ || lock_hint_active_ || revealed_);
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

    // No whole-window backdrop: the control strip carries its own pill, and
    // a grey card behind the words only dulled them — the glow and shadow
    // already carry legibility over any wallpaper.

    LayoutControls();

    const float base = static_cast<float>(state.font_size) * dpi_scale_;
    // The pill card bottoms out around 40 px when fully revealed; the text
    // clears it with a breath to spare.
    const float top = (8.0f + 34.0f * eased) * dpi_scale_;

    if (eased > 0.004f) {
      DrawControls(graphics, state, eased);
    }

    const float text_height = base * 1.3f;
    const float line_gap = static_cast<float>(state.line_gap) * dpi_scale_;

    if (state.vertical) {
      // Vertical-rl: the slots sit side by side, the current line owning the
      // right edge, each slot's columns flowing leftwards. The progress strip
      // keeps the bottom, the control strip keeps the top.
      const float column_area = std::max(
          40.0f * dpi_scale_,
          static_cast<float>(height) - top - 40.0f * dpi_scale_);
      const float inset = 16.0f * dpi_scale_;
      float right = static_cast<float>(width) - inset;

      const float main_taken = DrawVerticalLine(
          graphics, state.text, right, top, column_area, base,
          state.bold_line, state.text_color, state);
      right -= main_taken + line_gap;

      if (state.has_lyrics && !state.translation.empty()) {
        const float taken = DrawVerticalLine(
            graphics, state.translation, right, top, column_area,
            base * 0.42f, state.bold_extended, 0xCCFFFFFF, state);
        right -= taken + line_gap;
      }

      if (state.has_lyrics && !state.next_line.empty() && width > 120) {
        DrawVerticalLine(graphics, state.next_line, right, top, column_area,
                         base * 0.34f, false, 0x88FFFFFF, state);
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

      if (line_fade < 1.0 && !fading_text_.empty()) {
        DrawLine(graphics, fading_text_, main_bounds, base, state.bold_line,
                 ScaledAlpha(state.text_color, 1.0 - line_fade), state,
                 main_karaoke);
      }

      // The current line sweeps with the song when the words are timed;
      // translation and the next line stay plain.
      DrawLine(graphics, state.text, main_bounds, base, state.bold_line,
               line_fade < 1.0 ? ScaledAlpha(state.text_color, line_fade)
                               : state.text_color,
               state, main_karaoke);

      float cursor = top + text_height + line_gap;

      if (state.has_lyrics && !state.translation.empty()) {
        DrawLine(graphics, state.translation,
                 Gdiplus::RectF(0.0f, cursor, static_cast<Gdiplus::REAL>(width),
                                base * 0.55f),
                 base * 0.42f, state.bold_extended, 0xCCFFFFFF, state);
        cursor += base * 0.55f + line_gap;
      }

      if (state.has_lyrics && !state.next_line.empty() && height > 120) {
        DrawLine(graphics, state.next_line,
                 Gdiplus::RectF(0.0f, cursor, static_cast<Gdiplus::REAL>(width),
                                base * 0.45f),
                 base * 0.34f, false, 0x66FFFFFF, state);
      }
    }

    if (lock_hint_active_) {
      DrawLine(graphics, L"Locked",
               Gdiplus::RectF(0.0f, 6.0f * dpi_scale_,
                              static_cast<Gdiplus::REAL>(width),
                              22.0f * dpi_scale_),
               14.0f * dpi_scale_, false, 0xE6FFFFFF, state);
    }

    // Hover brightens the meters; idle they sit back at half strength —
    // readable without pulling the eye.
    DrawProgress(graphics, state, 0.45f + 0.55f * eased);
    DrawLoudness(graphics, state, 0.45f + 0.55f * eased);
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
  const float size = 26.0f * dpi_scale_;
  const float gap = 10.0f * dpi_scale_;
  const float padding = 12.0f * dpi_scale_;
  const char* actions[] = {"previous", "toggle_play", "next", "lock", "close"};
  const size_t count = sizeof(actions) / sizeof(actions[0]);

  const float buttons = static_cast<float>(count) * size +
                        static_cast<float>(count - 1) * gap;

  // The song's name sits left of the buttons when there is one, capped so a
  // long title can never push the pill past the window.
  float title_width = 0.0f;

  if (!state_.title.empty()) {
    title_width =
        std::min(MeasureTextWidth(state_.title, state_.font_family,
                                  12.0f * dpi_scale_) +
                     10.0f * dpi_scale_,
                 160.0f * dpi_scale_);
  }

  const float total = buttons + padding * 2.0f + title_width;

  float x = (width - total) / 2.0f + padding;
  const float y = 8.0f * dpi_scale_;

  if (title_width > 0.0f) {
    control_title_rect_ = Gdiplus::RectF(x, y, title_width - 10.0f * dpi_scale_,
                                         size);
    x += title_width;
  } else {
    control_title_rect_ = Gdiplus::RectF(0.0f, 0.0f, 0.0f, 0.0f);
  }

  for (size_t index = 0; index < count; index++) {
    control_hit_areas_.emplace_back(std::string(actions[index]),
                                    Gdiplus::RectF(x, y, size, size));
    x += size + gap;
  }

  // The card the buttons sit on: one pill rather than marks scattered over
  // the wallpaper.
  control_pill_rect_ = Gdiplus::RectF((width - total) / 2.0f,
                                      y - padding * 0.5f, total,
                                      size + padding);
}

void DesktopLyricWindow::DrawControls(Gdiplus::Graphics& graphics,
                                      const LyricWindowState& state,
                                      float anim) {
  // One dark-glass pill carries the strip — near-opaque so the lyrics behind
  // never bleed through the buttons, with a hairline that lifts the card off
  // dark wallpapers where a flat fill would disappear.
  {
    const Gdiplus::RectF& box = control_pill_rect_;
    const float radius = box.Height / 2.0f;

    Gdiplus::GraphicsPath pill;
    pill.AddArc(box.X, box.Y, radius * 2.0f, radius * 2.0f, 180.0f, 90.0f);
    pill.AddArc(box.X + box.Width - radius * 2.0f, box.Y, radius * 2.0f,
                radius * 2.0f, 270.0f, 90.0f);
    pill.AddArc(box.X + box.Width - radius * 2.0f,
                box.Y + box.Height - radius * 2.0f, radius * 2.0f,
                radius * 2.0f, 0.0f, 90.0f);
    pill.AddArc(box.X, box.Y + box.Height - radius * 2.0f, radius * 2.0f,
                radius * 2.0f, 90.0f, 90.0f);
    pill.CloseFigure();

    Gdiplus::SolidBrush fill(
        Gdiplus::Color(static_cast<BYTE>(0xB4 * anim), 14, 16, 20));
    graphics.FillPath(&fill, &pill);

    Gdiplus::Pen edge(
        Gdiplus::Color(static_cast<BYTE>(0x30 * anim), 255, 255, 255),
        dpi_scale_);
    graphics.DrawPath(&edge, &pill);
  }

  // The song's name, left of the buttons: small and dim, because the lyrics
  // own the stage — it only names what is playing.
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
        Gdiplus::Color(static_cast<BYTE>(0xB4 * anim), 255, 255, 255));
    graphics.FillPath(&brush, &title_path);

    // The hairline separating name from buttons.
    Gdiplus::Pen divider(
        Gdiplus::Color(static_cast<BYTE>(0x26 * anim), 255, 255, 255),
        dpi_scale_);
    const float divider_x =
        control_title_rect_.X + control_title_rect_.Width + 5.0f * dpi_scale_;
    graphics.DrawLine(&divider, divider_x, control_title_rect_.Y + 3.0f,
                      divider_x,
                      control_title_rect_.Y + control_title_rect_.Height -
                          3.0f);
  }

  for (const auto& entry : control_hit_areas_) {
    std::string action = entry.first;

    if (action == "toggle_play") {
      action = state.playing ? "toggle_pause" : "toggle_play";
    }

    // The button under the cursor gets a chip, so the next tap knows its
    // target; at rest the glyphs stand alone on the pill.
    const bool hot = action == hovered_action_;

    if (hot) {
      const float cx = entry.second.X + entry.second.Width / 2.0f;
      const float cy = entry.second.Y + entry.second.Height / 2.0f;
      const float chip_radius = entry.second.Width * 0.62f;
      Gdiplus::SolidBrush chip(
          Gdiplus::Color(static_cast<BYTE>(0x38 * anim), 255, 255, 255));
      graphics.FillEllipse(&chip, cx - chip_radius, cy - chip_radius,
                            chip_radius * 2.0f, chip_radius * 2.0f);
    }

    const BYTE glyph_alpha = static_cast<BYTE>((hot ? 0xFF : 0xE8) * anim);
    DrawGlyph(graphics, action, entry.second,
              Gdiplus::Color(glyph_alpha, 255, 255, 255));
  }
}

void DesktopLyricWindow::DrawProgress(Gdiplus::Graphics& graphics,
                                      const LyricWindowState& state,
                                      float chrome) {
  if (!state.has_lyrics) {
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

  const float margin = 16.0f * dpi_scale_;
  const float bar_height = 4.0f * dpi_scale_;
  const float y = height - bar_height - 10.0f * dpi_scale_;
  const float track_width = width - margin * 2.0f;

  // Capsules, not ruled lines: a bar with rounded ends belongs to the same
  // drawing language as the pill above it.
  Gdiplus::SolidBrush track(
      Gdiplus::Color(static_cast<BYTE>(0x38 * chrome), 255, 255, 255));
  Gdiplus::SolidBrush fill(
      Gdiplus::Color(static_cast<BYTE>(0xD9 * chrome), 255, 255, 255));

  FillRoundedBar(graphics, margin, y, track_width, bar_height, bar_height / 2.0f,
                 &track);

  if (progress > 0.0f) {
    const float fill_width = std::max(bar_height, track_width * progress);
    FillRoundedBar(graphics, margin, y, fill_width, bar_height,
                   bar_height / 2.0f, &fill);
  }

  if (state.duration_ms > 0) {
    // The clock at both ends, only as bright as the bar itself and only
    // once the engine has reported a length to count against.
    const float label_size = 11.0f * dpi_scale_;
    const float label_height = label_size * 1.3f;
    const float label_y = y - label_height - 2.0f * dpi_scale_;
    const float label_width = 60.0f * dpi_scale_;

    const std::wstring resolved = EffectiveFontFamily(state.font_family);
    const Gdiplus::FontFamily effective(resolved.c_str());

    Gdiplus::StringFormat near_format;
    near_format.SetAlignment(Gdiplus::StringAlignmentNear);
    near_format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                               Gdiplus::StringFormatFlagsNoClip);

    Gdiplus::StringFormat far_format;
    far_format.SetAlignment(Gdiplus::StringAlignmentFar);
    far_format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                              Gdiplus::StringFormatFlagsNoClip);

    Gdiplus::SolidBrush label_brush(
        Gdiplus::Color(static_cast<BYTE>(0x8C * chrome), 255, 255, 255));

    Gdiplus::GraphicsPath left_path;
    left_path.AddString(FormatClock(state.position_ms).c_str(), -1, &effective,
                        Gdiplus::FontStyleRegular, label_size,
                        Gdiplus::RectF(margin, label_y, label_width,
                                       label_height),
                        &near_format);
    graphics.FillPath(&label_brush, &left_path);

    Gdiplus::GraphicsPath right_path;
    right_path.AddString(FormatClock(state.duration_ms).c_str(), -1, &effective,
                         Gdiplus::FontStyleRegular, label_size,
                         Gdiplus::RectF(width - margin - label_width, label_y,
                                        label_width, label_height),
                         &far_format);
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
  if (!state.loudness_active || !state.playing) {
    return;
  }

  RECT window{};
  const HWND hwnd = hwnd_.load();

  if (hwnd) {
    ::GetWindowRect(hwnd, &window);
  }

  const float width = static_cast<float>(window.right - window.left);
  const float height = static_cast<float>(window.bottom - window.top);

  const float margin = 16.0f * dpi_scale_;
  const float bar_height = 2.0f * dpi_scale_;
  const float gap = 2.0f * dpi_scale_;
  const float progress_height = 3.0f * dpi_scale_;
  const float bottom = height - progress_height - 6.0f * dpi_scale_;

  // Stacked above the progress bar; an overlay without room for them
  // (a short window) simply skips the meter.
  const float top = bottom - bar_height * 2 - gap;
  if (top < margin) {
    return;
  }

  const float track_width = width - margin * 2.0f;

  Gdiplus::SolidBrush track(
      Gdiplus::Color(static_cast<BYTE>(0x30 * chrome), 255, 255, 255));
  Gdiplus::SolidBrush momentary_fill(
      Gdiplus::Color(static_cast<BYTE>(0xB4 * chrome), 255, 255, 255));
  Gdiplus::SolidBrush short_term_fill(
      Gdiplus::Color(static_cast<BYTE>(0x80 * chrome), 255, 255, 255));

  const float momentary = LoudnessFraction(state.loudness_momentary);
  const float short_term = LoudnessFraction(state.loudness_short_term);

  FillRoundedBar(graphics, margin, top, track_width, bar_height,
                 bar_height / 2.0f, &track);
  if (momentary > 0.0f) {
    FillRoundedBar(graphics, margin, top,
                   std::max(bar_height, track_width * momentary), bar_height,
                   bar_height / 2.0f, &momentary_fill);
  }

  const float second_y = top + bar_height + gap;
  FillRoundedBar(graphics, margin, second_y, track_width, bar_height,
                 bar_height / 2.0f, &track);
  if (short_term > 0.0f) {
    FillRoundedBar(graphics, margin, second_y,
                   std::max(bar_height, track_width * short_term), bar_height,
                   bar_height / 2.0f, &short_term_fill);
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

  Gdiplus::SolidBrush brush(ToColor(color));
  Gdiplus::Pen pen(ToColor(state.stroke_color),
                   static_cast<Gdiplus::REAL>(
                       std::max(1.0, state.stroke_width) * dpi_scale_));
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
      graphics.FillPath(&brush, &path);
      graphics.DrawPath(&pen, &path);
      graphics.SetTransform(&saved);
      y += step;
      continue;
    }

    graphics.FillPath(&brush, &path);
    graphics.DrawPath(&pen, &path);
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
                                  double karaoke) {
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
  // an outline traced over the glyphs.
  Gdiplus::Pen pen(WithAlpha(state.stroke_color, line_weight),
                   static_cast<Gdiplus::REAL>(
                       std::max(1.0, state.stroke_width) * dpi_scale_));
  pen.SetLineJoin(Gdiplus::LineJoinRound);
  graphics.DrawPath(&pen, &path);

  // The karaoke sweep: what the song has sung fills bright, what lies ahead
  // sits in its own hue when the style gives one, else back at 58% — the
  // reference's sweep, read off the line's own progress so plain LRC sweeps
  // with it too.
  if (karaoke >= 0.0 && karaoke <= 1.0) {
    Gdiplus::RectF ink;
    path.GetBounds(&ink);

    const double sung_edge = std::clamp(karaoke, 0.0, 1.0);
    const Gdiplus::Color sung = WithAlpha(color, fade);
    const Gdiplus::Color unsung =
        state.unsung_color != 0 ? WithAlpha(state.unsung_color, fade)
                                : WithAlpha(color, fade * 0.58);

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

    // Where the sung edge sits. Word timing wins: the edge rides the word
    // being sung, and between pushes it advances on the window's own clock —
    // a 200 ms push cadence must not freeze the highlight mid-word. Plain
    // LRC falls back to an equal slice of the line per character.
    float sweep_x;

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
        frac = std::clamp(
            frac + static_cast<float>(elapsed / state.word_remain_ms), 0.0f,
            1.0f);
      }

      const auto& range = state.word_ranges[static_cast<size_t>(active)];
      const int begin = std::clamp(range.first, 0, chars);
      const int finish = std::clamp(range.second, begin, chars);
      const float from = ink.X + edges[static_cast<size_t>(begin)];
      const float to = ink.X + edges[static_cast<size_t>(finish)];
      sweep_x = from + (to - from) * frac;
    } else {
      const float char_pos = static_cast<float>(sung_edge) * chars;
      const int index = std::clamp(static_cast<int>(char_pos), 0, chars - 1);
      const float into_char =
          std::clamp(char_pos - static_cast<float>(index), 0.0f, 1.0f);
      const float advance = std::max(0.0f, edges[index + 1] - edges[index]);
      sweep_x = ink.X + edges[index] + advance * into_char;
    }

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
}

}  // namespace media_core_audio
