#include "../../windows/runner/call_video_frame_converter.h"

#include <array>
#include <cassert>
#include <cstdlib>

int main() {
  // Independently specified BT.601 limited-range color samples. Checking byte
  // positions as Flutter's RGBA consumer sees them catches the original B/R
  // swap; green and grayscale alone would incorrectly pass that regression.
  struct Color { uint8_t y, u, v; std::array<int, 3> rgb; };
  const Color colors[] = {
      {81, 90, 240, {255, 0, 0}},
      {41, 240, 110, {0, 0, 255}},
      {145, 54, 34, {0, 255, 0}},
      {16, 128, 128, {0, 0, 0}},
      {235, 128, 128, {255, 255, 255}},
      {128, 128, 128, {130, 130, 130}},
  };
  std::vector<uint8_t> output;
  for (const auto& color : colors) {
    const uint8_t i420[] = {color.y, color.y, color.y, color.y, color.u, color.v};
    assert(ConvertCallI420ToRgba(i420, sizeof(i420), 2, 2, &output));
    assert(output.size() == 16);
    for (size_t pixel = 0; pixel < 4; ++pixel) {
      for (size_t channel = 0; channel < 3; ++channel) {
        assert(std::abs(static_cast<int>(output[pixel * 4 + channel]) -
                        color.rgb[channel]) <= 1);
      }
      assert(output[pixel * 4 + 3] == 255);
    }
  }
  // Four separately colored 2x2 chroma blocks verify plane offsets and row
  // indexing in a non-square frame, rather than only constant-color frames.
  std::vector<uint8_t> blocks(8 * 2 + 4 * 2);
  for (int block = 0; block < 4; ++block) {
    for (int row = 0; row < 2; ++row) {
      blocks[row * 8 + block * 2] = colors[block].y;
      blocks[row * 8 + block * 2 + 1] = colors[block].y;
    }
    blocks[16 + block] = colors[block].u;
    blocks[20 + block] = colors[block].v;
  }
  assert(ConvertCallI420ToRgba(blocks.data(), blocks.size(), 8, 2, &output));
  for (int row = 0; row < 2; ++row) {
    for (int col = 0; col < 8; ++col) {
      for (int channel = 0; channel < 3; ++channel) {
        assert(std::abs(output[(row * 8 + col) * 4 + channel] -
                        colors[col / 2].rgb[channel]) <= 1);
      }
    }
  }
  const auto previous = output;
  assert(!ConvertCallI420ToRgba(blocks.data(), blocks.size() - 1, 8, 2, &output));
  assert(!ConvertCallI420ToRgba(nullptr, blocks.size(), 8, 2, &output));
  assert(!ConvertCallI420ToRgba(blocks.data(), blocks.size(), 7, 2, &output));
  assert(!ConvertCallI420ToRgba(blocks.data(), blocks.size(), 0, 2, &output));
  assert(!ConvertCallI420ToRgba(blocks.data(), blocks.size(), 20000, 2, &output));
  assert(!ConvertCallI420ToRgba(blocks.data(), blocks.size(), 8, 2, nullptr));
  assert(output == previous);
}
