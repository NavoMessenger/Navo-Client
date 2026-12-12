#pragma once

#include <cstdint>
#include <functional>
#include <mutex>
#include <thread>
#include <vector>
#include <string>
#include <utility>

// Media Foundation webcam capture → tightly-packed I420 frames.
class DesktopCameraCapture {
 public:
  using FrameCallback =
      std::function<void(const uint8_t* i420, int size, int width, int height,
                         int rotation, int64_t timestamp_ms)>;

  DesktopCameraCapture();
  ~DesktopCameraCapture();

  static std::vector<std::pair<std::string, std::string>> ListDevices();
  void SetDeviceId(const std::string& id);
  void Start(bool front, FrameCallback cb);
  void Stop();
  void SwitchCamera();
  bool IsFront() const { return front_; }

 private:
  void CaptureLoop();

  std::mutex mutex_;
  FrameCallback callback_;
  std::function<void()> interrupt_read_;
  std::thread thread_;
  bool running_ = false;
  bool front_ = true;
  std::string device_id_;
  int target_w_ = 1280;
  int target_h_ = 720;
};
