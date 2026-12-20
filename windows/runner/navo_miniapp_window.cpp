#include "navo_miniapp_window.h"
#include "navo_channels.h"

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <Windows.h>

#include <memory>
#include <optional>
#include <string>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodChannel;
using flutter::MethodResult;

HWND TopLevelFromView(HWND view) {
  if (!view) return nullptr;
  HWND current = view;
  HWND parent = GetParent(current);
  while (parent) {
    current = parent;
    parent = GetParent(current);
  }
  return current;
}

std::optional<double> ReadDouble(const EncodableMap& map, const char* key) {
  const auto it = map.find(EncodableValue(key));
  if (it == map.end()) return std::nullopt;
  if (std::holds_alternative<double>(it->second)) {
    return std::get<double>(it->second);
  }
  if (std::holds_alternative<int32_t>(it->second)) {
    return static_cast<double>(std::get<int32_t>(it->second));
  }
  if (std::holds_alternative<int64_t>(it->second)) {
    return static_cast<double>(std::get<int64_t>(it->second));
  }
  return std::nullopt;
}

std::optional<std::string> ReadString(const EncodableMap& map, const char* key) {
  const auto it = map.find(EncodableValue(key));
  if (it == map.end()) return std::nullopt;
  if (std::holds_alternative<std::string>(it->second)) {
    return std::get<std::string>(it->second);
  }
  return std::nullopt;
}

bool ReadBool(const EncodableMap& map, const char* key) {
  const auto it = map.find(EncodableValue(key));
  if (it == map.end()) return false;
  if (std::holds_alternative<bool>(it->second)) {
    return std::get<bool>(it->second);
  }
  return false;
}

void CenterWindow(HWND hwnd, int width, int height) {
  const HMONITOR monitor =
      MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfo(monitor, &info)) return;
  const RECT& work = info.rcWork;
  const int x = work.left + ((work.right - work.left) - width) / 2;
  const int y = work.top + ((work.bottom - work.top) - height) / 2;
  SetWindowPos(hwnd, nullptr, x, y, width, height,
               SWP_NOZORDER | SWP_NOACTIVATE);
}

void HandleConfigure(HWND hwnd, const EncodableMap& args,
                     std::unique_ptr<MethodResult<EncodableValue>> result) {
  if (const auto title = ReadString(args, "title")) {
    if (!title->empty()) {
      const int size =
          MultiByteToWideChar(CP_UTF8, 0, title->c_str(), -1, nullptr, 0);
      std::wstring wide(size > 0 ? size - 1 : 0, L'\0');
      if (size > 1) {
        MultiByteToWideChar(CP_UTF8, 0, title->c_str(), -1, wide.data(), size);
        SetWindowTextW(hwnd, wide.c_str());
      }
    }
  }

  const auto width = ReadDouble(args, "width");
  const auto height = ReadDouble(args, "height");
  const bool center = ReadBool(args, "center");
  if (width && height && *width > 0 && *height > 0) {
    const int w = static_cast<int>(*width);
    const int h = static_cast<int>(*height);
    if (center) {
      CenterWindow(hwnd, w, h);
    } else {
      SetWindowPos(hwnd, nullptr, 0, 0, w, h,
                   SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    }
  } else if (center) {
    RECT rect{};
    if (GetWindowRect(hwnd, &rect)) {
      CenterWindow(hwnd, rect.right - rect.left, rect.bottom - rect.top);
    }
  }
  result->Success();
}

}  // namespace

void RegisterNavoMiniAppWindow(flutter::FlutterViewController* controller) {
  if (!controller || !controller->engine() || !controller->view()) return;

  HWND view = controller->view()->GetNativeWindow();
  HWND hwnd = TopLevelFromView(view);
  if (!hwnd) return;
  RegisterNavoRefreshRate(controller->engine(), hwnd);

  auto channel = std::make_shared<MethodChannel<EncodableValue>>(
      controller->engine()->messenger(), "navo/miniapp_window",
      &flutter::StandardMethodCodec::GetInstance());

  struct MiniAppPlacement {
    WINDOWPLACEMENT placement{};
    LONG_PTR style = 0;
    bool active = false;
  };
  auto fullscreen = std::make_shared<MiniAppPlacement>();
  channel->SetMethodCallHandler(
      [hwnd, fullscreen](const auto& call, auto result) {
        const std::string& method = call.method_name();
        if (method == "configure") {
          const auto* args = std::get_if<EncodableMap>(call.arguments());
          HandleConfigure(hwnd, args ? *args : EncodableMap{},
                          std::move(result));
          return;
        }
        if (method == "miniAppFullscreen") {
          const auto* args = std::get_if<EncodableMap>(call.arguments());
          const bool enabled = args && ReadBool(*args, "enabled");
          if (enabled && !fullscreen->active) {
            MONITORINFO monitor{};
            monitor.cbSize = sizeof(monitor);
            fullscreen->placement.length = sizeof(WINDOWPLACEMENT);
            if (!GetWindowPlacement(hwnd, &fullscreen->placement) ||
                !GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                                &monitor)) {
              result->Error("fullscreen", "Window placement unavailable");
              return;
            }
            fullscreen->style = GetWindowLongPtr(hwnd, GWL_STYLE);
            if (IsZoomed(hwnd)) ShowWindow(hwnd, SW_RESTORE);
            SetWindowLongPtr(hwnd, GWL_STYLE,
                             fullscreen->style & ~(WS_OVERLAPPEDWINDOW | WS_MAXIMIZE));
            const RECT& bounds = monitor.rcMonitor;
            fullscreen->active = SetWindowPos(
                hwnd, HWND_TOP, bounds.left, bounds.top,
                bounds.right - bounds.left, bounds.bottom - bounds.top,
                SWP_FRAMECHANGED | SWP_NOOWNERZORDER) != FALSE;
            if (!fullscreen->active) {
              SetWindowLongPtr(hwnd, GWL_STYLE, fullscreen->style);
              SetWindowPlacement(hwnd, &fullscreen->placement);
              result->Error("fullscreen", "Cannot resize Mini App");
              return;
            }
          } else if (!enabled && fullscreen->active) {
            SetWindowLongPtr(hwnd, GWL_STYLE, fullscreen->style);
            SetWindowPlacement(hwnd, &fullscreen->placement);
            SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                         SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
            fullscreen->active = false;
          }
          result->Success();
          return;
        }
        if (method == "maximize") {
          ShowWindow(hwnd, SW_MAXIMIZE);
          result->Success();
          return;
        }
        if (method == "unmaximize") {
          ShowWindow(hwnd, SW_RESTORE);
          result->Success();
          return;
        }
        if (method == "isMaximized") {
          result->Success(EncodableValue(IsZoomed(hwnd) != 0));
          return;
        }
        if (method == "close") {
          // Close only the Mini App HWND — not the main Flutter window.
          PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
          return;
        }
        if (method == "hide") {
          ShowWindow(hwnd, SW_HIDE);
          result->Success();
          return;
        }
        if (method == "prepareForHide") {
          if (IsZoomed(hwnd)) {
            ShowWindow(hwnd, SW_RESTORE);
          }
          // The active page has already paused audio before invoking this
          // method. Hide before destroying its texture so a maximized media
          // window cannot expose a black frame during native player drain.
          ShowWindow(hwnd, SW_HIDE);
          result->Success();
          return;
        }
        if (method == "enterFullscreen") {
          ShowWindow(hwnd, SW_MAXIMIZE);
          result->Success();
          return;
        }
        if (method == "exitFullscreen") {
          ShowWindow(hwnd, SW_RESTORE);
          result->Success();
          return;
        }
        if (method == "setAlwaysOnTop") {
          const auto* args = std::get_if<EncodableMap>(call.arguments());
          const bool value = args && ReadBool(*args, "value");
          SetWindowPos(hwnd, value ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                       SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
          result->Success();
          return;
        }
        result->NotImplemented();
      });
}
