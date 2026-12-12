#import "DesktopScreenCapture.h"

#import <AppKit/AppKit.h>
#import <os/log.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>

#include <cstdlib>
#include <atomic>
#include <vector>

@implementation DesktopScreenSource
@end

@interface DesktopScreenCapture () <SCStreamDelegate, SCStreamOutput>
@end

@implementation DesktopScreenCapture {
  SCStream* _stream;
  dispatch_queue_t _queue;
  int _targetW;
  int _targetH;
  std::atomic<bool> _running;
  std::atomic<uintptr_t> _streamIdentity;
  uint64_t _generation;
}

- (instancetype)init {
  self = [super init];
  if (!self) return nil;
  _queue = dispatch_queue_create("im.navo.app.screen", DISPATCH_QUEUE_SERIAL);
  _targetW = 1280;
  _targetH = 720;
  _running.store(false);
  _streamIdentity.store(0);
  return self;
}

- (BOOL)isRunning {
  return _running;
}

- (void)stop {
  [self stopWithCompletion:^{}];
}

- (void)stopWithCompletion:(dispatch_block_t)completion {
  ++_generation;
  SCStream* stream = _stream;
  _streamIdentity.store(0);
  _stream = nil;
  _running = NO;
  if (!stream) { completion(); return; }
  [stream stopCaptureWithCompletionHandler:^(NSError* _Nullable error) {
    if (error) {
      NSLog(@"DesktopScreenCapture: stop error %@", error);
    }
    // A stopped stream may still have sample callbacks queued. The release
    // barrier includes that queue so a new call cannot overlap old frames.
    dispatch_async(self->_queue, completion);
  }];
}

+ (void)listSourcesWithCompletion:(void (^)(NSArray<DesktopScreenSource*>*,
                                            NSError* _Nullable))completion {
  [self listSourcesWithRetries:1 completion:completion];
}

+ (void)listSourcesWithRetries:(int)retries
                   completion:(void (^)(NSArray<DesktopScreenSource*>*, NSError* _Nullable))completion {
  if (@available(macOS 12.3, *)) {
    [SCShareableContent
        getShareableContentWithCompletionHandler:^(SCShareableContent* content,
                                                   NSError* error) {
          if (error || !content || content.displays.count == 0) {
            os_log_error(OS_LOG_DEFAULT, "Screen source enumeration failed domain=%{public}s code=%ld displays=%lu retries=%d",
                error.domain.UTF8String ?: "none", (long)error.code,
                (unsigned long)content.displays.count, retries);
            if (retries > 0) {
              dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC),
                  dispatch_get_main_queue(), ^{
                    [self listSourcesWithRetries:retries - 1 completion:completion];
                  });
              return;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
              completion(@[], error ?: [NSError errorWithDomain:@"DesktopScreenCapture"
                                                           code:1
                                                       userInfo:@{
                                                         NSLocalizedDescriptionKey :
                                                             @"Screen capture service unavailable. Quit and reopen Navo after allowing Screen Recording in System Settings."
                                                       }]);
            });
            return;
          }
          NSMutableArray<DesktopScreenSource*>* out = [NSMutableArray array];
          for (SCDisplay* display in content.displays) {
            DesktopScreenSource* s = [[DesktopScreenSource alloc] init];
            s.sourceId = [NSString stringWithFormat:@"d:%u", display.displayID];
            s.name = content.displays.count == 1 ? @"Screen" :
                [NSString stringWithFormat:@"Screen %lu", (unsigned long)(out.count + 1)];
            s.isDisplay = YES;
            [out addObject:s];
          }
          for (SCWindow* window in content.windows) {
            if (window.frame.size.width < 64 || window.frame.size.height < 64) continue;
            if (!window.onScreen || window.windowLayer != 0) continue;
            NSString* title = window.title;
            if (title.length == 0) {
              title = window.owningApplication.applicationName ?: @"Window";
            } else if (window.owningApplication.applicationName.length > 0) {
              title = [NSString stringWithFormat:@"%@ — %@",
                                                 window.owningApplication.applicationName, title];
            }
            DesktopScreenSource* s = [[DesktopScreenSource alloc] init];
            s.sourceId = [NSString stringWithFormat:@"w:%llu", (unsigned long long)window.windowID];
            s.name = title;
            s.isDisplay = NO;
            [out addObject:s];
          }
          dispatch_async(dispatch_get_main_queue(), ^{
            completion(out, nil);
          });
        }];
  } else {
    dispatch_async(dispatch_get_main_queue(), ^{
      completion(@[], [NSError errorWithDomain:@"DesktopScreenCapture"
                                          code:2
                                      userInfo:@{
                                        NSLocalizedDescriptionKey :
                                            @"ScreenCaptureKit requires macOS 12.3+"
                                      }]);
    });
  }
}

+ (void)previewSourceId:(NSString*)sourceId width:(int)width
             completion:(void (^)(NSData*, NSError*))completion {
  void (^finish)(CGImageRef, NSError*) = ^(CGImageRef image, NSError* error) {
    NSData* png = nil;
    if (image) {
      NSBitmapImageRep* bitmap = [[NSBitmapImageRep alloc] initWithCGImage:image];
      png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    }
    dispatch_async(dispatch_get_main_queue(), ^{ completion(png, error); });
  };
  if (@available(macOS 14.0, *)) {
    [SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent* content, NSError* error) {
      if (error || !content) { finish(nil, error); return; }
      SCContentFilter* filter = nil;
      CGSize size = CGSizeZero;
      if ([sourceId hasPrefix:@"d:"]) {
        CGDirectDisplayID id = (CGDirectDisplayID)[[sourceId substringFromIndex:2] longLongValue];
        for (SCDisplay* display in content.displays) if (display.displayID == id) {
          filter = [[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]];
          size = CGSizeMake(display.width, display.height); break;
        }
      } else if ([sourceId hasPrefix:@"w:"]) {
        CGWindowID id = (CGWindowID)[[sourceId substringFromIndex:2] longLongValue];
        for (SCWindow* window in content.windows) if (window.windowID == id) {
          filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:window];
          size = window.frame.size; break;
        }
      }
      if (!filter || size.width <= 0 || size.height <= 0) { finish(nil, nil); return; }
      SCStreamConfiguration* config = [[SCStreamConfiguration alloc] init];
      const double scale = (double)MAX(160, MIN(width, 1280)) / MAX(size.width, size.height);
      config.width = MAX(1, (NSInteger)(size.width * scale));
      config.height = MAX(1, (NSInteger)(size.height * scale));
      config.showsCursor = NO;
      [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:finish];
    }];
  } else {
    // macOS 12.3/13 retain the picker and capture support; use bounded
    // CoreGraphics snapshots where SCScreenshotManager is not available.
    CGImageRef image = nil;
    if ([sourceId hasPrefix:@"d:"]) image = CGDisplayCreateImage((CGDirectDisplayID)[[sourceId substringFromIndex:2] longLongValue]);
    else if ([sourceId hasPrefix:@"w:"]) image = CGWindowListCreateImage(CGRectNull, kCGWindowListOptionIncludingWindow,
        (CGWindowID)[[sourceId substringFromIndex:2] longLongValue], kCGWindowImageBoundsIgnoreFraming);
    if (image) {
      NSImage* original = [[NSImage alloc] initWithCGImage:image size:NSZeroSize];
      NSSize size = original.size;
      NSImage* scaled = [[NSImage alloc] initWithSize:NSMakeSize(MAX(160, MIN(width, 1280)), MAX(1, MAX(160, MIN(width, 1280)) * size.height / MAX(1, size.width)))];
      [scaled lockFocus]; [original drawInRect:NSMakeRect(0, 0, scaled.size.width, scaled.size.height)]; [scaled unlockFocus];
      finish([scaled CGImageForProposedRect:NULL context:nil hints:nil], nil);
      CGImageRelease(image);
    } else finish(nil, nil);
  }
}

- (void)startWithSourceId:(NSString*)sourceId
               completion:(void (^)(NSError* _Nullable))completion {
  [self stop];
  const uint64_t generation = _generation;
  if (@available(macOS 12.3, *)) {
    [SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent* content, NSError* error) {
      dispatch_async(dispatch_get_main_queue(), ^{
        if (generation != self->_generation) {
          completion([NSError errorWithDomain:@"DesktopScreenCapture" code:8
            userInfo:@{NSLocalizedDescriptionKey: @"Screen capture cancelled"}]); return;
        }
        if (error || !content) {
          completion(error ?: [NSError errorWithDomain:@"DesktopScreenCapture" code:1
            userInfo:@{NSLocalizedDescriptionKey: @"Screen capture permission denied"}]); return;
        }
        [self beginStreamWithContent:content sourceId:sourceId generation:generation completion:completion];
      });
    }];
  } else {
    completion([NSError errorWithDomain:@"DesktopScreenCapture" code:2
      userInfo:@{NSLocalizedDescriptionKey: @"ScreenCaptureKit requires macOS 12.3+"}]);
  }
}

- (void)beginStreamWithContent:(SCShareableContent*)content
                     sourceId:(NSString*)sourceId
                   generation:(uint64_t)generation
                   completion:(void (^)(NSError* _Nullable))completion API_AVAILABLE(macos(12.3)) {
  NSError* error = nil;
  SCContentFilter* filter = nil;
  if ([sourceId hasPrefix:@"d:"]) {
    CGDirectDisplayID displayId = (CGDirectDisplayID)strtoul(sourceId.UTF8String + 2, nullptr, 10);
    SCDisplay* match = nil;
    for (SCDisplay* d in content.displays) {
      if (d.displayID == displayId) {
        match = d;
        break;
      }
    }
    if (!match) {
      {
        error = [NSError errorWithDomain:@"DesktopScreenCapture"
                                     code:4
                                 userInfo:@{NSLocalizedDescriptionKey : @"Display not found"}];
      }
      completion(error); return;
    }
    filter = [[SCContentFilter alloc] initWithDisplay:match excludingWindows:@[]];
  } else if ([sourceId hasPrefix:@"w:"]) {
    CGWindowID windowId = (CGWindowID)strtoull(sourceId.UTF8String + 2, nullptr, 10);
    SCWindow* match = nil;
    for (SCWindow* w in content.windows) {
      if (w.windowID == windowId) {
        match = w;
        break;
      }
    }
    if (!match) {
      {
        error = [NSError errorWithDomain:@"DesktopScreenCapture"
                                     code:5
                                 userInfo:@{NSLocalizedDescriptionKey : @"Window not found"}];
      }
      completion(error); return;
    }
    filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:match];
  } else {
    {
      error = [NSError errorWithDomain:@"DesktopScreenCapture"
                                   code:6
                               userInfo:@{NSLocalizedDescriptionKey : @"Invalid source id"}];
    }
    completion(error); return;
  }

  SCStreamConfiguration* config = [[SCStreamConfiguration alloc] init];
  config.width = _targetW;
  config.height = _targetH;
  config.minimumFrameInterval = CMTimeMake(1, 30);
  config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
  config.showsCursor = YES;
  config.queueDepth = 3;

  SCStream* stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:self];
  NSError* addErr = nil;
  if (![stream addStreamOutput:self
                          type:SCStreamOutputTypeScreen
            sampleHandlerQueue:_queue
                         error:&addErr]) {
    error = addErr;
    completion(error); return;
  }

  _stream = stream;
  _streamIdentity.store(reinterpret_cast<uintptr_t>((__bridge void*)stream));
  _running = NO;
  // Do not wait on a semaphore from a ScreenCaptureKit completion queue.
  // Its start callback may need that queue; waiting can cause false timeouts.
  // A main-queue timer keeps a stalled start bounded without blocking callbacks.
  __block BOOL completed = NO;
  void (^finish)(NSError*) = ^(NSError* startError) {
    if (completed) return;
    completed = YES;
    BOOL current = generation == self->_generation && self->_stream == stream;
    if (!current || startError) {
      if (startError) os_log_error(OS_LOG_DEFAULT, "Group screen capture failed domain=%{public}s code=%ld",
          startError.domain.UTF8String, (long)startError.code);
      [stream stopCaptureWithCompletionHandler:^(__unused NSError* stopError) {}];
      if (current) { self->_streamIdentity.store(0); self->_stream = nil; self->_running = NO; }
      completion(startError ?: [NSError errorWithDomain:@"DesktopScreenCapture" code:8
        userInfo:@{NSLocalizedDescriptionKey: @"Screen capture cancelled"}]);
      return;
    }
    self->_running = YES;
    completion(nil);
  };
  [stream startCaptureWithCompletionHandler:^(NSError* startError) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (completed) {
        // If start completed after timeout/cancellation, balance it with stop.
        if (generation != self->_generation || self->_stream != stream)
          [stream stopCaptureWithCompletionHandler:^(__unused NSError* stopError) {}];
        return;
      }
      finish(startError);
    });
  }];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (!completed) finish([NSError errorWithDomain:@"DesktopScreenCapture" code:7
      userInfo:@{NSLocalizedDescriptionKey: @"Screen capture start timed out"}]);
  });
}

- (void)stream:(SCStream*)stream
    didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
                   ofType:(SCStreamOutputType)type {
  if (type != SCStreamOutputTypeScreen) return;
  DesktopScreenFrameHandler handler = self.onFrame;
  if (!handler || !_running || reinterpret_cast<uintptr_t>((__bridge void*)stream) != _streamIdentity.load()) return;
  CVImageBufferRef image = CMSampleBufferGetImageBuffer(sampleBuffer);
  if (!image) return;

  CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
  const size_t width = CVPixelBufferGetWidth(image);
  const size_t height = CVPixelBufferGetHeight(image);
  if (width < 2 || height < 2) {
    CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
    return;
  }

  const int tw = _targetW;
  const int th = _targetH;
  std::vector<uint8_t> i420;
  i420.reserve(static_cast<size_t>(tw) * th * 3 / 2);

  const OSType fmt = CVPixelBufferGetPixelFormatType(image);
  if (fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
      fmt == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
    const uint8_t* ySrc = static_cast<const uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(image, 0));
    const uint8_t* uvSrc = static_cast<const uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(image, 1));
    const size_t yStride = CVPixelBufferGetBytesPerRowOfPlane(image, 0);
    const size_t uvStride = CVPixelBufferGetBytesPerRowOfPlane(image, 1);
    for (int row = 0; row < th; ++row) {
      const size_t srcRow = row * height / th;
      for (int col = 0; col < tw; ++col) {
        const size_t srcCol = col * width / tw;
        i420.push_back(ySrc[srcRow * yStride + srcCol]);
      }
    }
    std::vector<uint8_t> uPlane(static_cast<size_t>(tw / 2) * (th / 2));
    std::vector<uint8_t> vPlane(static_cast<size_t>(tw / 2) * (th / 2));
    for (int row = 0; row < th / 2; ++row) {
      const size_t srcRow = row * (height / 2) / (th / 2);
      for (int col = 0; col < tw / 2; ++col) {
        const size_t srcCol = col * (width / 2) / (tw / 2);
        const uint8_t* p = uvSrc + srcRow * uvStride + srcCol * 2;
        uPlane[row * (tw / 2) + col] = p[0];
        vPlane[row * (tw / 2) + col] = p[1];
      }
    }
    i420.insert(i420.end(), uPlane.begin(), uPlane.end());
    i420.insert(i420.end(), vPlane.begin(), vPlane.end());
  } else {
    CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
    return;
  }
  CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);

  CMTime pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer);
  const int64_t tsMs = (int64_t)(CMTimeGetSeconds(pts) * 1000.0);
  NSData* data = [NSData dataWithBytes:i420.data() length:i420.size()];
  handler(data, tw, th, 0,
          tsMs > 0 ? tsMs : (int64_t)([[NSDate date] timeIntervalSince1970] * 1000));
}

- (void)stream:(SCStream*)stream didStopWithError:(NSError*)error {
  if (reinterpret_cast<uintptr_t>((__bridge void*)stream) != _streamIdentity.load()) return;
  _running = NO;
  if (error) {
    NSLog(@"DesktopScreenCapture: stream stopped with error %@", error);
  }
}

@end
