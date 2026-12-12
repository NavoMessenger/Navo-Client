#include "../../packages/fvp/lib/src/frame_copy_pixels.h"
#include <cassert>

int main() {
    // Mixed opaque/transparent pixels and padded native rows. Compare every
    // output byte with the old resize-then-premultiply algorithm, including
    // legacy enlargement and portrait/landscape targets.
    constexpr int sw = 257, sh = 7, stride = sw * 4 + 12;
    std::vector<uint8_t> straight(stride * sh, 0xaa);
    for (int y = 0; y < sh; ++y) for (int x = 0; x < sw; ++x) {
        auto* p = straight.data() + y * stride + x * 4;
        p[0] = (x * 17 + y * 3) % 256;
        p[1] = (x * 7 + y * 31) % 256;
        p[2] = 255 - p[0];
        p[3] = x % 256;
    }
    std::vector<uint8_t> published(sw * sh * 4);
    fvp::copyPremultipliedBgra(published.data(), straight.data(), sw, sh, stride);
    for (auto [w, h] : {std::pair{sw, sh}, std::pair{26, 14}, std::pair{6, 3}, std::pair{1, 1}}) {
        std::vector<uint8_t> scratch;
        const auto* out = fvp::frameCopyPixels(published, sw, sh, w, h, scratch);
        if (w == sw && h == sh) {
            assert(out == published.data());
            assert(scratch.capacity() == 0); // zero staging storage
        }
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
            const auto* original = straight.data() + (y * sh / h) * stride + (x * sw / w) * 4;
            for (int c = 0; c < 4; ++c) {
                const auto expected = c == 3 ? original[c]
                    : (unsigned(original[c]) * original[3] + 127U) / 255U;
                assert(out[(y * w + x) * 4 + c] == expected);
            }
        }
    }
}
