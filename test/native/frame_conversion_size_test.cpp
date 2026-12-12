// Requires the platform MDK headers and library used by the FVP build.
#include "mdk/VideoFrame.h"
#include "../../packages/fvp/lib/src/frame_readback_buffer.h"
#include <cassert>
#include <iostream>
#include <vector>

int main() {
    for (const auto edge : {720, 320}) for (const auto dimensions : {std::make_pair(3840, 2160), std::make_pair(2160, 3840)}) {
        const auto width = dimensions.first, height = dimensions.second;
        std::vector<uint8_t> pixels(static_cast<size_t>(width) * height * 4U);
        for (size_t i = 0; i < pixels.size(); i += 4) {
            pixels[i] = 64; pixels[i + 1] = 128; pixels[i + 2] = 192; pixels[i + 3] = 255;
        }
        const uint8_t* data[] = {pixels.data()};
        int stride[] = {width * 4};
        mdk::VideoFrame source(width, height, mdk::PixelFormat::BGRA, stride, data);
        const auto bounds = fvp::boundedFrameSize(source.width(), source.height(), edge, edge);
        auto converted = source.to(mdk::PixelFormat::BGRA, bounds.first, bounds.second);
        assert(converted && converted.bufferData());
        assert(converted.width() == bounds.first && converted.height() == bounds.second);
        for (int y = 0; y < converted.height(); ++y) {
            const auto* row = converted.bufferData() + y * converted.bytesPerLine();
            for (int x = 0; x < converted.width(); ++x) {
                assert(row[x * 4] == 64 && row[x * 4 + 1] == 128);
                assert(row[x * 4 + 2] == 192 && row[x * 4 + 3] == 255);
            }
        }
        std::cout << width << 'x' << height << " -> " << converted.width() << 'x'
                  << converted.height() << " BGRA bytes="
                  << converted.width() * converted.height() * 4 << '\n';
    }
}
