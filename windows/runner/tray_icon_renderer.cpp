#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "tray_icon_renderer.h"

#include <gdiplus.h>
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

namespace navo {
namespace {
struct DrawingSession {
  ULONG_PTR token = 0;
  DrawingSession() {
    Gdiplus::GdiplusStartupInput input;
    if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok) token = 0;
  }
  ~DrawingSession() {
    if (token) Gdiplus::GdiplusShutdown(token);
  }
};

std::wstring BadgeLabel(int count) {
  return count > 99 ? L"99+" : std::to_wstring(count);
}

void FillPill(Gdiplus::Graphics& graphics, const Gdiplus::RectF& rect) {
  Gdiplus::GraphicsPath path;
  const auto diameter = rect.Height;
  path.AddArc(rect.X, rect.Y, diameter, diameter, 90, 180);
  path.AddArc(rect.GetRight() - diameter, rect.Y, diameter, diameter, 270, 180);
  path.CloseFigure();
  Gdiplus::SolidBrush red(Gdiplus::Color(255, 0xE5, 0x39, 0x35));
  graphics.FillPath(&red, &path);
}

// Read the ICO's 32-bit BGRA color bitmap, retaining its straight alpha instead
// of making every non-black RGB pixel opaque after drawing the badge.
bool ReadIcon(HICON icon, std::vector<uint8_t>* pixels, int* width, int* height) {
  ICONINFO info{};
  if (!GetIconInfo(icon, &info)) return false;
  BITMAP bitmap{};
  const bool valid = info.hbmColor &&
      GetObject(info.hbmColor, sizeof(bitmap), &bitmap) && bitmap.bmBitsPixel == 32;
  bool copied = false;
  if (valid && bitmap.bmWidth > 0 && bitmap.bmHeight > 0) {
    *width = bitmap.bmWidth;
    *height = bitmap.bmHeight;
    pixels->resize(static_cast<size_t>(*width) * *height * 4);
    BITMAPINFO dib{};
    dib.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    dib.bmiHeader.biWidth = *width;
    dib.bmiHeader.biHeight = -*height;
    dib.bmiHeader.biPlanes = 1;
    dib.bmiHeader.biBitCount = 32;
    dib.bmiHeader.biCompression = BI_RGB;
    HDC dc = GetDC(nullptr);
    copied = GetDIBits(dc, info.hbmColor, 0, static_cast<UINT>(*height),
                      pixels->data(), &dib, DIB_RGB_COLORS) == *height;
    ReleaseDC(nullptr, dc);
  }
  if (info.hbmColor) DeleteObject(info.hbmColor);
  if (info.hbmMask) DeleteObject(info.hbmMask);
  return copied;
}

HICON RenderBadge(HICON base, int count, int size, bool overlay) {
  if (size <= 0 || size > 256 || count <= 0) return nullptr;
  static DrawingSession session;
  if (!session.token) return nullptr;
  Gdiplus::Bitmap canvas(size, size, PixelFormat32bppPARGB);
  Gdiplus::Graphics graphics(&canvas);
  graphics.Clear(Gdiplus::Color(0, 0, 0, 0));
  graphics.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
  graphics.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
  graphics.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHalf);
  graphics.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
  if (!overlay) {
    std::vector<uint8_t> pixels;
    int width = 0;
    int height = 0;
    if (!ReadIcon(base, &pixels, &width, &height)) return nullptr;
    Gdiplus::Bitmap image(width, height, width * 4, PixelFormat32bppARGB,
                         pixels.data());
    if (graphics.DrawImage(&image, 0, 0, size, size) != Gdiplus::Ok) return nullptr;
  }

  const auto label = BadgeLabel(count);
  const float badge_height = overlay ? static_cast<float>(size) - 1.0f : size * .625f;
  const float badge_width = overlay ? badge_height :
      std::min(static_cast<float>(size) - .5f,
               badge_height + static_cast<float>(label.size() - 1) * size * .22f);
  const Gdiplus::RectF rect(
      overlay ? .5f : size - badge_width - .25f,
      overlay ? .5f : size - badge_height - .25f,
      badge_width, badge_height);
  FillPill(graphics, rect);
  const float font_scale = label.size() > 2 ? .56f : (label.size() > 1 ? .64f : .74f);
  Gdiplus::Font font(L"Segoe UI", badge_height * font_scale,
                    Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
  Gdiplus::StringFormat format;
  format.SetAlignment(Gdiplus::StringAlignmentCenter);
  format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
  Gdiplus::SolidBrush white(Gdiplus::Color(255, 255, 255, 255));
  graphics.DrawString(label.c_str(), -1, &font, rect, &format, &white);
  graphics.Flush(Gdiplus::FlushIntentionSync);
  // GetHICON exports premultiplied colors, while the Windows ICO/HICON path
  // used here consumes straight BGRA. Export straight pixels explicitly;
  // otherwise white icons acquire dark outlines from alpha being applied twice.
  Gdiplus::BitmapData data{};
  const Gdiplus::Rect area(0, 0, size, size);
  if (canvas.LockBits(&area, Gdiplus::ImageLockModeRead, PixelFormat32bppARGB,
                      &data) != Gdiplus::Ok) return nullptr;
  BITMAPINFO dib{};
  dib.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  dib.bmiHeader.biWidth = size;
  dib.bmiHeader.biHeight = -size;
  dib.bmiHeader.biPlanes = 1;
  dib.bmiHeader.biBitCount = 32;
  void* destination = nullptr;
  HDC dc = GetDC(nullptr);
  HBITMAP color = CreateDIBSection(dc, &dib, DIB_RGB_COLORS, &destination, nullptr, 0);
  ReleaseDC(nullptr, dc);
  if (color && destination) {
    for (int row = 0; row < size; ++row) {
      std::memcpy(static_cast<uint8_t*>(destination) + static_cast<size_t>(row) * size * 4,
          static_cast<const uint8_t*>(data.Scan0) + row * data.Stride, size * 4);
    }
  }
  canvas.UnlockBits(&data);
  if (!color || !destination) {
    if (color) DeleteObject(color);
    return nullptr;
  }
  const int mask_stride = ((size + 15) / 16) * 2;
  std::vector<uint8_t> mask_bytes(static_cast<size_t>(mask_stride) * size, 0);
  const auto* pixels = static_cast<const uint8_t*>(destination);
  for (int row = 0; row < size; ++row) {
    for (int col = 0; col < size; ++col) {
      if (pixels[(static_cast<size_t>(row) * size + col) * 4 + 3] == 0) {
        mask_bytes[static_cast<size_t>(row) * mask_stride + col / 8] |= (0x80 >> (col % 8));
      }
    }
  }
  HBITMAP mask = CreateBitmap(size, size, 1, 1, mask_bytes.data());
  ICONINFO info{};
  info.fIcon = TRUE;
  info.hbmColor = color;
  info.hbmMask = mask;
  HICON result = mask ? CreateIconIndirect(&info) : nullptr;
  if (mask) DeleteObject(mask);
  DeleteObject(color);
  return result;
}
}  // namespace

HICON CreateBadgedTrayIcon(HICON base, int count, int size) {
  if (!base) return nullptr;
  if (count <= 0) return CopyIcon(base);
  HICON result = RenderBadge(base, count, size, false);
  return result ? result : CopyIcon(base);
}

HICON CreateTaskbarBadgeIcon(int count, int size) {
  return RenderBadge(nullptr, count, size, true);
}
}  // namespace navo
