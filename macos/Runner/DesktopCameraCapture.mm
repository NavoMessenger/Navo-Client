#import "DesktopCameraCapture.h"

#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>

#include <atomic>
#include <vector>

@interface DesktopCameraCapture () <AVCaptureVideoDataOutputSampleBufferDelegate>
@end

@implementation DesktopCameraCapture {
  AVCaptureSession* _session;
  AVCaptureDeviceInput* _input;
  AVCaptureVideoDataOutput* _output;
  dispatch_queue_t _queue;
  std::atomic<bool> _front;
  std::atomic<uint64_t> _generation;
  // Target even dimensions for ntgcalls encoder stability (landscape webcam).
  int _targetW;
  int _targetH;
}

- (instancetype)init {
  self = [super init];
  if (!self) return nil;
  _queue = dispatch_queue_create("im.navo.app.camera", DISPATCH_QUEUE_SERIAL);
  _front.store(true);
  _generation.store(0);
  _targetW = 1280;
  _targetH = 720;
  return self;
}

- (BOOL)isFront {
  return _front.load();
}

- (void)stopSessionOnCaptureQueue {
  [_output setSampleBufferDelegate:nil queue:nil];
  if (_session) {
    [_session stopRunning];
    _session = nil;
  }
  _input = nil;
  _output = nil;
}

- (void)stop {
  [self stopWithCompletion:^{}];
}

- (void)stopWithCompletion:(dispatch_block_t)completion {
  // AVCaptureSession stopRunning is synchronously blocking.  Never execute it
  // on Flutter's main thread; generation checks also make rapid stop/start
  // sequences collapse to the latest requested state.
  const uint64_t generation = _generation.fetch_add(1) + 1;
  dispatch_async(_queue, ^{
    if (self->_generation.load() == generation) [self stopSessionOnCaptureQueue];
    completion();
  });
}

+ (NSArray<NSDictionary*>*)availableDevices {
  NSMutableArray* result = [NSMutableArray array];
  for (AVCaptureDevice* device in [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo]) {
    [result addObject:@{@"id":device.uniqueID, @"name":device.localizedName}];
  }
  return result;
}
- (AVCaptureDevice*)devicePreferringFront:(BOOL)front {
  if (self.preferredDeviceId.length) {
    for (AVCaptureDevice* device in [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo]) {
      if ([device.uniqueID isEqualToString:self.preferredDeviceId]) return device;
    }
    return nil;
  }
  NSArray<AVCaptureDevice*>* devices = nil;
  if (@available(macOS 10.15, *)) {
    NSMutableArray* types = [NSMutableArray arrayWithObject:AVCaptureDeviceTypeBuiltInWideAngleCamera];
    if (@available(macOS 14.0, *)) {
      [types addObject:AVCaptureDeviceTypeExternal];
    }
    AVCaptureDeviceDiscoverySession* discovery = [AVCaptureDeviceDiscoverySession
        discoverySessionWithDeviceTypes:types
                              mediaType:AVMediaTypeVideo
                               position:AVCaptureDevicePositionUnspecified];
    devices = discovery.devices;
  }
  if (devices.count == 0) {
    devices = [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo];
  }
  AVCaptureDevice* fallback = nil;
  for (AVCaptureDevice* d in devices) {
    if (!fallback) fallback = d;
    const BOOL isFront = d.position == AVCaptureDevicePositionFront;
    // Continuity / desk cameras often report Unspecified — treat as "rear".
    if (front && isFront) return d;
    if (!front && !isFront) return d;
  }
  return fallback ?: [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
}

- (void)startFront:(BOOL)front {
  _front.store(front);
  const uint64_t generation = _generation.fetch_add(1) + 1;
  dispatch_async(_queue, ^{
    if (self->_generation.load() != generation) return;
    [self stopSessionOnCaptureQueue];

    AVCaptureDevice* device = [self devicePreferringFront:front];
    if (!device || self->_generation.load() != generation) return;
    NSError* error = nil;
    AVCaptureDeviceInput* input =
        [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
    if (!input || self->_generation.load() != generation) return;

    AVCaptureSession* session = [[AVCaptureSession alloc] init];
    if ([session canSetSessionPreset:AVCaptureSessionPreset1280x720]) {
      session.sessionPreset = AVCaptureSessionPreset1280x720;
    }
    AVCaptureVideoDataOutput* output = [[AVCaptureVideoDataOutput alloc] init];
    output.alwaysDiscardsLateVideoFrames = YES;
    output.videoSettings = @{
      (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
    };
    [output setSampleBufferDelegate:self queue:self->_queue];
    [session beginConfiguration];
    if ([session canAddInput:input]) [session addInput:input];
    if ([session canAddOutput:output]) [session addOutput:output];
    [session commitConfiguration];
    if (self->_generation.load() != generation) return;
    self->_session = session;
    self->_input = input;
    self->_output = output;
    [session startRunning];
  });
}

- (void)switchCamera {
  [self startFront:!_front.load()];
}

- (void)captureOutput:(AVCaptureOutput*)output
    didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
           fromConnection:(AVCaptureConnection*)connection {
  if (output != _output || !_session.isRunning) return;
  DesktopCameraFrameHandler handler = self.onFrame;
  if (!handler) return;
  CVImageBufferRef image = CMSampleBufferGetImageBuffer(sampleBuffer);
  if (!image) return;

  CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
  const size_t width = CVPixelBufferGetWidth(image);
  const size_t height = CVPixelBufferGetHeight(image);
  if (width < 2 || height < 2) {
    CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
    return;
  }

  // Center-crop / scale to even target size by nearest-neighbor subsample of
  // the NV12 planes into tightly-packed I420.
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

    // Y plane
    for (int row = 0; row < th; ++row) {
      const size_t srcRow = row * height / th;
      for (int col = 0; col < tw; ++col) {
        const size_t srcCol = col * width / tw;
        i420.push_back(ySrc[srcRow * yStride + srcCol]);
      }
    }
    // U then V from interleaved UV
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
  handler(data, tw, th, 0, tsMs > 0 ? tsMs : (int64_t)([[NSDate date] timeIntervalSince1970] * 1000));
}

@end
