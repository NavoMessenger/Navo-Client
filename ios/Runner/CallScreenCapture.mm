#import "CallScreenCapture.h"
#import <TargetConditionals.h>

#if !TARGET_OS_SIMULATOR && (__has_include("ntgcalls/ntgcalls.h") || __has_include("ntgcalls/include/ntgcalls.h"))
#import <ReplayKit/ReplayKit.h>
#import <UIKit/UIKit.h>
#include <algorithm>
#include <atomic>
#include <cstring>

// libyuv is bundled in the iOS WebRTC archive linked by ntgcalls. Its C entry
// points remain usable with downloaded binaries that omit the C++ headers.
extern "C" int NV12ToI420Rotate(const uint8_t*, int, const uint8_t*, int,
                                uint8_t*, int, uint8_t*, int, uint8_t*, int, int, int, int);
extern "C" int I420Scale(const uint8_t*, int, const uint8_t*, int, const uint8_t*, int,
                         int, int, uint8_t*, int, uint8_t*, int, uint8_t*, int, int, int, int);

namespace {
// Preserve all four edges, including when the user rotates during a call.
// Match the encoder's fixed portrait canvas with chroma-aligned padding.
NSData* ScreenFrame(CMSampleBufferRef sample) {
  CVPixelBufferRef image = CMSampleBufferGetImageBuffer(sample);
  if (!image || CVPixelBufferGetPlaneCount(image) != 2) return nil;
  const auto fmt = CVPixelBufferGetPixelFormatType(image);
  if (fmt != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
      fmt != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) return nil;
  const int w = (int)CVPixelBufferGetWidth(image) & ~1;
  const int h = (int)CVPixelBufferGetHeight(image) & ~1;
  if (w < 2 || h < 2 || w > 8192 || h > 8192 || w * h > 16777216) return nil;
  NSNumber* orientation = (__bridge NSNumber*)CMGetAttachment(
      sample, (__bridge CFStringRef)RPVideoSampleOrientationKey, nullptr);
  int angle = 0;
  switch (orientation.intValue) {
    case kCGImagePropertyOrientationRight: angle = 90; break;
    case kCGImagePropertyOrientationLeft: angle = 270; break;
    case kCGImagePropertyOrientationDown: angle = 180; break;
  }
  const int sw = angle % 180 ? h : w, sh = angle % 180 ? w : h;
  const int n = sw * sh;
  NSMutableData* tmp = [NSMutableData dataWithLength:n * 3 / 2];
  auto* y = static_cast<uint8_t*>(tmp.mutableBytes);
  auto* u = y + n;
  auto* v = u + n / 4;
  if (CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return nil;
  const int rc = NV12ToI420Rotate(
      static_cast<const uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(image, 0)),
      (int)CVPixelBufferGetBytesPerRowOfPlane(image, 0),
      static_cast<const uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(image, 1)),
      (int)CVPixelBufferGetBytesPerRowOfPlane(image, 1),
      y, sw, u, sw / 2, v, sw / 2, w, h, angle);
  CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
  if (rc != 0) return nil;
  constexpr int width = 720, height = 1280, size = width * height;
  const double factor = std::min((double)width / sw, (double)height / sh);
  const int dw = (int)(sw * factor) & ~1, dh = (int)(sh * factor) & ~1;
  const int x = (width - dw) / 2 & ~1, top = (height - dh) / 2 & ~1;
  const int uvOffset = top / 2 * (width / 2) + x / 2;
  NSMutableData* result = [NSMutableData dataWithLength:size * 3 / 2];
  auto* output = static_cast<uint8_t*>(result.mutableBytes);
  memset(output, 16, size);
  memset(output + size, 128, size / 2);
  if (I420Scale(y, sw, u, sw / 2, v, sw / 2, sw, sh,
                output + top * width + x, width,
                output + size + uvOffset, width / 2,
                output + size + size / 4 + uvOffset, width / 2,
                dw, dh, 2 /* bilinear */) != 0) return nil;
  return result;
}
}  // namespace

@interface CallScreenCapture () <RPScreenRecorderDelegate>
@end

// ReplayKit has a single global recorder. Keep ownership on the main queue
// until its asynchronous stop completes, even if the call has already ended.
static CallScreenCapture* owner;

@implementation CallScreenCapture {
  void (^_completion)(BOOL, NSString*);
  void (^_onFrame)(NSData*, int64_t);
  NSData* _latestFrame;
  int64_t _latestTimestamp;
  BOOL _starting;
  BOOL _stopping;
  std::atomic<bool> _closed;
  std::atomic<bool> _ready;
  std::atomic<int64_t> _lastFrame;
}

- (BOOL)ready { return _ready.load() && !_closed.load(); }

// ReplayKit can produce a single frame for a static screen. Keep only the
// latest one until the server accepts the presentation and a sender exists.
- (void)publish:(void (^)(NSData*, int64_t))handler {
  @synchronized(self) {
    if (_closed.load()) return;
    _onFrame = [handler copy];
    if (_latestFrame) _onFrame(_latestFrame, _latestTimestamp);
    _latestFrame = nil;
  }
}

- (void)discardFrames {
  @synchronized(self) {
    _onFrame = nil;
    _latestFrame = nil;
  }
}

- (void)prepare:(void (^)(BOOL, NSString*))completion {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self->_closed.load()) { completion(NO, nil); return; }
    RPScreenRecorder* recorder = RPScreenRecorder.sharedRecorder;
    if (owner || recorder.recording || !recorder.available ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
      completion(NO, @"Screen recording unavailable");
      return;
    }
    owner = self;
    self->_completion = [completion copy];
    self->_starting = YES;
    recorder.delegate = self;
    recorder.microphoneEnabled = NO;
    recorder.cameraEnabled = NO;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(background:)
        name:UIApplicationDidEnterBackgroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(background:)
        name:UIApplicationWillTerminateNotification object:nil];
    __weak CallScreenCapture* weakSelf = self;
    [recorder startCaptureWithHandler:^(CMSampleBufferRef sample, RPSampleBufferType type, NSError* error) {
      CallScreenCapture* capture = weakSelf;
      if (!capture || capture->_closed.load()) return;
      if (error) { [capture interrupt:error.localizedDescription]; return; }
      // Never route the app's incoming call audio back to its participants.
      if (type != RPSampleBufferTypeVideo || !sample || !CMSampleBufferDataIsReady(sample)) return;
      const int64_t now = (int64_t)(NSProcessInfo.processInfo.systemUptime * 1000);
      if (now - capture->_lastFrame.load() < 66) return;
      capture->_lastFrame.store(now);
      @autoreleasepool {
        NSData* frame = ScreenFrame(sample);
        if (!frame) { [capture interrupt:@"Invalid ReplayKit frame"]; return; }
        @synchronized(capture) {
          if (capture->_closed.load()) return;
          if (capture->_onFrame) {
            capture->_onFrame(frame, now);
          } else {
            capture->_latestFrame = frame;
            capture->_latestTimestamp = now;
          }
        }
        if (!capture->_ready.exchange(true)) {
          dispatch_async(dispatch_get_main_queue(), ^{ [capture finishIfReady]; });
        }
      }
    } completionHandler:^(NSError* error) {
      dispatch_async(dispatch_get_main_queue(), ^{
        self->_starting = NO;
        if (error || self->_closed.load()) {
          [self finish:error && error.code != RPRecordingErrorUserDeclined ? error.localizedDescription : nil];
          return;
        }
        [self finishIfReady];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
          if (self->_completion) [self finish:@"No ReplayKit frames"];
        });
      });
    }];
  });
}

- (void)finishIfReady {
  if (_starting || !_completion || !self.ready) return;
  auto callback = _completion;
  _completion = nil;
  callback(YES, nil);
}

- (void)background:(NSNotification*)notification { [self interrupt:nil]; }
- (void)sendFailed { [self interrupt:@"Screen frame send failed"]; }

- (void)screenRecorder:(RPScreenRecorder*)recorder
    didStopRecordingWithPreviewViewController:(RPPreviewViewController*)preview
    error:(NSError*)error {
  [self interrupt:error.localizedDescription];
}

- (void)interrupt:(NSString*)reason {
  if (_closed.exchange(true)) return;
  [self discardFrames];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!self->_completion && self.onInterrupted) self.onInterrupted();
    [self finish:reason];
  });
}

- (void)stop {
  _closed.store(true);
  [self discardFrames];
  self.onInterrupted = nil;
  dispatch_async(dispatch_get_main_queue(), ^{ [self finish:nil]; });
}

- (void)finish:(NSString*)reason {
  if (owner != self || _stopping) return;
  _closed.store(true);
  [self discardFrames];
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  if (_completion) {
    auto callback = _completion;
    _completion = nil;
    callback(NO, reason);
  }
  // A late permission grant must stop this recorder, never a successor.
  if (_starting) return;
  _stopping = YES;
  RPScreenRecorder* recorder = RPScreenRecorder.sharedRecorder;
  recorder.delegate = nil;
  if (!recorder.recording) { owner = nil; return; }
  [recorder stopCaptureWithHandler:^(NSError* error) {
    dispatch_async(dispatch_get_main_queue(), ^{ if (owner == self) owner = nil; });
  }];
}
@end
#endif
