#ifndef RUNNER_NAVO_CHANNELS_H_
#define RUNNER_NAVO_CHANNELS_H_

#include <flutter/flutter_engine.h>
#include <windows.h>

void RegisterNavoChannels(flutter::FlutterEngine* engine, HWND main_window = nullptr);

/// Leave borderless fullscreen without forcing the window visible (for
/// title-bar close → tray hide). No-op when not fullscreen.
void NavoExitDesktopFullScreenIfNeeded();

// Window-local display capability; available to every secondary engine.
void RegisterNavoRefreshRate(flutter::FlutterEngine* engine, HWND window);

#endif  // RUNNER_NAVO_CHANNELS_H_
