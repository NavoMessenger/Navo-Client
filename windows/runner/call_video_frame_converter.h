#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

// Flutter Windows PixelBufferTexture uploads bytes as GL_RGBA. Unlike macOS
// CVPixelBuffer textures, this API has no configurable BGRA pixel format.
// Keep BT.601 limited-range I420 conversion; emit bytes in R, G, B, A order.
inline bool ConvertCallI420ToRgba(const uint8_t* source, size_t source_length,
                                  int width, int height,
                                  std::vector<uint8_t>* output) {
  if (!source || !output || width <= 0 || height <= 0 ||
      width > 16384 || height > 16384 || ((width | height) & 1)) {
    return false;
  }
  const size_t y_length = static_cast<size_t>(width) * height;
  if (source_length < y_length + y_length / 2) return false;
  const auto* u_plane = source + y_length;
  const auto* v_plane = u_plane + y_length / 4;
  output->resize(y_length * 4);
  const auto clamp = [](int value) -> uint8_t {
    return static_cast<uint8_t>(value < 0 ? 0 : (value > 255 ? 255 : value));
  };
  for (int row = 0; row < height; ++row) {
    for (int col = 0; col < width; ++col) {
      const size_t pixel = static_cast<size_t>(row) * width + col;
      const size_t chroma = static_cast<size_t>(row / 2) * (width / 2) + col / 2;
      const int y = source[pixel] - 16;
      const int u = u_plane[chroma] - 128;
      const int v = v_plane[chroma] - 128;
      (*output)[pixel * 4] = clamp((298 * y + 409 * v + 128) >> 8);
      (*output)[pixel * 4 + 1] = clamp((298 * y - 100 * u - 208 * v + 128) >> 8);
      (*output)[pixel * 4 + 2] = clamp((298 * y + 516 * u + 128) >> 8);
      (*output)[pixel * 4 + 3] = 255;
    }
  }
  return true;
}
