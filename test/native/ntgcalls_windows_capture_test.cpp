// Real Windows desktop capture, in memory only: no account, transport or files.
#include <ntgcalls/devices/desktop_capturer_module.hpp>
#include <modules/desktop_capture/desktop_capture_options.h>
#include <modules/desktop_capture/desktop_frame.h>
#include <array>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <new>

class Sink final : public ntgcalls::BaseSink {
 public:
  int64_t frameSize() override { return 1280 * 720 * 3 / 2; }
  uint8_t frameRate() override { return 30; }
  std::chrono::nanoseconds frameTime() override { return std::chrono::milliseconds(33); }
};

int main() {
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  using Options = webrtc::DesktopCaptureOptions;
  struct Guarded {
    alignas(Options) std::array<unsigned char, sizeof(Options)> storage{};
    std::array<unsigned char, 128> guard;
  } allocation;
  allocation.guard.fill(0x5A);
  auto* options = new (allocation.storage.data()) Options();
  for (auto byte : allocation.guard) {
    if (byte != 0x5A) {
      std::fprintf(stderr, "FAIL: WebRTC constructor overwrote sizeof(Options)=%zu\n", sizeof(Options));
      return 1;
    }
  }
  options->~Options();
  std::printf("PASS: DesktopCaptureOptions ABI, sizeof=%zu\n", sizeof(Options));
  Sink sink;
  int total = 0;
  for (int cycle = 0; cycle < 10; ++cycle) {
    const auto sources = ntgcalls::DesktopCapturerModule::GetSources();
    if (sources.empty()) return 1;
    std::mutex mutex;
    std::condition_variable cv;
    int frames = 0;
    ntgcalls::VideoDescription desc(ntgcalls::BaseMediaDescription::MediaSource::Desktop,
                                  1280, 720, 30, sources[cycle % sources.size()].metadata, false);
    {
      ntgcalls::DesktopCapturerModule capturer(desc, &sink);
      capturer.onData([&](bytes::unique_binary data, wrtc::FrameData dimensions) {
        if (!data || dimensions.width != 1280 || dimensions.height != 720) std::abort();
        std::lock_guard lock(mutex);
        ++frames;
        cv.notify_one();
      });
      if (cycle == 0) {
        for (const auto size : {webrtc::DesktopSize(641, 479), webrtc::DesktopSize(640, 479),
                                webrtc::DesktopSize(641, 480), webrtc::DesktopSize(1, 1)}) {
          auto frame = std::make_unique<webrtc::BasicDesktopFrame>(size);
          std::memset(frame->data(), 0, static_cast<size_t>(frame->stride()) * size.height());
          capturer.OnCaptureResult(webrtc::DesktopCapturer::Result::SUCCESS, std::move(frame));
        }
        if (frames != 4) return 1;
        frames = 0;
        std::puts("PASS: odd width/height and 1x1 capture frames");
      }
      capturer.synchronizeTime({});
      capturer.open();
      std::unique_lock lock(mutex);
      if (!cv.wait_for(lock, std::chrono::seconds(10), [&] { return frames >= 5; })) {
        std::fprintf(stderr, "FAIL: capture cycle %d: no frames\n", cycle);
        return 1;
      }
    }
    total += frames;
    std::printf("PASS: capture/stop cycle %d, %d frames\n", cycle + 1, frames);
  }
  std::printf("PASS: 10 source enumeration/start/stop cycles, %d frames\n", total);
}
