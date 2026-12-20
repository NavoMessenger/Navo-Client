#include "flutter_window.h"

#include <optional>
#include <utility>

#include "flutter/generated_plugin_registrant.h"
#include "desktop_multi_window/desktop_multi_window_plugin.h"
#include "fvp/fvp_plugin_c_api.h"
#include "webview_windows/webview_windows_plugin.h"
#include "camera_desktop/camera_desktop_plugin.h"
#include "navo_channels.h"
#include "web_proxy_plugin.h"
#include "navo_miniapp_window.h"

namespace {
constexpr wchar_t kNavoPrimaryWindowProperty[] =
    L"Navo.im.navo.app.PrimaryWindow";
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }
  // Child engines use the plugin's FlutterWindowWrapper, so only the real
  // runner window receives this cross-process identity marker.
  SetPropW(GetHandle(), kNavoPrimaryWindowProperty,
           reinterpret_cast<HANDLE>(1));

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  DesktopMultiWindowSetWindowCreatedCallback([](void *controller,
                                                 const char *arguments) {
    auto *flutter_view_controller =
        reinterpret_cast<flutter::FlutterViewController *>(controller);
    auto *registry = flutter_view_controller->engine();
    const std::string args = arguments ? arguments : "";
    if (args.find("\"businessId\":\"miniapp\"") != std::string::npos) {
      CameraDesktopPluginRegisterWithRegistrar(registry->GetRegistrarForPlugin("CameraDesktopPlugin"));
      WebviewWindowsPluginRegisterWithRegistrar(
          registry->GetRegistrarForPlugin("WebviewWindowsPlugin"));
    } else if (args.find("\"businessId\":\"desktopAux\"") != std::string::npos &&
               args.find("\"kind\":\"media\"") != std::string::npos) {
      FvpPluginCApiRegisterWithRegistrar(
          registry->GetRegistrarForPlugin("FvpPluginCApi"));
    } else if (args.find("\"businessId\":\"desktopAux\"") != std::string::npos &&
               args.find("\"kind\":\"call\"") != std::string::npos) {
      extern void RegisterWindowsCallMediaView(flutter::FlutterEngine* engine);
      RegisterWindowsCallMediaView(registry);
    }
    RegisterNavoMiniAppWindow(flutter_view_controller);
  });
  RegisterNavoChannels(flutter_controller_->engine(), GetHandle());
  RegisterNavoWebProxy(flutter_controller_->engine(), GetHandle());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  StopNavoWebProxy();
  if (GetHandle()) {
    RemovePropW(GetHandle(), kNavoPrimaryWindowProperty);
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
