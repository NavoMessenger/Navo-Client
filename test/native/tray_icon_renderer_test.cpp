#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "../../windows/runner/tray_icon_renderer.h"

#include <gdiplus.h>
#include <shellapi.h>
#include <cassert>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <vector>

struct Pixels {
  int width;
  int height;
  std::vector<uint8_t> bytes;
};

Pixels ReadPixels(HICON icon) {
  assert(icon);
  ICONINFO info{};
  assert(GetIconInfo(icon, &info));
  BITMAP bitmap{};
  assert(GetObject(info.hbmColor, sizeof(bitmap), &bitmap));
  assert(bitmap.bmBitsPixel == 32);
  Pixels result{bitmap.bmWidth, bitmap.bmHeight, {}};
  result.bytes.resize(static_cast<size_t>(result.width) * result.height * 4);
  BITMAPINFO dib{};
  dib.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  dib.bmiHeader.biWidth = result.width;
  dib.bmiHeader.biHeight = -result.height;
  dib.bmiHeader.biPlanes = 1;
  dib.bmiHeader.biBitCount = 32;
  dib.bmiHeader.biCompression = BI_RGB;
  HDC dc = GetDC(nullptr);
  assert(GetDIBits(dc, info.hbmColor, 0, result.height, result.bytes.data(),
                   &dib, DIB_RGB_COLORS) == result.height);
  ReleaseDC(nullptr, dc);
  DeleteObject(info.hbmColor);
  DeleteObject(info.hbmMask);
  return result;
}

void CheckContour(const Pixels& pixels, int size) {
  assert(pixels.width == size && pixels.height == size);
  assert(pixels.bytes[3] == 0);  // transparent top-left corner
  int partial = 0;
  for (int y = 0; y < size / 2; ++y) {
    for (int x = 0; x < size; ++x) {
      const size_t i = (static_cast<size_t>(y) * size + x) * 4;
      const int alpha = pixels.bytes[i + 3];
      if (alpha > 0 && alpha < 255) ++partial;
    }
  }
  // The old badge renderer flattened all these contour pixels to alpha=255.
  assert(partial >= 3);
}

int wmain(int argc, wchar_t* argv[]) {
  assert(SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)));
  Gdiplus::GdiplusStartupInput input;
  ULONG_PTR token = 0;
  assert(Gdiplus::GdiplusStartup(&token, &input, nullptr) == Gdiplus::Ok);
  if (argc == 2) {
    // Read through Explorer's icon API, including cached shortcut icons.
    SHFILEINFOW info{};
    assert(SHGetFileInfoW(argv[1], 0, &info, sizeof(info), SHGFI_ICON | SHGFI_LARGEICON));
    const auto pixels = ReadPixels(info.hIcon);
    CheckContour(pixels, pixels.width);
    DestroyIcon(info.hIcon);
    Gdiplus::GdiplusShutdown(token);
    CoUninitialize();
    return 0;
  }
  {
    BITMAPINFO dib{};
    dib.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    dib.bmiHeader.biWidth = 720;
    dib.bmiHeader.biHeight = -420;
    dib.bmiHeader.biPlanes = 1;
    dib.bmiHeader.biBitCount = 32;
    HDC screen = GetDC(nullptr);
    HDC dc = CreateCompatibleDC(screen);
    void* canvas_pixels = nullptr;
    HBITMAP canvas = CreateDIBSection(screen, &dib, DIB_RGB_COLORS, &canvas_pixels, nullptr, 0);
    assert(canvas && canvas_pixels);
    auto previous = SelectObject(dc, canvas);
    auto* rgba = static_cast<uint32_t*>(canvas_pixels);
    for (int y = 0; y < 420; ++y) {
      for (int x = 0; x < 720; ++x) rgba[y * 720 + x] = x < 360 ? 0xFFF5F6F8 : 0xFF1E2127;
    }
    const wchar_t* names[] = {L"app_icon", L"app_icon_white", L"app_icon_blue",
                             L"app_icon_purple", L"app_icon_pixel"};
    int variant = 0;
    for (const auto* name : names) {
      const std::wstring path = std::wstring(L"windows/runner/resources/") + name + L".ico";
      for (const int size : {16, 20, 24, 32, 48}) {
        HICON base = static_cast<HICON>(LoadImageW(nullptr, path.c_str(), IMAGE_ICON,
                                                 size, size, LR_LOADFROMFILE));
        CheckContour(ReadPixels(base), size);
        const auto source = ReadPixels(base);
        int column = 0;
        for (const int count : {0, 1, 42, 123}) {
          HICON icon = navo::CreateBadgedTrayIcon(base, count, size);
          auto pixels = ReadPixels(icon);
          CheckContour(pixels, size);
          // A badge must not change the uncovered top edge's opacity/color.
          // Compare premultiplied contributions to account for 8-bit rounding.
          // This also catches double-applied alpha (a dark fringe).
          for (int row = 0; row < size / 4; ++row) {
            for (int col = 0; col < size; ++col) {
              const size_t i = (static_cast<size_t>(row) * size + col) * 4;
              assert(std::abs(source.bytes[i+3] - pixels.bytes[i+3]) <= 1);
              for (int channel = 0; channel < 3; ++channel) {
                const int before = (source.bytes[i+channel] * source.bytes[i+3] + 127) / 255;
                const int after = (pixels.bytes[i+channel] * pixels.bytes[i+3] + 127) / 255;
                assert(std::abs(before - after) <= 1);
              }
            }
          }
          if (size == 32) {
            for (int background = 0; background < 2; ++background) {
              assert(DrawIconEx(dc, background * 360 + 24 + column * 78,
                  24 + variant * 68, icon, size, size, 0, nullptr, DI_NORMAL));
            }
          }
          DestroyIcon(icon);
          ++column;
        }
        HICON overlay = navo::CreateTaskbarBadgeIcon(42, size);
        CheckContour(ReadPixels(overlay), size);
        DestroyIcon(overlay);
        DestroyIcon(base);
      }
      ++variant;
    }
    // Also show native tray-sized results without upscaling.
    int x = 24;
    for (const int size : {16, 20, 24, 32, 48}) {
      HICON base = static_cast<HICON>(LoadImageW(nullptr,
          L"windows/runner/resources/app_icon.ico", IMAGE_ICON, size, size, LR_LOADFROMFILE));
      HICON icon = navo::CreateBadgedTrayIcon(base, 7, size);
      assert(DrawIconEx(dc, x, 365, icon, size, size, 0, nullptr, DI_NORMAL));
      assert(DrawIconEx(dc, x + 360, 365, icon, size, size, 0, nullptr, DI_NORMAL));
      x += 62;
      DestroyIcon(icon);
      DestroyIcon(base);
    }
    GdiFlush();
    Gdiplus::Bitmap preview(720, 420, 720 * 4, PixelFormat32bppRGB,
                            static_cast<uint8_t*>(canvas_pixels));
    const CLSID png_encoder = {0x557cf406, 0x1a04, 0x11d3,
                              {0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e}};
    assert(preview.Save(L"build/windows-icon-preview.png", &png_encoder, nullptr) == Gdiplus::Ok);
    SelectObject(dc, previous);
    DeleteObject(canvas);
    DeleteDC(dc);
    ReleaseDC(nullptr, screen);
  }
  Gdiplus::GdiplusShutdown(token);
  CoUninitialize();
}
