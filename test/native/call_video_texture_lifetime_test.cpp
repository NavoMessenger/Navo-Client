#include "../../windows/runner/call_video_texture.h"
#include <cassert>
#include <cstdio>
#include <functional>
#include <thread>

class Registrar final : public flutter::TextureRegistrar {
 public:
  flutter::TextureVariant* texture = nullptr;
  std::function<void()> completion;
  int64_t next = 0;
  int64_t RegisterTexture(flutter::TextureVariant* value) override {
    assert(!texture);
    texture = value;
    return ++next;
  }
  bool MarkTextureFrameAvailable(int64_t) override { return true; }
  bool UnregisterTexture(int64_t) override { std::abort(); }
  void UnregisterTexture(int64_t, std::function<void()> callback) override {
    completion = std::move(callback); // deliberately delay the raster reply
  }
  void Complete() {
    texture = nullptr;
    auto callback = std::move(completion);
    callback();
  }
};

int main() {
  Registrar registrar;
  const uint8_t red[] = {81, 81, 81, 81, 90, 240};
  for (int session = 0; session < 100; ++session) {
    auto texture = std::make_unique<CallVideoTexture>(&registrar);
    assert(texture->UpdateI420(red, sizeof(red), 2, 2, 0));
    auto& raster = std::get<flutter::PixelBufferTexture>(*registrar.texture);
    const FlutterDesktopPixelBuffer saved = *raster.CopyPixelBuffer(2, 2);
    assert(saved.buffer[0] > 240 && saved.buffer[2] < 10);
    texture.reset();
    // Flutter can still invoke its retained callback before acknowledgement.
    std::thread pendingRaster([&] {
      for (int n = 0; n < 100; ++n) assert(raster.CopyPixelBuffer(2, 2) == nullptr);
    });
    pendingRaster.join();
    registrar.Complete();
    // A previously acquired frame also outlives registration and its owner.
    assert(saved.buffer[0] > 240 && saved.buffer[2] < 10);
    saved.release_callback(saved.release_context);
  }
  std::puts("PASS: 100 call texture lifecycles, delayed raster unregister and frame release");
}
