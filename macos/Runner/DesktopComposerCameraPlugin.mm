#import "DesktopComposerCameraPlugin.h"

#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>

@interface DesktopComposerCameraPlugin () <AVCapturePhotoCaptureDelegate,
                                           AVCaptureFileOutputRecordingDelegate>
@property(nonatomic, strong) FlutterMethodChannel* channel;
@property(nonatomic, strong) dispatch_queue_t sessionQueue;
// All properties below are confined to sessionQueue.
@property(nonatomic, strong, nullable) AVCaptureSession* session;
@property(nonatomic, strong, nullable) AVCapturePhotoOutput* photoOutput;
@property(nonatomic, strong, nullable) AVCaptureMovieFileOutput* movieOutput;
@property(nonatomic, copy, nullable) FlutterResult pendingResult;
@property(nonatomic, strong, nullable) NSURL* outputURL;
@property(nonatomic, assign) NSInteger operationGeneration;
@end

@implementation DesktopComposerCameraPlugin

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
  FlutterMethodChannel* channel =
      [FlutterMethodChannel methodChannelWithName:@"navo/desktop_composer_camera"
                                  binaryMessenger:registrar.messenger];
  DesktopComposerCameraPlugin* instance =
      [[DesktopComposerCameraPlugin alloc] init];
  instance.channel = channel;
  [registrar addMethodCallDelegate:instance channel:channel];
}

- (instancetype)init {
  self = [super init];
  if (!self) return nil;
  _sessionQueue =
      dispatch_queue_create("im.navo.app.composer_camera", DISPATCH_QUEUE_SERIAL);
  return self;
}

- (void)handleMethodCall:(FlutterMethodCall*)call
                  result:(FlutterResult)result {
  if ([call.method isEqualToString:@"capturePhoto"]) {
    [self capturePhoto:result];
  } else if ([call.method isEqualToString:@"recordVideo"]) {
    NSDictionary* args = [call.arguments isKindOfClass:[NSDictionary class]]
                             ? call.arguments
                             : @{};
    NSInteger maxSeconds = [args[@"maxSeconds"] integerValue];
    if (maxSeconds < 3) maxSeconds = 60;
    [self recordVideoMaxSeconds:maxSeconds result:result];
  } else {
    result(FlutterMethodNotImplemented);
  }
}

- (void)reply:(FlutterResult)result value:(id _Nullable)value {
  if (!result) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    result(value);
  });
}

- (void)replyError:(FlutterResult)result
               code:(NSString*)code
            message:(NSString*)message {
  [self reply:result
        value:[FlutterError errorWithCode:code message:message details:nil]];
}

- (BOOL)beginOperationWithResult:(FlutterResult)result {
  if (self.pendingResult) {
    [self replyError:result code:@"busy" message:@"Camera is busy"];
    return NO;
  }
  self.pendingResult = result;
  self.operationGeneration += 1;
  return YES;
}

- (BOOL)isCurrentGeneration:(NSInteger)generation {
  return self.pendingResult != nil && self.operationGeneration == generation;
}

- (void)requestAuthorizationForMediaType:(AVMediaType)mediaType
                              completion:(void (^)(BOOL granted))completion {
  AVAuthorizationStatus status =
      [AVCaptureDevice authorizationStatusForMediaType:mediaType];
  if (status == AVAuthorizationStatusAuthorized) {
    completion(YES);
    return;
  }
  if (status != AVAuthorizationStatusNotDetermined) {
    completion(NO);
    return;
  }

  // Never block Flutter's main run loop waiting for the macOS permission UI.
  [AVCaptureDevice requestAccessForMediaType:mediaType
                           completionHandler:^(BOOL granted) {
                             dispatch_async(self.sessionQueue, ^{
                               completion(granted);
                             });
                           }];
}

- (AVCaptureDevice*)defaultVideoDevice {
  if (@available(macOS 10.15, *)) {
    AVCaptureDeviceDiscoverySession* discovery = [AVCaptureDeviceDiscoverySession
        discoverySessionWithDeviceTypes:@[
          AVCaptureDeviceTypeBuiltInWideAngleCamera,
        ]
                              mediaType:AVMediaTypeVideo
                               position:AVCaptureDevicePositionUnspecified];
    if (discovery.devices.count > 0) return discovery.devices.firstObject;
  }
  return [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
}

- (NSURL*)tempURLWithExtension:(NSString*)ext {
  NSString* name = [NSString
      stringWithFormat:@"navo-cam-%lld.%@",
                       (long long)([[NSDate date] timeIntervalSince1970] * 1000),
                       ext];
  return [NSURL fileURLWithPath:[NSTemporaryDirectory()
                                    stringByAppendingPathComponent:name]];
}

- (void)tearDownSessionOnQueue {
  AVCaptureMovieFileOutput* movie = self.movieOutput;
  AVCaptureSession* session = self.session;
  self.photoOutput = nil;
  self.movieOutput = nil;
  self.session = nil;
  self.outputURL = nil;
  if (movie.isRecording) {
    [movie stopRecording];
  }
  if (session.isRunning) {
    // startRunning/stopRunning may block; both stay on the dedicated queue.
    [session stopRunning];
  }
}

- (void)completePendingWithValue:(id _Nullable)value {
  FlutterResult result = self.pendingResult;
  self.pendingResult = nil;
  self.operationGeneration += 1;  // Invalidates delayed capture/stop blocks.
  [self tearDownSessionOnQueue];
  [self reply:result value:value];
}

- (void)failPending:(NSString*)code message:(NSString*)message {
  [self completePendingWithValue:
            [FlutterError errorWithCode:code message:message details:nil]];
}

- (void)capturePhoto:(FlutterResult)result {
  dispatch_async(self.sessionQueue, ^{
    if (![self beginOperationWithResult:result]) return;
    const NSInteger generation = self.operationGeneration;
    [self requestAuthorizationForMediaType:AVMediaTypeVideo
                                completion:^(BOOL granted) {
                                  if (![self isCurrentGeneration:generation]) return;
                                  if (!granted) {
                                    [self failPending:@"camera_denied"
                                             message:@"Camera permission denied"];
                                    return;
                                  }
                                  [self configurePhotoCapture:generation];
                                }];
  });
}

- (void)configurePhotoCapture:(NSInteger)generation {
  AVCaptureDevice* device = [self defaultVideoDevice];
  if (!device) {
    [self failPending:@"no_camera" message:@"No camera available"];
    return;
  }

  NSError* error = nil;
  AVCaptureDeviceInput* input =
      [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
  if (!input) {
    [self failPending:@"input_failed"
              message:error.localizedDescription ?: @"input"];
    return;
  }

  AVCaptureSession* session = [[AVCaptureSession alloc] init];
  [session beginConfiguration];
  if ([session canSetSessionPreset:AVCaptureSessionPresetPhoto]) {
    session.sessionPreset = AVCaptureSessionPresetPhoto;
  }
  if (![session canAddInput:input]) {
    [session commitConfiguration];
    [self failPending:@"input_failed" message:@"Cannot add camera input"];
    return;
  }
  [session addInput:input];

  AVCapturePhotoOutput* photo = [[AVCapturePhotoOutput alloc] init];
  if (![session canAddOutput:photo]) {
    [session commitConfiguration];
    [self failPending:@"output_failed" message:@"Cannot add photo output"];
    return;
  }
  [session addOutput:photo];
  [session commitConfiguration];

  self.session = session;
  self.photoOutput = photo;
  self.outputURL = [self tempURLWithExtension:@"jpg"];
  [session startRunning];
  if (!session.isRunning) {
    [self failPending:@"capture_failed" message:@"Camera failed to start"];
    return;
  }

  dispatch_after(
      dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
      self.sessionQueue, ^{
        if (![self isCurrentGeneration:generation] || self.photoOutput != photo) {
          return;
        }
        if (@available(macOS 10.15, *)) {
          AVCapturePhotoSettings* settings =
              [AVCapturePhotoSettings photoSettingsWithFormat:@{
                AVVideoCodecKey : AVVideoCodecTypeJPEG
              }];
          [photo capturePhotoWithSettings:settings delegate:self];
        } else {
          [self failPending:@"unsupported" message:@"Requires macOS 10.15+"];
        }
      });
}

- (void)captureOutput:(AVCapturePhotoOutput*)output
    didFinishProcessingPhoto:(AVCapturePhoto*)photo
                       error:(NSError*)error API_AVAILABLE(macos(10.15)) {
  dispatch_async(self.sessionQueue, ^{
    if (self.photoOutput != output || !self.pendingResult) return;
    if (error || photo == nil) {
      [self failPending:@"capture_failed"
                message:error.localizedDescription ?: @"Photo capture failed"];
      return;
    }
    NSData* data = [photo fileDataRepresentation];
    if (data.length == 0) {
      [self failPending:@"capture_failed" message:@"Empty photo data"];
      return;
    }
    NSURL* url = self.outputURL;
    if (!url || ![data writeToURL:url atomically:YES]) {
      [self failPending:@"write_failed" message:@"Could not write photo"];
      return;
    }
    NSString* path = url.path ?: @"";
    [self completePendingWithValue:path];
  });
}

- (void)recordVideoMaxSeconds:(NSInteger)maxSeconds
                       result:(FlutterResult)result {
  dispatch_async(self.sessionQueue, ^{
    if (![self beginOperationWithResult:result]) return;
    const NSInteger generation = self.operationGeneration;
    [self requestAuthorizationForMediaType:AVMediaTypeVideo
                                completion:^(BOOL granted) {
                                  if (![self isCurrentGeneration:generation]) return;
                                  if (!granted) {
                                    [self failPending:@"camera_denied"
                                             message:@"Camera permission denied"];
                                    return;
                                  }
                                  [self requestAuthorizationForMediaType:AVMediaTypeAudio
                                                              completion:^(BOOL micGranted) {
                                    if (![self isCurrentGeneration:generation]) return;
                                    // Preserve video capture when microphone access is denied.
                                    [self configureVideoCaptureMaxSeconds:maxSeconds
                                                              withAudio:micGranted
                                                             generation:generation];
                                  }];
                                }];
  });
}

- (void)configureVideoCaptureMaxSeconds:(NSInteger)maxSeconds
                              withAudio:(BOOL)withAudio
                             generation:(NSInteger)generation {
  AVCaptureDevice* device = [self defaultVideoDevice];
  if (!device) {
    [self failPending:@"no_camera" message:@"No camera available"];
    return;
  }

  NSError* error = nil;
  AVCaptureDeviceInput* videoInput =
      [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
  if (!videoInput) {
    [self failPending:@"input_failed"
              message:error.localizedDescription ?: @"input"];
    return;
  }

  AVCaptureSession* session = [[AVCaptureSession alloc] init];
  [session beginConfiguration];
  if ([session canSetSessionPreset:AVCaptureSessionPreset1280x720]) {
    session.sessionPreset = AVCaptureSessionPreset1280x720;
  }
  if (![session canAddInput:videoInput]) {
    [session commitConfiguration];
    [self failPending:@"input_failed" message:@"Cannot add camera input"];
    return;
  }
  [session addInput:videoInput];

  if (withAudio) {
    AVCaptureDevice* micDevice =
        [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeAudio];
    if (micDevice) {
      AVCaptureDeviceInput* audioInput =
          [AVCaptureDeviceInput deviceInputWithDevice:micDevice error:nil];
      if (audioInput && [session canAddInput:audioInput]) {
        [session addInput:audioInput];
      }
    }
  }

  AVCaptureMovieFileOutput* movie = [[AVCaptureMovieFileOutput alloc] init];
  if (![session canAddOutput:movie]) {
    [session commitConfiguration];
    [self failPending:@"output_failed" message:@"Cannot add movie output"];
    return;
  }
  [session addOutput:movie];
  [session commitConfiguration];

  self.session = session;
  self.movieOutput = movie;
  NSURL* outputURL = [self tempURLWithExtension:@"mov"];
  self.outputURL = outputURL;
  [session startRunning];
  if (!session.isRunning) {
    [self failPending:@"record_failed" message:@"Camera failed to start"];
    return;
  }

  [movie startRecordingToOutputFileURL:outputURL recordingDelegate:self];
  dispatch_after(
      dispatch_time(DISPATCH_TIME_NOW, (int64_t)(maxSeconds * NSEC_PER_SEC)),
      self.sessionQueue, ^{
        if (![self isCurrentGeneration:generation] || self.movieOutput != movie) {
          return;
        }
        if (movie.isRecording) {
          [movie stopRecording];
        }
      });
}

- (void)captureOutput:(AVCaptureFileOutput*)output
    didFinishRecordingToOutputFileAtURL:(NSURL*)outputFileURL
                        fromConnections:(NSArray<AVCaptureConnection*>*)connections
                                  error:(NSError*)error {
  dispatch_async(self.sessionQueue, ^{
    if (self.movieOutput != output || !self.pendingResult) return;
    NSString* path = outputFileURL.path ?: @"";
    if (error &&
        (path.length == 0 ||
         ![[NSFileManager defaultManager] fileExistsAtPath:path])) {
      [self failPending:@"record_failed"
                message:error.localizedDescription ?: @"record"];
      return;
    }
    [self completePendingWithValue:path];
  });
}

- (void)detachFromEngineForRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
  [self.channel setMethodCallHandler:nil];
  dispatch_async(self.sessionQueue, ^{
    if (self.pendingResult) {
      [self failPending:@"engine_detached" message:@"Camera was closed"];
    } else {
      self.operationGeneration += 1;
      [self tearDownSessionOnQueue];
    }
  });
}

@end
