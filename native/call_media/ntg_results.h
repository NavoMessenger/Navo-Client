#pragma once
// Include after the pinned ntgcalls 2.2.5 C header. copyAndReturn allocates
// arrays with new[]. On Windows the DLL links its own static runtime.
namespace navo {
struct NtgProtocol final : ntg_protocol_struct {
  NtgProtocol() : ntg_protocol_struct{} {}
  NtgProtocol(const NtgProtocol&) = delete;
  NtgProtocol& operator=(const NtgProtocol&) = delete;
  ~NtgProtocol() {
#ifdef _WIN32
    ntg_navo_release_protocol(this);
#else
    for (int i = 0; i < libraryVersionsSize; ++i) delete[] libraryVersions[i];
    delete[] libraryVersions;
#endif
  }
};

#ifdef _WIN32
struct NtgDevices final : ntg_media_devices_struct {
  NtgDevices() : ntg_media_devices_struct{} {}
  NtgDevices(const NtgDevices&) = delete;
  NtgDevices& operator=(const NtgDevices&) = delete;
  ~NtgDevices() { ntg_navo_release_devices(this); }
};
#endif

// The synchronous waiter and native callback retain this output independently.
// A timeout must not leave the callback writing through a pointer to the stack.
struct NtgOutput final {
  char* payload = nullptr;
  uint32_t source = 0;
  NtgOutput() = default;
  NtgOutput(const NtgOutput&) = delete;
  NtgOutput& operator=(const NtgOutput&) = delete;
  ~NtgOutput() {
#ifdef _WIN32
    if (payload) ntg_navo_release_payload(payload);
#else
    delete[] payload;
#endif
  }
};
}  // namespace navo
