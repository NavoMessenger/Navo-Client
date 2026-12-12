#include "ntgcalls.h"
#include "../../native/call_media/owned_rtc_servers.h"

#include <cassert>
#include <cstring>
#include <iostream>
#include <type_traits>

int main() {
  static_assert(!std::is_move_constructible<navo::OwnedRtcServers<ntg_rtc_server_struct>>::value);
  static_assert(!std::is_copy_constructible<navo::OwnedRtcVersions>::value);
  for (int count : {0, 1, 2, 4, 16}) {
    for (int variant = 0; variant < 3; ++variant) {
      std::vector<navo::RtcServerInput> inputs;
      for (int i = 0; i < count; ++i) {
        navo::RtcServerInput s;
        s.id = (uint64_t(1) << 40) + i;
        s.ipv4 = "192.0.2." + std::to_string(i + 1);
        s.ipv6 = variant == 0 ? "" : "2001:db8:0:0:0:0:0:" + std::to_string(i + 1);
        s.username = variant == 0 ? "" : variant == 1 ? "user" : std::string(128, 'u');
        s.password = variant == 0 ? "" : variant == 1 ? "short" : std::string(128, 'p');
        s.port = 443 + i;
        s.turn = (i % 2) == 0;
        s.stun = (i % 2) != 0;
        s.tcp = variant == 2;
        if (variant != 0) s.peerTag = {0, uint8_t(i), 255, 4};
        inputs.push_back(std::move(s));
      }
      const auto expected = inputs;
      navo::OwnedRtcServers<ntg_rtc_server_struct> owned(std::move(inputs));
      std::vector<std::string> churn(1024, std::string(32, 'x'));
      assert(owned.size() == count);
      assert((owned.data() == nullptr) == (count == 0));
      for (int i = 0; i < count; ++i) {
        const auto& view = owned.data()[i];
        const auto& want = expected[i];
        assert(view.id == want.id && view.port == want.port);
        assert(std::string(view.ipv4) == want.ipv4 && std::string(view.ipv6) == want.ipv6);
        assert(std::string(view.username) == want.username && std::string(view.password) == want.password);
        assert(view.turn == want.turn && view.stun == want.stun && view.tcp == want.tcp);
        assert(view.peerTagSize == int(want.peerTag.size()));
        if (want.peerTag.empty()) assert(view.peerTag == nullptr);
        else assert(std::memcmp(view.peerTag, want.peerTag.data(), want.peerTag.size()) == 0);
      }
    }
  }
  for (const auto& values : std::vector<std::vector<std::string>>{{}, {"8.0.0"}, {"8.0.0", "9.0.0", std::string(80, 'v')}}) {
    navo::OwnedRtcVersions owned(values);
    assert(owned.size() == int(values.size()));
    for (int i = 0; i < owned.size(); ++i) assert(std::string(owned.data()[i]) == values[i]);
  }
  std::cout << "15 server matrices and 3 protocol arrays passed\n";
}
