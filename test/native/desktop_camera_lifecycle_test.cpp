// Capture stays in memory; no account, network or saved camera frames.
#include "../../windows/runner/desktop_camera_capture.h"
#include <windows.h>
#include <chrono>
#include <condition_variable>
#include <cstdio>

int main() {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  const auto devices = DesktopCameraCapture::ListDevices();
  if (devices.empty()) { std::puts("SKIP: no camera device"); return 0; }
  DesktopCameraCapture camera;
  camera.SetDeviceId(devices.front().first);
  for (int session = 0; session < 5; ++session) {
    std::mutex mutex;
    std::condition_variable cv;
    int frames = 0;
    camera.Start(true, [&](const uint8_t*, int, int, int, int, int64_t) {
      std::lock_guard lock(mutex);
      ++frames;
      cv.notify_one();
    });
    bool received = false;
    {
      std::unique_lock lock(mutex);
      received = cv.wait_for(lock, std::chrono::seconds(10), [&] { return frames >= 3; });
    }
    const auto before = std::chrono::steady_clock::now();
    camera.Stop();
    if (!received) {
      std::fprintf(stderr, "FAIL: camera session %d did not deliver frames\n", session + 1);
      return 1;
    }
    if (std::chrono::steady_clock::now() - before > std::chrono::seconds(3)) return 1;
    std::printf("PASS: camera session %d captured %d frames and released device\n", session + 1, frames);
  }
  CoUninitialize();
}
