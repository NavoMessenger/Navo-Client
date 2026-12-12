#pragma once
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <optional>

namespace navo {
struct VideoFrameDimensions { int width; int height; };

// Metadata belongs to received/captured frames, not to a mounted texture.
// Two fixed role slots avoid per-frame events and reset on a new call session.
class DirectVideoDimensions {
 public:
  void ResetLocal(int64_t session) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (session_ == session) present_[1] = false;
  }
  std::optional<VideoFrameDimensions> Observe(int64_t session, bool local,
      int width, int height, int rotation, size_t bytes) {
    if (width <= 0 || height <= 0 || width > 16384 || height > 16384 ||
        ((width | height) & 1) ||
        bytes < static_cast<size_t>(width) * height * 3 / 2) return std::nullopt;
    rotation = ((rotation % 360) + 360) % 360;
    if (rotation % 90 != 0) return std::nullopt;
    if (rotation == 90 || rotation == 270) {
      const int previous = width; width = height; height = previous;
    }
    std::lock_guard<std::mutex> lock(mutex_);
    if (session_ != session) {
      session_ = session;
      present_[0] = present_[1] = false;
    }
    const int index = local ? 1 : 0;
    if (present_[index] && sizes_[index].width == width &&
        sizes_[index].height == height) return std::nullopt;
    sizes_[index] = {width, height};
    present_[index] = true;
    return sizes_[index];
  }
 private:
  std::mutex mutex_;
  int64_t session_ = 0;
  bool present_[2] = {false, false};
  VideoFrameDimensions sizes_[2] = {};
};
}
