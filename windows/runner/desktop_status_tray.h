#ifndef RUNNER_DESKTOP_STATUS_TRAY_H_
#define RUNNER_DESKTOP_STATUS_TRAY_H_

#include <flutter/flutter_engine.h>

void RegisterDesktopStatusTray(flutter::FlutterEngine* engine);
void DesktopStatusTrayShowApp();
void DesktopStatusTrayQuitApp();

#endif  // RUNNER_DESKTOP_STATUS_TRAY_H_
