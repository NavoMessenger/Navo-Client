#pragma once

#include <windows.h>

namespace navo {
HICON CreateBadgedTrayIcon(HICON base, int count, int size);
HICON CreateTaskbarBadgeIcon(int count, int size);
}  // namespace navo
