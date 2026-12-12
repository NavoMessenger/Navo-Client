#pragma once

#include <cstdint>
#include <string>
#include <utility>
#include <vector>

namespace navo {
struct RtcServerInput {
  uint64_t id = 0;
  std::string ipv4, ipv6, username, password;
  uint16_t port = 0;
  bool turn = false, stun = false, tcp = false;
  std::vector<uint8_t> peerTag;
};

// Build owning storage first, then publish pointers. Moving an SSO string
// after publishing data() invalidates the C ABI view even without a realloc
// of the C structs themselves. Keep this owner immutable and non-movable.
template <typename CServer>
class OwnedRtcServers {
 public:
  explicit OwnedRtcServers(std::vector<RtcServerInput> inputs)
      : inputs_(std::move(inputs)) {
    views_.reserve(inputs_.size());
    for (auto& input : inputs_) {
      CServer view{};
      view.id = input.id;
      view.ipv4 = input.ipv4.data();
      view.ipv6 = input.ipv6.data();
      view.username = input.username.data();
      view.password = input.password.data();
      view.port = input.port;
      view.turn = input.turn;
      view.stun = input.stun;
      view.tcp = input.tcp;
      view.peerTag = input.peerTag.empty() ? nullptr : input.peerTag.data();
      view.peerTagSize = static_cast<int>(input.peerTag.size());
      views_.push_back(view);
    }
  }
  OwnedRtcServers(const OwnedRtcServers&) = delete;
  OwnedRtcServers& operator=(const OwnedRtcServers&) = delete;
  OwnedRtcServers(OwnedRtcServers&&) = delete;
  OwnedRtcServers& operator=(OwnedRtcServers&&) = delete;
  CServer* data() { return views_.empty() ? nullptr : views_.data(); }
  int size() const { return static_cast<int>(views_.size()); }

 private:
  std::vector<RtcServerInput> inputs_;
  std::vector<CServer> views_;
};

class OwnedRtcVersions {
 public:
  explicit OwnedRtcVersions(std::vector<std::string> versions)
      : versions_(std::move(versions)) {
    for (auto& version : versions_) pointers_.push_back(version.data());
  }
  OwnedRtcVersions(const OwnedRtcVersions&) = delete;
  OwnedRtcVersions& operator=(const OwnedRtcVersions&) = delete;
  OwnedRtcVersions(OwnedRtcVersions&&) = delete;
  OwnedRtcVersions& operator=(OwnedRtcVersions&&) = delete;
  char** data() { return pointers_.empty() ? nullptr : pointers_.data(); }
  int size() const { return static_cast<int>(pointers_.size()); }
 private:
  std::vector<std::string> versions_;
  std::vector<char*> pointers_;
};
}  // namespace navo
