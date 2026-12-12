#include "flutter_window.h"

#include "flutter_windows.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "tchar.h"

#include <iostream>

#include "multi_window_manager.h"
#include "multi_window_plugin_internal.h"

FlutterWindow::FlutterWindow(const std::string& id,
                             const WindowConfiguration config)
    : id_(id), window_argument_(config.arguments) {
  hide_instead_of_close_ =
      window_argument_.find("\"businessId\":\"desktopAux\"") != std::string::npos &&
      window_argument_.find("\"kind\":\"call\"") != std::string::npos;
  cleanup_before_close_ =
      window_argument_.find("\"businessId\":\"desktopAux\"") != std::string::npos &&
      window_argument_.find("\"kind\":\"media\"") != std::string::npos;
}

bool FlutterWindow::OnCreate() {
  // Called when the window is created
  RECT frame = GetClientArea();

  flutter::DartProject project(L"data");
  std::vector<std::string> entrypoint_args = {"multi_window", id_,
                                              window_argument_};
  project.set_dart_entrypoint_arguments(entrypoint_args);
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project);

  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    std::cerr << "Failed to setup FlutterViewController." << std::endl;
    SetLastError(ERROR_DLL_INIT_FAILED);
    return false;
  }

  auto view_handle = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(view_handle);

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }
  MultiWindowManager::Instance()->RemoveManagedFlutterWindowLater(id_);
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd,
                                      UINT const message,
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
    case WM_CLOSE:
      if ((cleanup_before_close_ || hide_instead_of_close_) && wparam != 1) {
        // Keep the engine visible long enough to receive the close message.
        // Dart pauses audio, restores a maximized/fullscreen window, unmounts
        // textures, then hides it. Hiding before InvokeMethod can throttle the
        // child engine and leave audio playing in the background.
        flutter::MethodChannel<flutter::EncodableValue> channel(
            flutter_controller_->engine()->messenger(),
            "mixin.one/desktop_multi_window",
            &flutter::StandardMethodCodec::GetInstance());
        channel.InvokeMethod("onCloseRequested", nullptr);
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

FlutterWindow::~FlutterWindow() {
  // Cleanup is handled by Win32Window::Destroy()
}
