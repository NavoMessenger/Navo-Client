#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

// Nearest-neighbor NV12 -> packed I420, retaining the capture path's existing
// sampling. Reuses one output allocation instead of allocating U and V every
// frame. Validate row padding and byte length before accessing camera memory.
inline bool ConvertNv12ToI420(const uint8_t* source, size_t source_length,
                             int width, int height, int stride,
                             int output_width, int output_height,
                             std::vector<uint8_t>* output) {
  if (!source || !output || width <= 0 || height <= 0 ||
      output_width <= 0 || output_height <= 0 || stride < width ||
      width > 16384 || height > 16384 || output_width > 16384 ||
      output_height > 16384 || ((width | height | output_width | output_height) & 1)) {
    return false;
  }
  const size_t required = static_cast<size_t>(stride) *
                          (static_cast<size_t>(height) + height / 2);
  if (source_length < required) return false;
  const size_t y_length = static_cast<size_t>(output_width) * output_height;
  output->resize(y_length + y_length / 2);
  auto* y = output->data();
  auto* u = y + y_length;
  auto* v = u + y_length / 4;
  const auto* uv = source + static_cast<size_t>(stride) * height;
  for (int row = 0; row < output_height; ++row) {
    const auto* input = source + static_cast<size_t>(row * height / output_height) * stride;
    for (int col = 0; col < output_width; ++col) {
      y[static_cast<size_t>(row) * output_width + col] = input[col * width / output_width];
    }
  }
  for (int row = 0; row < output_height / 2; ++row) {
    const auto* input = uv + static_cast<size_t>(row * (height / 2) / (output_height / 2)) * stride;
    for (int col = 0; col < output_width / 2; ++col) {
      const int input_col = col * (width / 2) / (output_width / 2);
      const size_t target = static_cast<size_t>(row) * (output_width / 2) + col;
      u[target] = input[input_col * 2];
      v[target] = input[input_col * 2 + 1];
    }
  }
  return true;
}
