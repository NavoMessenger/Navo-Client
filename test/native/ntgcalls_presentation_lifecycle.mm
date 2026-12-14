// Synthetic transport regression test against the actual packaged dylib.
// No Telegram session, network peer, camera, microphone or screen is used.
#import <Foundation/Foundation.h>
#include "ntgcalls.h"
#include "../../native/call_media/ntg_results.h"
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <mutex>
#include <vector>

struct Completion {
  std::mutex mutex;
  std::condition_variable condition;
  bool done = false;
  int code = 0;
  char* error = nullptr;
};
static int unchangedMuteResults = 0;

static void complete(void* context) {
  auto* result = static_cast<Completion*>(context);
  std::lock_guard lock(result->mutex);
  result->done = true;
  result->condition.notify_one();
}

static void call(const char* name, std::function<int(ntg_async_struct)> operation, bool booleanResult = false) {
  Completion result;
  const int immediate = operation({&result, &result.code, &result.error, complete});
  if (immediate != 0) {
    std::fprintf(stderr, "%s: immediate failure %d\n", name, immediate);
    std::exit(1);
  }
  std::unique_lock lock(result.mutex);
  if (!result.condition.wait_for(lock, std::chrono::seconds(10), [&] { return result.done; })) {
    std::fprintf(stderr, "%s: timed out\n", name);
    std::_Exit(2); // Async API still owns stack pointers; do not unwind.
  }
  const int code = result.code;
  const bool success = code == 0 || (booleanResult && code == 1);
  if (booleanResult && code == 1) ++unchangedMuteResults;
  if (!success) std::fprintf(stderr, "%s: %d %s\n", name, code, result.error ? result.error : "");
  std::free(result.error);
  if (!success) std::exit(1);
}

int main() {
  std::setbuf(stdout, nullptr);
  @autoreleasepool {
    const auto engine = ntg_init();
    if (!engine) return 1;
    std::vector<uint8_t> frame(1280 * 720 * 3 / 2, 128);
    ntg_frame_data_struct metadata{};
    metadata.absoluteCaptureTimestampMs = 1000;
    int frames = 0;
    for (int session = 0; session < 3; ++session) {
      const int64_t id = session + 1;
      navo::NtgProtocol protocol;
      if (ntg_get_protocol(&protocol) != 0 || protocol.libraryVersionsSize == 0) return 1;
      navo::NtgOutput join;
      call("create", [&](auto future) { return ntg_create(engine, id, &join.payload, future); });
      NSData* json = [[NSString stringWithUTF8String:join.payload] dataUsingEncoding:NSUTF8StringEncoding];
      NSMutableDictionary* transport = [[NSJSONSerialization JSONObjectWithData:json options:0 error:nullptr] mutableCopy];
      transport[@"candidates"] = @[];
      NSDictionary* response = @{
        @"transport": transport,
        @"audio": @{@"payload-types": @[@{@"id": @111, @"name": @"opus", @"clockrate": @48000, @"channels": @2}], @"rtp-hdrexts": @[]},
        @"video": @{@"payload-types": @[@{@"id": @100, @"name": @"VP8", @"clockrate": @90000}], @"rtp-hdrexts": @[]}
      };
      NSString* remote = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:response options:0 error:nullptr] encoding:NSUTF8StringEncoding];
      call("connect main", [&](auto future) { return ntg_connect(engine, id, (char*)remote.UTF8String, false, future); });
      ntg_audio_description_struct audio{NTG_EXTERNAL, (char*)"", 48000, 1, true};
      ntg_video_description_struct video{NTG_EXTERNAL, (char*)"", 1280, 720, 30, false};
      ntg_media_description_struct capture{&audio, nullptr, &video, &video};
      call("configure", [&](auto future) { return ntg_set_stream_sources(engine, id, NTG_STREAM_CAPTURE, capture, future); });
      for (int n = 0; n < 10; ++n) {
        call("mute", [&](auto f) { return ntg_mute(engine, id, f); }, true);
        call("repeat mute", [&](auto f) { return ntg_mute(engine, id, f); }, true);
        call("unmute", [&](auto f) { return ntg_unmute(engine, id, f); }, true);
        call("repeat unmute", [&](auto f) { return ntg_unmute(engine, id, f); }, true);
      }
      auto send = [&](ntg_stream_device_enum device) {
        metadata.absoluteCaptureTimestampMs += 33;
        call("send frame", [&](auto future) { return ntg_send_external_frame(engine, id, device, frame.data(), (int)frame.size(), metadata, future); });
        ++frames;
      };
      for (int repeat = 0; repeat < 30; ++repeat) {
        navo::NtgOutput presentation;
        call("init presentation", [&](auto future) { return ntg_init_presentation(engine, id, &presentation.payload, future); });
        call("connect presentation", [&](auto future) { return ntg_connect(engine, id, (char*)remote.UTF8String, true, future); });
        for (int n = 0; n < 10; ++n) {
          send(NTG_STREAM_CAMERA);
          send(NTG_STREAM_SCREEN);
        }
        call("stop presentation", [&](auto future) { return ntg_stop_presentation(engine, id, future); });
        // A frame arriving after stop must not reach a freed presentation sink.
        send(NTG_STREAM_SCREEN);
        send(NTG_STREAM_CAMERA);
      }
      call("stop call", [&](auto future) { return ntg_stop(engine, id, future); });
      std::printf("session %d: 30 presentation cycles passed\n", session + 1);
    }
    ntg_destroy(engine);
    if (unchangedMuteResults < 60) return 1;
    std::printf("PASS: %d duplicate mute/unmute results correctly indicate unchanged state\n", unchangedMuteResults);
    std::printf("PASS: 90 presentation cycles, %d camera/screen frames, 3 call lifecycles\n", frames);
  }
}
