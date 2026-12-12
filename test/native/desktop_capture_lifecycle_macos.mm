// Run on a Mac already authorized for camera/screen recording. Never requests
// permission, starts a call, sends data, or saves captured frames.
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import "../../macos/Runner/DesktopCameraCapture.h"
#import "../../macos/Runner/DesktopScreenCapture.h"
#include <atomic>
#include <cstdio>
#include <memory>

static bool waitFor(bool (^ready)(void)) {
  NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:12];
  while (!ready() && deadline.timeIntervalSinceNow > 0) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  }
  return ready();
}

int main() {
  @autoreleasepool {
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo] == AVAuthorizationStatusAuthorized) {
      for (int session = 0; session < 10; ++session) {
        auto frames = std::make_shared<std::atomic<int>>(0);
        DesktopCameraCapture* camera = [[DesktopCameraCapture alloc] init];
        camera.onFrame = ^(NSData*, int, int, int, int64_t) { frames->fetch_add(1); };
        [camera startFront:YES];
        if (!waitFor(^{ return frames->load() >= 3; })) return 1;
        auto stopped = std::make_shared<std::atomic<bool>>(false);
        [camera stopWithCompletion:^{ stopped->store(true); }];
        if (!waitFor(^{ return stopped->load(); })) return 1;
        camera.onFrame = nil;
        std::printf("PASS: macOS camera start/release %d\n", session + 1);
      }
    } else std::puts("SKIP: camera permission not already granted");

    if (CGPreflightScreenCaptureAccess()) {
      __block NSArray<DesktopScreenSource*>* sources = nil;
      [DesktopScreenCapture listSourcesWithCompletion:^(NSArray<DesktopScreenSource*>* found, NSError*) { sources = found; }];
      if (!waitFor(^{ return sources != nil; }) || sources.count == 0) return 1;
      for (int session = 0; session < 10; ++session) {
        auto frames = std::make_shared<std::atomic<int>>(0);
        DesktopScreenCapture* screen = [[DesktopScreenCapture alloc] init];
        screen.onFrame = ^(NSData*, int, int, int, int64_t) { frames->fetch_add(1); };
        __block BOOL started = NO;
        __block NSError* failure = nil;
        [screen startWithSourceId:sources.firstObject.sourceId completion:^(NSError* error) { failure = error; started = YES; }];
        if (!waitFor(^{ return static_cast<bool>(started); }) || failure || !waitFor(^{ return frames->load() >= 3; })) return 1;
        auto stopped = std::make_shared<std::atomic<bool>>(false);
        [screen stopWithCompletion:^{ stopped->store(true); }];
        if (!waitFor(^{ return stopped->load(); })) return 1;
        screen.onFrame = nil;
        std::printf("PASS: macOS screen start/release %d\n", session + 1);
      }
    } else std::puts("SKIP: screen permission not already granted");
  }
}
