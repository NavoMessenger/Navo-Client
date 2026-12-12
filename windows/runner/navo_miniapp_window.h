#ifndef RUNNER_NAVO_MINIAPP_WINDOW_H_
#define RUNNER_NAVO_MINIAPP_WINDOW_H_

#include <flutter/flutter_view_controller.h>

/// Registers navo/miniapp_window on a secondary Flutter engine so Mini App
/// child windows can close/maximize without touching the main window.
void RegisterNavoMiniAppWindow(flutter::FlutterViewController* controller);

#endif  // RUNNER_NAVO_MINIAPP_WINDOW_H_
