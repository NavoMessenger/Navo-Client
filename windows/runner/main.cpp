#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>

#include "app_links/app_links_plugin_c_api.h"
#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr wchar_t kNavoPrimaryInstanceMutex[] =
    L"Local\\Navo.im.navo.app.PrimaryInstance";
constexpr wchar_t kNavoPrimaryWindowProperty[] =
    L"Navo.im.navo.app.PrimaryWindow";

HWND FindNavoPrimaryWindow() {
  struct SearchState {
    HWND window = nullptr;
  } state;
  EnumWindows(
      [](HWND window, LPARAM parameter) -> BOOL {
        auto* state = reinterpret_cast<SearchState*>(parameter);
        if (GetPropW(window, kNavoPrimaryWindowProperty) != nullptr) {
          state->window = window;
          return FALSE;
        }
        return TRUE;
      },
      reinterpret_cast<LPARAM>(&state));
  return state.window;
}

void ActivateExistingNavo() {
  HWND window = nullptr;
  // The mutex is acquired before Flutter creates its HWND. A near-simultaneous
  // second launch waits only for the primary marker, never starts Dart itself.
  for (int attempt = 0; attempt < 50 && !window; ++attempt) {
    window = FindNavoPrimaryWindow();
    if (!window) Sleep(100);
  }
  if (!window) return;
  SendAppLink(window);
  WINDOWPLACEMENT placement = {sizeof(WINDOWPLACEMENT)};
  if (GetWindowPlacement(window, &placement) &&
      placement.showCmd == SW_SHOWMAXIMIZED) {
    ShowWindow(window, SW_SHOWMAXIMIZED);
  } else {
    ShowWindow(window, SW_RESTORE);
  }
  SetWindowPos(window, HWND_TOP, 0, 0, 0, 0,
               SWP_SHOWWINDOW | SWP_NOSIZE | SWP_NOMOVE);
  SetForegroundWindow(window);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  HANDLE primary_instance =
      CreateMutexW(nullptr, TRUE, kNavoPrimaryInstanceMutex);
  if (primary_instance && GetLastError() == ERROR_ALREADY_EXISTS) {
    const std::wstring diagnostic =
        L"[independent-window] platform=windows build=" +
        std::to_wstring(FLUTTER_VERSION_BUILD) + L" stage=duplicateInstance";
    OutputDebugStringW(diagnostic.c_str());
    ActivateExistingNavo();
    CloseHandle(primary_instance);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Navo", origin, size)) {
    return EXIT_FAILURE;
  }
  // Title-bar close minimizes; destroy/quit happens via taskbar Close while
  // minimized (see Win32Window::MessageHandler WM_CLOSE).
  window.SetQuitOnClose(false);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (primary_instance) CloseHandle(primary_instance);
  return EXIT_SUCCESS;
}
