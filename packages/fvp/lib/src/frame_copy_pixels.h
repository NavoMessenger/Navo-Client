#pragma once
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <vector>

namespace fvp {
// Establish Flutter's pixel contract once, before an immutable frame is
// published. Both native-size reads and legacy nearest-neighbour resize then
// consume the same premultiplied pixels, without another full-frame staging
// allocation on the usual native-size readback path.
inline void copyPremultipliedBgra(uint8_t* destination, const uint8_t* source,
                                  int width, int height, int stride) {
    for (int y = 0; y < height; ++y) {
        auto* row = destination + static_cast<std::size_t>(y) * width * 4U;
        const auto* input = source + static_cast<std::size_t>(y) * stride;
        std::memcpy(row, input, static_cast<std::size_t>(width) * 4U);
        for (int x = 0; x < width; ++x) {
            auto* pixel = row + static_cast<std::size_t>(x) * 4U;
            const auto alpha = static_cast<unsigned>(pixel[3]);
            if (alpha == 255U) continue;
            for (int channel = 0; channel < 3; ++channel) {
                pixel[channel] = static_cast<uint8_t>(
                    (static_cast<unsigned>(pixel[channel]) * alpha + 127U) / 255U);
            }
        }
    }
}

inline const uint8_t* frameCopyPixels(const std::vector<uint8_t>& source,
                                      int sourceWidth, int sourceHeight,
                                      int width, int height,
                                      std::vector<uint8_t>& resized) {
    if (width == sourceWidth && height == sourceHeight) return source.data();
    resized.resize(static_cast<std::size_t>(width) * height * 4U);
    for (int y = 0; y < height; ++y) {
        const auto sy = std::min(sourceHeight - 1, y * sourceHeight / height);
        for (int x = 0; x < width; ++x) {
            const auto sx = std::min(sourceWidth - 1, x * sourceWidth / width);
            std::memcpy(resized.data() + (static_cast<std::size_t>(y) * width + x) * 4U,
                        source.data() + (static_cast<std::size_t>(sy) * sourceWidth + sx) * 4U, 4U);
        }
    }
    return resized.data();
}
} // namespace fvp
