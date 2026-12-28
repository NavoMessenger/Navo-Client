#include "desktop_status_tray.h"

#include <commctrl.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <windows.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "resource.h"
#include "tray_icon_renderer.h"

#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "ole32.lib")

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodChannel;

constexpr UINT kTrayIconId = 1;
constexpr UINT kTrayCallback = WM_APP + 42;
constexpr UINT kCmdOpen = 1001;
constexpr UINT kCmdAi = 1003;
constexpr UINT kCmdQuit = 1002;
constexpr UINT kCmdAccountBase = 2000;
constexpr UINT_PTR kOverlayRetryTimer = 55;

class ReplyThenQuitResult : public flutter::MethodResult<EncodableValue> {
 public:
  explicit ReplyThenQuitResult(std::function<void(bool)> done)
      : done_(std::move(done)) {}

 protected:
  void SuccessInternal(const EncodableValue* /*result*/) override { Finish(true); }
  void ErrorInternal(const std::string& /*error_code*/,
                     const std::string& /*error_message*/,
                     const EncodableValue* /*error_details*/) override {
    Finish(false);
  }
  void NotImplementedInternal() override { Finish(false); }

 private:
  void Finish(bool safe_to_exit) {
    if (!done_) return;
    auto fn = std::move(done_);
    done_ = nullptr;
    fn(safe_to_exit);
  }

  std::function<void(bool)> done_;
};

bool g_quit_finishing = false;
bool g_quit_finished = false;
HWND g_tray_hwnd = nullptr;

void FinishOrderedQuit() {
  if (g_quit_finished) return;
  g_quit_finished = true;
  // Defined below the anonymous namespace.
  ::DesktopStatusTrayQuitApp();
}

struct TrayAccount {
  int slot = -1;
  std::string name;
  bool active = false;
  int unread = 0;
};

NOTIFYICONDATAW g_nid{};
bool g_tray_added = false;
std::vector<TrayAccount> g_accounts;
int g_unread = 0;
int g_overlay_retries = 0;
std::wstring g_open_label = L"Open Navo";
std::wstring g_ai_label = L"Navo AI";
std::wstring g_quit_label = L"Quit";
std::unique_ptr<MethodChannel<EncodableValue>> g_channel;
HICON g_base_icon = nullptr;
int g_base_icon_size = 0;
HICON g_tray_icon = nullptr;
HICON g_overlay_icon = nullptr;

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return L"";
  const int size = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  std::wstring out(size - 1, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, out.data(), size);
  return out;
}

HWND FindAppWindow() {
  return FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", nullptr);
}

void ShowAppWindow() {
  HWND hwnd = FindAppWindow();
  if (!hwnd) return;
  ShowWindow(hwnd, SW_RESTORE);
  ShowWindow(hwnd, SW_SHOW);
  SetForegroundWindow(hwnd);
}

int SmallIconSize() {
  const auto user32 = GetModuleHandleW(L"user32.dll");
  using WindowDpi = UINT(WINAPI*)(HWND);
  using DpiMetric = int(WINAPI*)(int, UINT);
  const auto window_dpi = reinterpret_cast<WindowDpi>(
      GetProcAddress(user32, "GetDpiForWindow"));
  const auto dpi_metric = reinterpret_cast<DpiMetric>(
      GetProcAddress(user32, "GetSystemMetricsForDpi"));
  const auto window = FindAppWindow();
  const UINT dpi = window && window_dpi ? window_dpi(window) : 96;
  const int size = dpi_metric ? dpi_metric(SM_CXSMICON, dpi) : GetSystemMetrics(SM_CXSMICON);
  return size > 0 && size <= 128 ? size : 16;
}

HICON LoadBaseIcon() {
  const int size = SmallIconSize();
  if (g_base_icon && g_base_icon_size == size) return g_base_icon;
  if (g_base_icon) DestroyIcon(g_base_icon);
  g_base_icon_size = size;
  g_base_icon = static_cast<HICON>(LoadImageW(
      GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON, size,
      size, LR_DEFAULTCOLOR));
  if (!g_base_icon) {
    g_base_icon = static_cast<HICON>(LoadImageW(GetModuleHandle(nullptr),
        MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON, 0, 0, LR_DEFAULTSIZE));
  }
  return g_base_icon;
}

std::wstring BadgeLabel(int count) {
  if (count <= 0) return L"";
  if (count > 99) return L"99+";
  return std::to_wstring(count);
}

void DestroyOwnedIcon(HICON* icon) {
  if (icon && *icon) {
    DestroyIcon(*icon);
    *icon = nullptr;
  }
}

void UpdateTaskbarOverlay();

void CALLBACK OverlayRetryTimerProc(HWND hwnd, UINT /*msg*/, UINT_PTR id,
                                    DWORD /*time*/) {
  KillTimer(hwnd, id);
  UpdateTaskbarOverlay();
}

void ScheduleOverlayRetry() {
  if (!g_tray_hwnd || g_unread <= 0) return;
  if (g_overlay_retries >= 25) return;  // ~10s at 400ms
  ++g_overlay_retries;
  SetTimer(g_tray_hwnd, kOverlayRetryTimer, 400, OverlayRetryTimerProc);
}

void UpdateTaskbarOverlay() {
  HWND hwnd = FindAppWindow();
  if (!hwnd) {
    ScheduleOverlayRetry();
    return;
  }
  if (g_tray_hwnd) {
    KillTimer(g_tray_hwnd, kOverlayRetryTimer);
  }
  g_overlay_retries = 0;

  ITaskbarList3* taskbar = nullptr;
  if (FAILED(CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&taskbar))) ||
      !taskbar) {
    ScheduleOverlayRetry();
    return;
  }
  if (FAILED(taskbar->HrInit())) {
    taskbar->Release();
    ScheduleOverlayRetry();
    return;
  }

  DestroyOwnedIcon(&g_overlay_icon);
  if (g_unread > 0) {
    g_overlay_icon = navo::CreateTaskbarBadgeIcon(g_unread, SmallIconSize());
    if (!g_overlay_icon) {
      // Fallback: keep prior behavior if badge glyph fails.
      g_overlay_icon = navo::CreateBadgedTrayIcon(LoadBaseIcon(), g_unread, SmallIconSize());
    }
    const std::wstring tip = BadgeLabel(g_unread);
    taskbar->SetOverlayIcon(hwnd, g_overlay_icon, tip.c_str());
  } else {
    taskbar->SetOverlayIcon(hwnd, nullptr, L"");
  }
  taskbar->Release();
}

void UpdateTrayAppearance() {
  if (!g_tray_added) return;

  DestroyOwnedIcon(&g_tray_icon);
  HICON base = LoadBaseIcon();
  g_tray_icon = navo::CreateBadgedTrayIcon(base, g_unread, SmallIconSize());
  g_nid.hIcon = g_tray_icon ? g_tray_icon : base;

  Shell_NotifyIconW(NIM_MODIFY, &g_nid);
  UpdateTaskbarOverlay();
}

void DestroyTray() {
  DestroyOwnedIcon(&g_tray_icon);
  DestroyOwnedIcon(&g_overlay_icon);
  HWND hwnd = FindAppWindow();
  if (hwnd) {
    ITaskbarList3* taskbar = nullptr;
    if (SUCCEEDED(CoCreateInstance(CLSID_TaskbarList, nullptr,
                                   CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&taskbar))) &&
        taskbar) {
      taskbar->SetOverlayIcon(hwnd, nullptr, L"");
      taskbar->Release();
    }
  }
  if (g_tray_added) {
    Shell_NotifyIconW(NIM_DELETE, &g_nid);
    g_tray_added = false;
  }
  DestroyOwnedIcon(&g_base_icon);
  g_base_icon_size = 0;
  if (g_tray_hwnd) {
    DestroyWindow(g_tray_hwnd);
    g_tray_hwnd = nullptr;
  }
}

void ShowContextMenu() {
  if (!g_tray_hwnd) return;
  POINT pt;
  GetCursorPos(&pt);
  HMENU menu = CreatePopupMenu();
  if (!menu) return;

  UINT account_index = 0;
  for (const auto& account : g_accounts) {
    UINT flags = MF_STRING;
    if (account.active) flags |= MF_CHECKED;
    std::wstring title = Utf8ToWide(account.name);
    if (account.unread > 0) {
      title += L" (";
      title += std::to_wstring(account.unread);
      title += L")";
    }
    AppendMenuW(menu, flags, kCmdAccountBase + account_index, title.c_str());
    ++account_index;
  }
  if (!g_accounts.empty()) {
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  }
  AppendMenuW(menu, MF_STRING, kCmdOpen, g_open_label.c_str());
  AppendMenuW(menu, MF_STRING, kCmdAi, g_ai_label.c_str());
  AppendMenuW(menu, MF_STRING, kCmdQuit, g_quit_label.c_str());

  SetForegroundWindow(g_tray_hwnd);
  const UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY, pt.x,
                                  pt.y, 0, g_tray_hwnd, nullptr);
  DestroyMenu(menu);
  PostMessage(g_tray_hwnd, WM_NULL, 0, 0);

  if (cmd == kCmdOpen) {
    ShowAppWindow();
    if (g_channel) g_channel->InvokeMethod("showApp", nullptr);
  } else if (cmd == kCmdAi) {
    ShowAppWindow();
    if (g_channel) g_channel->InvokeMethod("openAI", nullptr);
  } else if (cmd == kCmdQuit) {
    if (g_quit_finishing) return;
    g_quit_finishing = true;
    if (g_channel) {
      g_channel->InvokeMethod(
          "quitApp", nullptr,
          std::make_unique<ReplyThenQuitResult>([](bool safe_to_exit) {
            if (safe_to_exit) {
              FinishOrderedQuit();
            } else {
              // Keep the app alive when Dart could not prove native teardown.
              g_quit_finishing = false;
            }
          }));
    } else {
      FinishOrderedQuit();
    }
  } else if (cmd >= kCmdAccountBase &&
             cmd < kCmdAccountBase + g_accounts.size()) {
    const auto& account = g_accounts[cmd - kCmdAccountBase];
    EncodableMap args;
    args[EncodableValue("slot")] = EncodableValue(account.slot);
    if (g_channel) {
      g_channel->InvokeMethod("switchAccount",
                              std::make_unique<EncodableValue>(args));
    }
    ShowAppWindow();
  }
}

int toggle_id = 0;
int toggle_code = -1;
int toggle_mask = 0;
std::string toggle_owner;

LRESULT CALLBACK TrayWndProc(HWND hwnd, UINT message, WPARAM wparam,
                             LPARAM lparam) {
  if (message == WM_HOTKEY && toggle_id && wparam == static_cast<WPARAM>(toggle_id)) {
    HWND app = FindAppWindow();
    if (app && app == GetForegroundWindow() && !IsIconic(app))
      ShowWindow(app, SW_HIDE);
    else
      ShowAppWindow();
    return 0;
  }
  if (message == kTrayCallback) {
    if (LOWORD(lparam) == WM_RBUTTONUP || LOWORD(lparam) == WM_CONTEXTMENU) {
      ShowContextMenu();
      return 0;
    }
    if (LOWORD(lparam) == WM_LBUTTONUP) {
      ShowAppWindow();
      if (g_channel) g_channel->InvokeMethod("showApp", nullptr);
      return 0;
    }
  }
  return DefWindowProc(hwnd, message, wparam, lparam);
}

void EnsureTray() {
  if (g_tray_added) return;

  WNDCLASSW wc{};
  wc.lpfnWndProc = TrayWndProc;
  wc.hInstance = GetModuleHandle(nullptr);
  wc.lpszClassName = L"NavoDesktopTray";
  RegisterClassW(&wc);

  g_tray_hwnd =
      CreateWindowW(L"NavoDesktopTray", L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                    nullptr, GetModuleHandle(nullptr), nullptr);
  if (!g_tray_hwnd) return;

  ZeroMemory(&g_nid, sizeof(g_nid));
  g_nid.cbSize = sizeof(g_nid);
  g_nid.hWnd = g_tray_hwnd;
  g_nid.uID = kTrayIconId;
  g_nid.uFlags = NIF_MESSAGE | NIF_ICON;
  g_nid.uCallbackMessage = kTrayCallback;
  g_nid.hIcon = LoadBaseIcon();
  if (Shell_NotifyIconW(NIM_ADD, &g_nid)) {
    g_tray_added = true;
    g_nid.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIconW(NIM_SETVERSION, &g_nid);
  }
}

int ReadInt(const EncodableValue& value) {
  if (std::holds_alternative<int32_t>(value)) {
    return std::get<int32_t>(value);
  }
  if (std::holds_alternative<int64_t>(value)) {
    return static_cast<int>(std::get<int64_t>(value));
  }
  return 0;
}

bool BindToggle(const EncodableValue* args) {
  if (!g_tray_hwnd || !args || !std::holds_alternative<EncodableList>(*args)) return false;
  const auto& data = std::get<EncodableList>(*args);
  if (data.size() != 3 || !std::holds_alternative<std::string>(data[0])) return false;
  const auto& owner = std::get<std::string>(data[0]);
  int key = ReadInt(data[1]);
  int mask = ReadInt(data[2]);
  if (key < 0) {
    if (toggle_id && toggle_owner == owner) {
      UnregisterHotKey(g_tray_hwnd, toggle_id);
      toggle_id = 0;
      toggle_code = -1;
      toggle_owner.clear();
    }
    return true;
  }
  if (key > 255 || !(mask & 11)) return false;
  if (toggle_code != key || toggle_mask != mask) {
    int next = toggle_id == 21 ? 22 : 21;
    if (!RegisterHotKey(g_tray_hwnd, next, static_cast<UINT>(mask) | MOD_NOREPEAT,
                        static_cast<UINT>(key))) return false;
    if (toggle_id) UnregisterHotKey(g_tray_hwnd, toggle_id);
    toggle_id = next;
    toggle_code = key;
    toggle_mask = mask;
  }
  toggle_owner = owner;
  return true;
}

void HandleUpdate(const EncodableValue* args) {
  if (!args || !std::holds_alternative<EncodableMap>(*args)) return;
  const auto& map = std::get<EncodableMap>(*args);

  if (auto it = map.find(EncodableValue("unreadCount")); it != map.end()) {
    g_unread = ReadInt(it->second);
    if (g_unread < 0) g_unread = 0;
    g_overlay_retries = 0;
  }
  if (auto it = map.find(EncodableValue("openLabel")); it != map.end()) {
    if (std::holds_alternative<std::string>(it->second)) {
      g_open_label = Utf8ToWide(std::get<std::string>(it->second));
    }
  }
  if (auto it = map.find(EncodableValue("aiLabel")); it != map.end()) {
    if (std::holds_alternative<std::string>(it->second)) {
      g_ai_label = Utf8ToWide(std::get<std::string>(it->second));
    }
  }
  if (auto it = map.find(EncodableValue("quitLabel")); it != map.end()) {
    if (std::holds_alternative<std::string>(it->second)) {
      g_quit_label = Utf8ToWide(std::get<std::string>(it->second));
    }
  }
  if (auto it = map.find(EncodableValue("accounts")); it != map.end()) {
    g_accounts.clear();
    if (std::holds_alternative<EncodableList>(it->second)) {
      for (const auto& entry : std::get<EncodableList>(it->second)) {
        if (!std::holds_alternative<EncodableMap>(entry)) continue;
        const auto& account = std::get<EncodableMap>(entry);
        TrayAccount item;
        if (auto s = account.find(EncodableValue("slot")); s != account.end()) {
          item.slot = ReadInt(s->second);
        }
        if (auto n = account.find(EncodableValue("name")); n != account.end()) {
          if (std::holds_alternative<std::string>(n->second)) {
            item.name = std::get<std::string>(n->second);
          }
        }
        if (auto a = account.find(EncodableValue("active")); a != account.end()) {
          if (std::holds_alternative<bool>(a->second)) {
            item.active = std::get<bool>(a->second);
          }
        }
        if (auto u = account.find(EncodableValue("unreadCount"));
            u != account.end()) {
          item.unread = ReadInt(u->second);
          if (item.unread < 0) item.unread = 0;
        }
        g_accounts.push_back(item);
      }
    }
  }

  EnsureTray();
  UpdateTrayAppearance();
}

}  // namespace

void DesktopStatusTrayShowApp() { ShowAppWindow(); }

void DesktopStatusTrayQuitApp() {
  DestroyTray();
  HWND hwnd = FindAppWindow();
  if (hwnd) {
    DestroyWindow(hwnd);
  }
  PostQuitMessage(0);
}

void RegisterDesktopStatusTray(flutter::FlutterEngine* engine) {
  if (!engine) return;
  const auto messenger = engine->messenger();
  const auto& codec = flutter::StandardMethodCodec::GetInstance();
  g_channel = std::make_unique<MethodChannel<EncodableValue>>(
      messenger, "navo/desktop_tray", &codec);
  g_channel->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "setAIHotkey") {
      result->Success(EncodableValue(BindToggle(call.arguments())));
      return;
    }
    if (call.method_name() == "update") {
      HandleUpdate(call.arguments());
      result->Success();
      return;
    }
    if (call.method_name() == "showApp") {
      ShowAppWindow();
      result->Success();
      return;
    }
    result->NotImplemented();
  });
  EnsureTray();
}
