#include "../../windows/runner/nv12_i420_converter.h"
#include <cassert>

int main() {
  // 4x4 with two padding bytes per row; padding must not enter the image.
  const std::vector<uint8_t> input = {
    0,1,2,3,255,255, 4,5,6,7,255,255,
    8,9,10,11,255,255, 12,13,14,15,255,255,
    20,40,21,41,255,255, 22,42,23,43,255,255,
  };
  std::vector<uint8_t> output;
  assert(ConvertNv12ToI420(input.data(), input.size(), 4,4,6,4,4,&output));
  assert(output == std::vector<uint8_t>({0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,20,21,22,23,40,41,42,43}));
  auto* allocation = output.data();
  assert(ConvertNv12ToI420(input.data(), input.size(), 4,4,6,4,4,&output));
  assert(output.data() == allocation);
  assert(ConvertNv12ToI420(input.data(), input.size(), 4,4,6,2,2,&output));
  assert(output == std::vector<uint8_t>({0,2,8,10,20,40}));
  assert(!ConvertNv12ToI420(input.data(), 35, 4,4,6,4,4,&output));
  assert(!ConvertNv12ToI420(input.data(), input.size(), 4,4,3,4,4,&output));
  assert(!ConvertNv12ToI420(input.data(), input.size(), 3,4,6,4,4,&output));
  assert(!ConvertNv12ToI420(nullptr, input.size(), 4,4,6,4,4,&output));
}
