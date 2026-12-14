// Exercise the exact exported source-enumeration entry point used by Flutter.
// No account, call, transport, camera or microphone is started.
#include <ntgcalls.h>
#include "../../native/call_media/ntg_results.h"
#include <cstdio>

int main() {
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  for (int cycle = 0; cycle < 10; ++cycle) {
    navo::NtgDevices devices;
    const int result = ntg_get_media_devices(&devices);
    if (result != 0 || devices.sizeScreen == 0) {
      std::fprintf(stderr, "FAIL: enumeration %d, error=%d, sources=%d\n",
                   cycle + 1, result, devices.sizeScreen);
      return 1;
    }
    std::printf("PASS: packaged DLL source enumeration %d, %d sources\n",
                cycle + 1, devices.sizeScreen);
  }
}
