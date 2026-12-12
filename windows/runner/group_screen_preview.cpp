#include "group_screen_preview.h"
#include <windows.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <algorithm>
#include <cmath>

using Microsoft::WRL::ComPtr;
namespace {
struct ComScope {
  HRESULT result = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  ~ComScope() { if (SUCCEEDED(result)) CoUninitialize(); }
};
}

std::vector<uint8_t> GroupScreenPreview(int64_t id, bool display, int requested_width) {
  RECT rect{};
  HWND window = nullptr;
  if (display) {
    if (id == -1) {
      rect = {GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN),
              GetSystemMetrics(SM_XVIRTUALSCREEN) + GetSystemMetrics(SM_CXVIRTUALSCREEN),
              GetSystemMetrics(SM_YVIRTUALSCREEN) + GetSystemMetrics(SM_CYVIRTUALSCREEN)};
    } else {
      if (id < 0 || id > 256) return {};
      DISPLAY_DEVICEW device{}; device.cb = sizeof(device);
      DEVMODEW mode{}; mode.dmSize = sizeof(mode);
      if (!EnumDisplayDevicesW(nullptr, static_cast<DWORD>(id), &device, 0) ||
          !(device.StateFlags & DISPLAY_DEVICE_ACTIVE) ||
          !EnumDisplaySettingsExW(device.DeviceName, ENUM_CURRENT_SETTINGS, &mode, 0)) return {};
      rect = {mode.dmPosition.x, mode.dmPosition.y,
              mode.dmPosition.x + static_cast<LONG>(mode.dmPelsWidth),
              mode.dmPosition.y + static_cast<LONG>(mode.dmPelsHeight)};
    }
  } else {
    window = reinterpret_cast<HWND>(static_cast<intptr_t>(id));
    if (!IsWindow(window) || IsIconic(window) || !GetWindowRect(window, &rect)) return {};
  }
  const int source_w = rect.right - rect.left, source_h = rect.bottom - rect.top;
  if (source_w <= 0 || source_h <= 0) return {};
  const int width = std::clamp(requested_width, 64, 1280);
  const int height = std::clamp(static_cast<int>(std::lround(static_cast<double>(source_h) * width / source_w)), 1, 1280);
  HDC source = display ? GetDC(nullptr) : GetWindowDC(window);
  if (!source) return {};
  HDC target = CreateCompatibleDC(source);
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width; info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1; info.bmiHeader.biBitCount = 32; info.bmiHeader.biCompression = BI_RGB;
  void* pixels = nullptr;
  HBITMAP bitmap = CreateDIBSection(source, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
  if (!target || !bitmap) {
    if (bitmap) DeleteObject(bitmap);
    if (target) DeleteDC(target);
    ReleaseDC(window, source); return {};
  }
  HGDIOBJ previous = SelectObject(target, bitmap);
  SetStretchBltMode(target, HALFTONE);
  const bool captured = StretchBlt(target, 0, 0, width, height, source,
      display ? rect.left : 0, display ? rect.top : 0, source_w, source_h, SRCCOPY | CAPTUREBLT);
  std::vector<uint8_t> bgra;
  if (captured) {
    auto* bytes = static_cast<uint8_t*>(pixels);
    bgra.assign(bytes, bytes + static_cast<size_t>(width) * height * 4);
    for (size_t n = 3; n < bgra.size(); n += 4) bgra[n] = 255;
  }
  SelectObject(target, previous); DeleteObject(bitmap); DeleteDC(target); ReleaseDC(window, source);
  if (bgra.empty()) return {};
  ComScope com;
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))) ||
      FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) ||
      FAILED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(&frame, nullptr)) || FAILED(frame->Initialize(nullptr)) ||
      FAILED(frame->SetSize(static_cast<UINT>(width), static_cast<UINT>(height)))) return {};
  WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
  if (FAILED(frame->SetPixelFormat(&format)) || format != GUID_WICPixelFormat32bppBGRA ||
      FAILED(frame->WritePixels(static_cast<UINT>(height), static_cast<UINT>(width * 4), static_cast<UINT>(bgra.size()), bgra.data())) ||
      FAILED(frame->Commit()) || FAILED(encoder->Commit())) return {};
  STATSTG stat{}; HGLOBAL memory = nullptr;
  if (FAILED(stream->Stat(&stat, STATFLAG_NONAME)) || stat.cbSize.QuadPart > 8 * 1024 * 1024 ||
      FAILED(GetHGlobalFromStream(stream.Get(), &memory))) return {};
  const auto* bytes = static_cast<const uint8_t*>(GlobalLock(memory));
  if (!bytes) return {};
  std::vector<uint8_t> png(bytes, bytes + static_cast<size_t>(stat.cbSize.QuadPart));
  GlobalUnlock(memory);
  return png;
}
