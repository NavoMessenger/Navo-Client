#pragma once
#include <cstdint>
#include <vector>

// WebRTC screen IDs are EnumDisplayDevices indices; window IDs are HWNDs.
std::vector<uint8_t> GroupScreenPreview(int64_t source_id, bool display, int width);
