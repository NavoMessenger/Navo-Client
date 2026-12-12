// Negative control reproduces the original undersized ABI safely inside guards.
#ifdef NAVO_EXPECT_ABI_MISMATCH
#undef RTC_ENABLE_WIN_WGC
#endif
#include <modules/desktop_capture/desktop_capture_options.h>
#include <array>
#include <cstdio>
#include <new>

int main() {
  using Options = webrtc::DesktopCaptureOptions;
  struct Guarded {
    alignas(Options) std::array<unsigned char, sizeof(Options)> storage{};
    std::array<unsigned char, 128> guard;
  } allocation;
  allocation.guard.fill(0x5A);
  auto* options = new (allocation.storage.data()) Options();
  bool overwritten = false;
  for (auto byte : allocation.guard) overwritten |= byte != 0x5A;
#ifdef NAVO_EXPECT_ABI_MISMATCH
  // Do not destroy with an incompatible layout.
  (void) options;
  std::printf("Negative control: sizeof=%zu, overwritten=%d\n", sizeof(Options), overwritten);
  return overwritten ? 0 : 1;
#else
  options->~Options();
  std::printf("Fixed ABI: sizeof=%zu, overwritten=%d\n", sizeof(Options), overwritten);
  return overwritten ? 1 : 0;
#endif
}
