#import "CallMediaPluginObjC.h"
#import "CallVideoTexture.h"
#import "DesktopAudioIO.h"
#import "DesktopCameraCapture.h"
#import "CallScreenCapture.h"

#import <AVFoundation/AVFoundation.h>

#include "../../native/call_media/owned_rtc_servers.h"
#include "../../native/call_media/video_frame_dimensions.h"
#include <condition_variable>
#include <chrono>
#include <atomic>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <limits>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <string>
#include <vector>
#include <TargetConditionals.h>

// 真机才使用 ntgcalls：静态库 libntgcalls.a 是 arm64 device 构建，模拟器
// 链接会报 "built for 'iOS'"；模拟器构建走 NAVO_HAS_NTGCALLS=0 桩实现。
#if !TARGET_OS_SIMULATOR && __has_include("ntgcalls/ntgcalls.h")
#include "ntgcalls/ntgcalls.h"
#define NAVO_HAS_NTGCALLS 1
#elif !TARGET_OS_SIMULATOR && __has_include("ntgcalls/include/ntgcalls.h")
#include "ntgcalls/include/ntgcalls.h"
#define NAVO_HAS_NTGCALLS 1
#else
#define NAVO_HAS_NTGCALLS 0
#endif

#if NAVO_HAS_NTGCALLS

#include "../../native/call_media/ntg_results.h"

namespace {

class NtgTimeoutError final : public std::runtime_error {
 public:
  explicit NtgTimeoutError(const std::string& message) : std::runtime_error(message) {}
};

// ntg_async_struct contains pointers written by ntgcalls on completion.  Keep
// them in callback-owned heap storage so a completion arriving after our
// bounded wait can never touch a dead stack frame.
struct SyncWaitState {
  std::mutex mutex;
  std::condition_variable cv;
  bool done = false;
  int errorCode = 0;
  std::string errorMessage;
};

struct SyncCallbackContext {
  std::shared_ptr<SyncWaitState> state;
  std::shared_ptr<navo::NtgOutput> output;
  int errorCode = 0;
  char* errorMessage = nullptr;

  static void OnDone(void* userData) {
    std::unique_ptr<SyncCallbackContext> self(
        static_cast<SyncCallbackContext*>(userData));
    auto state = self->state;
    const int errorCode = self->errorCode;
    const std::string errorMessage = self->errorMessage ? self->errorMessage : "";
    if (self->errorMessage) free(self->errorMessage);
    {
      std::lock_guard<std::mutex> lock(state->mutex);
      state->errorCode = errorCode;
      state->errorMessage = errorMessage;
      state->done = true;
    }
    state->cv.notify_one();
  }

  ntg_async_struct Make() {
    return ntg_async_struct{this, &errorCode, &errorMessage, &OnDone};
  }
};

void RunSync(const std::function<int(ntg_async_struct)>& fn,
             std::chrono::milliseconds timeout = std::chrono::seconds(8),
             const char* operation = "operation",
             bool booleanResult = false,
             std::shared_ptr<navo::NtgOutput> output = nullptr) {
  auto state = std::make_shared<SyncWaitState>();
  auto* context = new SyncCallbackContext();
  context->state = state;
  context->output = std::move(output);
  const int rc = fn(context->Make());
  if (rc != 0) {
    context->errorCode = rc;
    SyncCallbackContext::OnDone(context);
  }
  std::unique_lock<std::mutex> lock(state->mutex);
  if (!state->cv.wait_for(lock, timeout, [&] { return state->done; })) {
    // ntgcalls retains the callback pointer.  Leave the context for a late
    // callback to delete; this intentionally trades a tiny bounded orphan for
    // avoiding both a permanent wait and a callback-after-free.
    throw NtgTimeoutError(std::string("ntgcalls ") + operation + " timed out");
  }
  if (state->errorCode != 0 && !(booleanResult && state->errorCode == 1)) {
    const std::string message = state->errorMessage.empty()
                                    ? "ntgcalls call failed: " +
                                          std::to_string(state->errorCode)
                                    : state->errorMessage;
    throw std::runtime_error(message);
  }
}

bool DestroyNtgBounded(uintptr_t handle,
                       std::chrono::milliseconds timeout = std::chrono::seconds(2)) {
  if (handle == 0) return true;
  dispatch_group_t group = dispatch_group_create();
  dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    ntg_destroy(handle);
  });
  const auto nanoseconds =
      std::chrono::duration_cast<std::chrono::nanoseconds>(timeout).count();
  return dispatch_group_wait(
             group, dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(nanoseconds))) == 0;
}

bool CheckedI420Size(int width, int height, size_t available, size_t* required) {
  if (!required || width <= 0 || height <= 0 || (width & 1) != 0 || (height & 1) != 0) {
    return false;
  }
  constexpr size_t kMaxDimension = 8192;
  constexpr size_t kMaxBytes = kMaxDimension * kMaxDimension * 3 / 2;
  const size_t w = static_cast<size_t>(width);
  const size_t h = static_cast<size_t>(height);
  if (w > kMaxDimension || h > kMaxDimension) return false;
  if (w > std::numeric_limits<size_t>::max() / h) return false;
  const size_t pixels = w * h;
  const size_t chroma = pixels / 2;
  if (pixels > std::numeric_limits<size_t>::max() - chroma) return false;
  const size_t bytes = pixels + chroma;
  if (bytes > available || bytes > kMaxBytes ||
      bytes > static_cast<size_t>(std::numeric_limits<int>::max())) {
    return false;
  }
  *required = bytes;
  return true;
}

struct VideoFrameToSend {
  uint64_t generation = 0;
  int64_t timestampMs = 0;
  std::vector<uint8_t> bytes;
};

struct VideoSendCounters {
  uint64_t generation = 0;
  int64_t inFlight = 0;
  int64_t pending = 0;
  uint64_t pendingBytes = 0;
  uint64_t droppedFrames = 0;
};

struct VideoSendState;
void StartVideoSend(const std::shared_ptr<VideoSendState>& state,
                    std::unique_ptr<VideoFrameToSend> frame);

struct VideoSendState : std::enable_shared_from_this<VideoSendState> {
  VideoSendState(uintptr_t handle, int64_t id, uint64_t value, bool enabled)
      : ntg(handle), chatId(id), generation(value), accepting(enabled) {}

  void SetAccepting(bool value) {
    std::lock_guard<std::mutex> lock(mutex);
    accepting = active && value;
    if (!accepting) pending.reset();
  }

  bool IsAccepting(uint64_t value) {
    std::lock_guard<std::mutex> lock(mutex);
    return active && accepting && generation == value;
  }

  void Enqueue(std::unique_ptr<VideoFrameToSend> frame) {
    {
      std::lock_guard<std::mutex> lock(mutex);
      if (!active || !accepting || !frame || frame->generation != generation) return;
      if (inFlight) {
        if (pending) ++replacedFrames;
        pending = std::move(frame);
        return;
      }
      inFlight = true;
    }
    StartVideoSend(shared_from_this(), std::move(frame));
  }

  bool CanStart(uint64_t value) {
    std::lock_guard<std::mutex> lock(mutex);
    return active && accepting && inFlight && generation == value;
  }

  void DidComplete() {
    std::unique_ptr<VideoFrameToSend> next;
    {
      std::lock_guard<std::mutex> lock(mutex);
      if (active && accepting && pending) {
        next = std::move(pending);
      } else {
        pending.reset();
        inFlight = false;
        drained.notify_all();
      }
    }
    if (next) StartVideoSend(shared_from_this(), std::move(next));
  }

  bool DeactivateAndDrain(std::chrono::milliseconds timeout) {
    std::unique_lock<std::mutex> lock(mutex);
    active = false;
    accepting = false;
    pending.reset();
    if (!inFlight) return true;
    return drained.wait_for(lock, timeout, [&] { return !inFlight; });
  }

  VideoSendCounters Counters() {
    std::lock_guard<std::mutex> lock(mutex);
    return VideoSendCounters{
        generation,
        inFlight ? 1 : 0,
        pending ? 1 : 0,
        pending ? pending->bytes.size() : 0,
        replacedFrames,
    };
  }

  ntg_stream_device_enum device = NTG_STREAM_CAMERA;
  std::function<void()> onFailure;
  const uintptr_t ntg;
  const int64_t chatId;
  const uint64_t generation;

 private:
  std::mutex mutex;
  std::condition_variable drained;
  bool active = true;
  bool accepting = false;
  bool inFlight = false;
  uint64_t replacedFrames = 0;
  std::unique_ptr<VideoFrameToSend> pending;
};

struct VideoSendContext {
  std::shared_ptr<VideoSendState> state;
  std::unique_ptr<VideoFrameToSend> frame;
  int errorCode = 0;
  char* errorMessage = nullptr;

  static void OnDone(void* userData) {
    auto* self = static_cast<VideoSendContext*>(userData);
    auto state = self->state;
    if (self->errorCode != 0 || self->errorMessage) {
      if (state->onFailure) {
        state->SetAccepting(false);
        state->onFailure();
      }
      static std::atomic<int64_t> logged{0};
      if (logged.fetch_add(1) % 500 == 0) {
        NSLog(@"CallMediaVid: async send failed code=%d message=%s", self->errorCode,
              self->errorMessage ? self->errorMessage : "unknown");
      }
    }
    if (self->errorMessage) free(self->errorMessage);
    delete self;
    state->DidComplete();
  }
};

void StartVideoSend(const std::shared_ptr<VideoSendState>& state,
                    std::unique_ptr<VideoFrameToSend> frame) {
  if (!state || !frame || !state->CanStart(frame->generation)) {
    if (state) state->DidComplete();
    return;
  }
  auto* ctx = new VideoSendContext();
  ctx->state = state;
  ctx->frame = std::move(frame);
  ntg_frame_data_struct fd{};
  fd.absoluteCaptureTimestampMs = ctx->frame->timestampMs;
  // Keep 0x0: ntgcalls v2.2.5 swaps explicit dimensions in parseFrameData.
  fd.width = 0;
  fd.height = 0;
  fd.rotation = 0;
  ntg_async_struct future{ctx, &ctx->errorCode, &ctx->errorMessage, &VideoSendContext::OnDone};
  const int rc = ntg_send_external_frame(
      state->ntg, state->chatId, state->device, ctx->frame->bytes.data(),
      static_cast<int>(ctx->frame->bytes.size()), fd, future);
  if (rc != 0) {
    ctx->errorCode = rc;
    VideoSendContext::OnDone(ctx);
  }
}

NSString* StateName(ntg_connection_state_enum state) {
  switch (state) {
    case NTG_STATE_CONNECTING:
      return @"CONNECTING";
    case NTG_STATE_CONNECTED:
      return @"CONNECTED";
    case NTG_STATE_TIMEOUT:
      return @"TIMEOUT";
    case NTG_STATE_FAILED:
      return @"FAILED";
    case NTG_STATE_CLOSED:
      return @"CLOSED";
    default:
      return @"UNKNOWN";
  }
}

}  // namespace

#endif  // NAVO_HAS_NTGCALLS

@interface CallMediaPluginObjC () <FlutterStreamHandler>
- (instancetype)initWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar group:(BOOL)group;
@end

@implementation CallMediaPluginObjC {
  AVAudioPlayer* _ringtone;
  BOOL _groupMode;
  int64_t _groupSession;
  std::atomic<bool> _groupMuted;
  NSMutableDictionary<NSString*, CallVideoTexture*>* _groupTextures;
  NSMutableDictionary<NSNumber*, NSString*>* _groupEndpoints;
  FlutterMethodChannel* _methods;
  FlutterEventChannel* _events;
  int64_t _directSession;
  BOOL _microphoneEnabled;
  FlutterEventSink _eventSink;
  NSObject<FlutterTextureRegistry>* _textures;
  dispatch_queue_t _worker;
  CallVideoTexture* _remoteTexture;
  CallVideoTexture* _localTexture;
  DesktopCameraCapture* _camera;
  BOOL _videoEnabled;
  BOOL _useFront;
  std::mutex _textureMutex;
  std::mutex _remoteFrameMutex;
  navo::DirectVideoDimensions _directVideoDimensions;
#if NAVO_HAS_NTGCALLS
  uintptr_t _ntg;
  int64_t _chatId;
  DesktopAudioIO* _audioIO;
  std::mutex _audioMutex;
  std::mutex _videoSendMutex;
  std::shared_ptr<VideoSendState> _videoSender;
  std::shared_ptr<VideoSendState> _screenSender;
  CallScreenCapture* _screen;
  BOOL _presentationCreated;
  uint64_t _sessionGeneration;
  std::atomic<bool> _nativeTimedOut;
#endif
}

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
  (void)[[CallMediaPluginObjC alloc] initWithRegistrar:registrar];
  (void)[[CallMediaPluginObjC alloc] initWithRegistrar:registrar group:YES];
}

- (instancetype)initWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
  return [self initWithRegistrar:registrar group:NO];
}

- (instancetype)initWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar group:(BOOL)group {
  self = [super init];
  if (!self) return nil;
  _groupMode = group;
  _groupTextures = [NSMutableDictionary dictionary];
  _groupEndpoints = [NSMutableDictionary dictionary];
  _videoEnabled = NO;
  _useFront = YES;
#if NAVO_HAS_NTGCALLS
  _ntg = 0;
  _chatId = 0;
  _sessionGeneration = 0;
  _nativeTimedOut.store(false);
#endif
  _worker = dispatch_queue_create("im.navo.app.call_media", DISPATCH_QUEUE_SERIAL);
  _textures = [registrar textures];
  _methods = [FlutterMethodChannel methodChannelWithName:group ? @"navo/group_call_media" : @"navo/call_media"
                                         binaryMessenger:[registrar messenger]];
  _events = [FlutterEventChannel eventChannelWithName:group ? @"navo/group_call_media/events" : @"navo/call_media/events"
                                      binaryMessenger:[registrar messenger]];
  __weak CallMediaPluginObjC* weakSelf = self;
  [_methods setMethodCallHandler:^(FlutterMethodCall* call, FlutterResult result) {
    [weakSelf handleMethod:call result:result];
  }];
  [_events setStreamHandler:self];
  return self;
}

#if NAVO_HAS_NTGCALLS
- (uint64_t)beginVideoSendSessionWithHandle:(uintptr_t)handle
                                     chatId:(int64_t)chatId
                                    enabled:(BOOL)enabled {
  std::lock_guard<std::mutex> lock(_videoSendMutex);
  const uint64_t generation = ++_sessionGeneration;
  _videoSender = std::make_shared<VideoSendState>(handle, chatId, generation, enabled);
  return generation;
}

- (std::shared_ptr<VideoSendState>)videoSenderForGeneration:(uint64_t)generation {
  std::lock_guard<std::mutex> lock(_videoSendMutex);
  if (!_videoSender || _videoSender->generation != generation) return nullptr;
  return _videoSender;
}

- (uint64_t)activeVideoGeneration {
  std::lock_guard<std::mutex> lock(_videoSendMutex);
  return _videoSender ? _videoSender->generation : 0;
}

- (BOOL)isActiveNtgHandle:(uintptr_t)handle {
  if (_nativeTimedOut.load()) return NO;
  std::lock_guard<std::mutex> lock(_videoSendMutex);
  return _videoSender && _videoSender->ntg == handle;
}

- (void)setVideoSendingEnabled:(BOOL)enabled {
  std::shared_ptr<VideoSendState> sender;
  {
    std::lock_guard<std::mutex> lock(_videoSendMutex);
    sender = _videoSender;
  }
  if (sender) sender->SetAccepting(enabled);
}

- (std::shared_ptr<VideoSendState>)invalidateVideoSendSession {
  std::lock_guard<std::mutex> lock(_videoSendMutex);
  ++_sessionGeneration;
  auto stale = _videoSender;
  _videoSender.reset();
  return stale;
}

- (BOOL)acceptsVideoGeneration:(uint64_t)generation {
  if (_nativeTimedOut.load()) return NO;
  auto sender = [self videoSenderForGeneration:generation];
  return sender && sender->IsAccepting(generation);
}

- (void)enqueueOutgoingI420:(NSData*)i420
                      width:(int)width
                     height:(int)height
                timestampMs:(int64_t)timestampMs
                 generation:(uint64_t)generation {
  auto sender = [self videoSenderForGeneration:generation];
  if (!sender || !sender->IsAccepting(generation) || !i420) return;
  size_t required = 0;
  if (!CheckedI420Size(width, height, static_cast<size_t>(i420.length), &required)) {
    static std::atomic<int64_t> rejected{0};
    if (rejected.fetch_add(1) % 300 == 0) {
      NSLog(@"CallMediaVid: reject outgoing I420 %dx%d bytes=%lu", width, height,
            (unsigned long)i420.length);
    }
    return;
  }
  auto frame = std::make_unique<VideoFrameToSend>();
  frame->generation = generation;
  frame->timestampMs = timestampMs;
  const auto* begin = static_cast<const uint8_t*>(i420.bytes);
  frame->bytes.assign(begin, begin + required);
  sender->Enqueue(std::move(frame));
}

- (NSDictionary*)performanceCounters {
  std::shared_ptr<VideoSendState> sender;
  uint64_t generation = 0;
  {
    std::lock_guard<std::mutex> lock(_videoSendMutex);
    sender = _videoSender;
    generation = sender ? sender->generation : _sessionGeneration;
  }
  const auto counters = sender ? sender->Counters() : VideoSendCounters{generation, 0, 0, 0, 0};
  return @{
    @"call_generation" : @(counters.generation),
    @"call_video_in_flight" : @(counters.inFlight),
    @"call_video_pending" : @(counters.pending),
    @"call_pending_bytes" : @(counters.pendingBytes),
    @"call_dropped_frames" : @(counters.droppedFrames),
  };
}

// Main queue only. Flutter texture registrations must also be released
// when a native timeout prevents the usual stop command from running.
- (void)releaseGroupTextures {
  std::lock_guard<std::mutex> lock(_textureMutex);
  for (CallVideoTexture* texture in _groupTextures.allValues) [texture dispose];
  [_groupTextures removeAllObjects];
  [_groupEndpoints removeAllObjects];
  _localTexture = nil;
}

- (void)abandonTimedOutNtgHandle:(uintptr_t)handle {
  if (handle == 0 || _ntg != handle) return;
  [self detachScreen];
  _presentationCreated = NO;
  [self stopCameraCapture];
  _videoEnabled = NO;
  auto staleSender = [self invalidateVideoSendSession];
  if (staleSender) {
    staleSender->DeactivateAndDrain(std::chrono::milliseconds(1200));
  }
  [self stopAudioIO];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self->_groupMode) [self releaseGroupTextures];
    [self endAudioSession];
  });
  _ntg = 0;
  _chatId = 0;
}

- (void)markNativeTimeoutForHandle:(uintptr_t)handle message:(NSString*)message {
  bool expected = false;
  if (!_nativeTimedOut.compare_exchange_strong(expected, true)) return;
  NSLog(@"CallMedia: %@; quarantining native call until restart", message);
  dispatch_async(_worker, ^{
    [self abandonTimedOutNtgHandle:handle];
  });
}
#endif

- (FlutterError*)onListenWithArguments:(id)arguments eventSink:(FlutterEventSink)events {
  _eventSink = events;
  return nil;
}

- (FlutterError*)onCancelWithArguments:(id)arguments {
  _eventSink = nil;
  return nil;
}

- (void)emit:(NSDictionary*)event {
  NSMutableDictionary* scoped = [event mutableCopy];
  scoped[@"session"] = @(_groupMode ? _groupSession : _directSession);
  event = scoped;
  FlutterEventSink sink = _eventSink;
  if (!sink) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    sink(event);
  });
}

- (void)publishDirectVideoRole:(NSString*)role width:(int)width height:(int)height
                     rotation:(int)rotation bytes:(size_t)bytes {
  if (_groupMode) return;
  auto size = _directVideoDimensions.Observe(_directSession, [role isEqualToString:@"local"],
                                           width, height, rotation, bytes);
  if (!size) return;
  [self emit:@{@"type": @"videoSize", @"role": role,
               @"width": @(size->width), @"height": @(size->height)}];
}

- (void)emitVideoSizeForRole:(NSString*)role texture:(CallVideoTexture*)tex {
  if (!tex || tex.width <= 0 || tex.height <= 0) return;
  [self emit:@{
    @"type" : @"videoSize",
    @"role" : role,
    @"endpoint" : role,
    @"textureId" : @(tex.textureId),
    @"width" : @(tex.width),
    @"height" : @(tex.height),
  }];
}

- (void)replyOk:(FlutterResult)result {
  dispatch_async(dispatch_get_main_queue(), ^{
    result(nil);
  });
}

- (void)replyError:(FlutterResult)result message:(NSString*)message {
  dispatch_async(dispatch_get_main_queue(), ^{
    result([FlutterError errorWithCode:@"call_media" message:message details:nil]);
  });
}

- (void)beginAudioSession {
  NSError* err = nil;
  AVAudioSession* session = [AVAudioSession sharedInstance];
  // Default earpiece — matches UI (isSpeaker=false) and Android beginAudioSession.
  // Do not use DefaultToSpeaker; VPIO AEC works best when routing matches intent.
  [session setCategory:AVAudioSessionCategoryPlayAndRecord
           withOptions:AVAudioSessionCategoryOptionAllowBluetooth
                 error:&err];
  [session setMode:AVAudioSessionModeVoiceChat error:&err];
  [session setActive:YES error:&err];
  [session overrideOutputAudioPort:AVAudioSessionPortOverrideNone error:&err];
}

- (void)endAudioSession {
  NSError* err = nil;
  [[AVAudioSession sharedInstance] setActive:NO
                                 withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation
                                       error:&err];
}

- (void)handleMethod:(FlutterMethodCall*)call result:(FlutterResult)result {
#if NAVO_HAS_NTGCALLS
  if (_groupMode) { [self handleGroupMethod:call result:result]; return; }
#else
  if (_groupMode) { result([FlutterError errorWithCode:@"group_media_unavailable" message:@"Media unavailable" details:nil]); return; }
#endif

  if ([call.method isEqualToString:@"stopRingtone"]) {
    if (_ringtone) {
      [_ringtone stop];
      _ringtone = nil;
      [self endAudioSession];
    }
    result(nil);
    return;
  }
  if ([call.method isEqualToString:@"startRingtone"]) {
    [_ringtone stop];
    _ringtone = nil;
    FlutterStandardTypedData* audio = call.arguments[@"audio"];
    NSError* error = nil;
    AVAudioPlayer* player = [[AVAudioPlayer alloc] initWithData:audio.data error:&error];
    player.numberOfLoops = -1;
    AVAudioSession* session = [AVAudioSession sharedInstance];
    if (!player ||
        ![session setCategory:AVAudioSessionCategoryPlayback
                        mode:AVAudioSessionModeDefault
                     options:0
                       error:&error] ||
        ![session setActive:YES error:&error] ||
        ![player play]) {
      if (player) [self endAudioSession];
      result([FlutterError errorWithCode:@"call_ringtone"
                                 message:error.localizedDescription ?: @"Unable to play ringtone"
                                 details:nil]);
      return;
    }
    _ringtone = player;
    result(nil);
    return;
  }

  if ([call.method isEqualToString:@"getPerformanceCounters"]) {
#if NAVO_HAS_NTGCALLS
    result([self performanceCounters]);
#else
    result(@{
      @"call_generation" : @0,
      @"call_video_in_flight" : @0,
      @"call_video_pending" : @0,
      @"call_pending_bytes" : @0,
      @"call_dropped_frames" : @0,
    });
#endif
    return;
  }
#if !NAVO_HAS_NTGCALLS
  if ([call.method isEqualToString:@"createVideoTexture"] ||
      [call.method isEqualToString:@"disposeVideoTexture"]) {
    // Still allow texture allocation so UI can mount; frames won't arrive.
  } else if ([call.method isEqualToString:@"getProtocol"] ||
             [call.method isEqualToString:@"start"]) {
    [self replyError:result
             message:@"ntgcalls not built for iOS; run scripts/build-ntgcalls-ios.sh"];
    return;
  }
#endif

  if ([call.method isEqualToString:@"createVideoTexture"]) {
    NSDictionary* args = call.arguments;
    NSString* role = args[@"role"] ?: @"remote";
    dispatch_async(dispatch_get_main_queue(), ^{
      CallVideoTexture* tex = [[CallVideoTexture alloc] initWithRegistry:self->_textures];
      std::lock_guard<std::mutex> lock(self->_textureMutex);
      if ([role isEqualToString:@"local"]) {
        [self->_localTexture dispose];
        self->_localTexture = tex;
      } else {
        [self->_remoteTexture dispose];
        self->_remoteTexture = tex;
      }
      result(@(tex.textureId));
    });
    return;
  }

  if ([call.method isEqualToString:@"disposeVideoTexture"]) {
    NSDictionary* args = call.arguments;
    int64_t tid = [args[@"textureId"] longLongValue];
    dispatch_async(dispatch_get_main_queue(), ^{
      std::lock_guard<std::mutex> lock(self->_textureMutex);
      if (self->_remoteTexture.textureId == tid) {
        [self->_remoteTexture dispose];
        self->_remoteTexture = nil;
      } else if (self->_localTexture.textureId == tid) {
        [self->_localTexture dispose];
        self->_localTexture = nil;
      }
      result(nil);
    });
    return;
  }

#if !NAVO_HAS_NTGCALLS
  if ([call.method isEqualToString:@"stop"] || [call.method isEqualToString:@"setMuted"] ||
      [call.method isEqualToString:@"setSpeaker"] ||
      [call.method isEqualToString:@"setVideoEnabled"] ||
      [call.method isEqualToString:@"switchCamera"] ||
      [call.method isEqualToString:@"receiveSignaling"]) {
    [self replyOk:result];
    return;
  }
  result(FlutterMethodNotImplemented);
  return;
#else

  if ([call.method isEqualToString:@"getProtocol"]) {
    dispatch_async(_worker, ^{
      navo::NtgProtocol protocol;
      const int rc = ntg_get_protocol(&protocol);
      if (rc != 0) {
        [self replyError:result message:@"ntg_get_protocol failed"];
        return;
      }
      NSMutableArray* versions = [NSMutableArray array];
      for (int i = 0; i < protocol.libraryVersionsSize; ++i) {
        if (protocol.libraryVersions[i]) {
          [versions addObject:@(protocol.libraryVersions[i])];
        }
      }
      NSDictionary* payload = @{
        @"min" : @(protocol.minLayer),
        @"max" : @(protocol.maxLayer),
        @"versions" : versions,
      };
      dispatch_async(dispatch_get_main_queue(), ^{
        result(payload);
      });
    });
    return;
  }

  if ([call.method isEqualToString:@"setSpeaker"]) {
    const BOOL on = [call.arguments boolValue];
    dispatch_async(_worker, ^{
      std::lock_guard<std::mutex> lock(self->_audioMutex);
      if (self->_audioIO) {
        [self->_audioIO setSpeakerphoneOn:on];
      } else {
        dispatch_async(dispatch_get_main_queue(), ^{
          NSError* err = nil;
          AVAudioSession* session = [AVAudioSession sharedInstance];
          [session overrideOutputAudioPort:on ? AVAudioSessionPortOverrideSpeaker
                                              : AVAudioSessionPortOverrideNone
                                     error:&err];
          [session setActive:YES error:&err];
        });
      }
      dispatch_async(dispatch_get_main_queue(), ^{
        [self replyOk:result];
      });
    });
    return;
  }


  dispatch_async(_worker, ^{
    if (self->_nativeTimedOut.load()) {
      [self replyError:result message:@"ntgcalls unavailable after timeout; restart the app"];
      return;
    }
    try {
      if ([call.method isEqualToString:@"start"]) {
        NSDictionary* config = call.arguments[@"config"];
        [self beginAudioSession];
        [self startWithConfig:config];
      } else if ([call.method isEqualToString:@"stop"]) {
        [self stopInternal];
        // stopAudioIO schedules AudioUnit shutdown on the main queue.
        dispatch_async(dispatch_get_main_queue(), ^{ [self endAudioSession]; });
      } else if ([call.method isEqualToString:@"prepareScreenShare"]) {
        if ([call.arguments[@"session"] longLongValue] != _directSession) throw std::runtime_error("stale call");
        [self prepareScreen:result];
        return;
      } else if ([call.method isEqualToString:@"startScreenShare"]) {
        if ([call.arguments[@"session"] longLongValue] != _directSession) throw std::runtime_error("stale call");
        [self publishScreen];
      } else if ([call.method isEqualToString:@"stopScreenShare"]) {
        [self stopMobileScreen];
      } else if ([call.method isEqualToString:@"setMuted"]) {
        const BOOL muted = [call.arguments boolValue];
        if (!muted && !_microphoneEnabled) { _microphoneEnabled = YES; [self stopAudioIO]; [self setCaptureSourcesVideo:_videoEnabled]; [self startAudioIO]; }
        {
          // External capture keeps flowing while muted; DesktopAudioIO sends silence.
          std::lock_guard<std::mutex> lock(_audioMutex);
          _audioIO.muted = muted;
        }
        if (_ntg != 0) {
          if (muted) {
            RunSync([&](ntg_async_struct f) { return ntg_mute(_ntg, _chatId, f); }, std::chrono::seconds(8), "mute", true);
          } else {
            RunSync([&](ntg_async_struct f) { return ntg_unmute(_ntg, _chatId, f); }, std::chrono::seconds(8), "unmute", true);
          }
        }
      } else if ([call.method isEqualToString:@"setVideoEnabled"]) {
        NSDictionary* args = call.arguments;
        const BOOL enabled = [args[@"enabled"] boolValue];
        const BOOL front = args[@"front"] ? [args[@"front"] boolValue] : YES;
        _useFront = front;
        [self applyVideoEnabled:enabled];
      } else if ([call.method isEqualToString:@"switchCamera"]) {
        _useFront = !_useFront;
        if (_camera) {
          [_camera switchCamera];
        }
      } else if ([call.method isEqualToString:@"receiveSignaling"]) {
        FlutterStandardTypedData* data = call.arguments;
        if (_ntg != 0 && data) {
          NSData* bytes = data.data;
          std::vector<uint8_t> buf((const uint8_t*)bytes.bytes,
                                   (const uint8_t*)bytes.bytes + bytes.length);
          RunSync([&](ntg_async_struct f) {
            return ntg_send_signaling_data(_ntg, _chatId, buf.data(), (int)buf.size(), f);
          });
        }
      } else {
        dispatch_async(dispatch_get_main_queue(), ^{
          result(FlutterMethodNotImplemented);
        });
        return;
      }
      [self replyOk:result];
    } catch (const NtgTimeoutError& ex) {
      const uintptr_t timedOutHandle = self->_ntg;
      NSString* message = [NSString stringWithUTF8String:ex.what()];
      [self markNativeTimeoutForHandle:timedOutHandle message:message];
      [self replyError:result message:message];
    } catch (const std::exception& ex) {
      if ([call.method isEqualToString:@"start"]) {
        try {
          [self stopInternal];
        } catch (...) {
        }
        dispatch_async(dispatch_get_main_queue(), ^{ [self endAudioSession]; });
      }
      [self replyError:result message:[NSString stringWithUTF8String:ex.what()]];
    }
  });
#endif
}

#if NAVO_HAS_NTGCALLS

static void OnSignaling(uintptr_t handle, int64_t, uint8_t* buffer, int size, void* userData) {
  CallMediaPluginObjC* self = (__bridge CallMediaPluginObjC*)userData;
  if (!self || ![self isActiveNtgHandle:handle] || !buffer || size <= 0) return;
  NSData* data = [NSData dataWithBytes:buffer length:(NSUInteger)size];
  [self emit:@{
    @"type" : @"signaling",
    @"data" : [FlutterStandardTypedData typedDataWithBytes:data],
  }];
}

static void OnConnection(uintptr_t handle, int64_t, ntg_network_info_struct info, void* userData) {
  CallMediaPluginObjC* self = (__bridge CallMediaPluginObjC*)userData;
  if (!self || ![self isActiveNtgHandle:handle]) return;
  NSString* type = self->_groupMode && info.kind == NTG_KIND_PRESENTATION ? @"presentationState" : @"state";
  [self emit:@{@"type" : type, @"state" : self->_groupMode ? [StateName(info.state) lowercaseString] : StateName(info.state)}];
}

static void OnRemoteSource(uintptr_t handle, int64_t, ntg_remote_source_struct source,
                           void* userData) {
  auto* self = (__bridge CallMediaPluginObjC*)userData;
  if (!self || self->_groupMode ||
      (source.device != NTG_STREAM_CAMERA && source.device != NTG_STREAM_SCREEN)) return;
  std::lock_guard<std::mutex> frameLock(self->_remoteFrameMutex);
  if (![self isActiveNtgHandle:handle] ||
      !self->_directVideoDimensions.SetRemoteActive(self->_directSession,
          source.device == NTG_STREAM_SCREEN, source.state == NTG_ACTIVE)) return;
  // Replace the last pixels even on views attached to a second Flutter engine.
  const uint8_t black[] = {16, 16, 16, 16, 128, 128};
  CallVideoTexture* tex = nil;
  {
    std::lock_guard<std::mutex> lock(self->_textureMutex);
    tex = self->_remoteTexture;
  }
  [tex updateWithI420:black size:6 width:2 height:2 rotation:0];
  if (tex) [[NSNotificationCenter defaultCenter]
      postNotificationName:@"NavoRemoteCallVideoFrame" object:tex];
  [self emit:@{@"type": @"remoteVideoStopped"}];
}

static void OnFrames(uintptr_t handle, int64_t, ntg_stream_mode_enum mode,
                     ntg_stream_device_enum device,
                     ntg_frame_struct* frames, uint64_t count, void* userData) {
  CallMediaPluginObjC* self = (__bridge CallMediaPluginObjC*)userData;
  if (!self || ![self isActiveNtgHandle:handle] || !frames || count == 0) return;
  if (mode != NTG_STREAM_PLAYBACK) return;
  // Remote audio (EXTERNAL playback microphone slot) → PCM16 into DesktopAudioIO.
  if (device == NTG_STREAM_MICROPHONE) {
    DesktopAudioIO* audio = nil;
    {
      std::lock_guard<std::mutex> lock(self->_audioMutex);
      audio = self->_audioIO;
    }
    if (!audio) return;
    for (uint64_t i = 0; i < count; ++i) {
      ntg_frame_struct& f = frames[i];
      if (!f.data || f.sizeData <= 0) continue;
      [audio enqueuePlaybackPcm:f.data length:f.sizeData];
    }
    return;
  }
  if (self->_groupMode && (device == NTG_STREAM_CAMERA || device == NTG_STREAM_SCREEN)) {
    for (uint64_t i = 0; i < count; ++i) {
      auto& f = frames[i];
      size_t required = 0;
      if (!f.data || f.sizeData <= 0 || !CheckedI420Size(f.frameData.width, f.frameData.height, f.sizeData, &required)) continue;
      NSString* endpoint = nil;
      CallVideoTexture* texture = nil;
      {
        std::lock_guard<std::mutex> lock(self->_textureMutex);
        endpoint = self->_groupEndpoints[@(f.ssrc)] ?: @"unified";
        texture = self->_groupTextures[endpoint];
      }
      if (!texture) continue;
      if ([texture updateWithI420:f.data size:(int)required width:f.frameData.width height:f.frameData.height rotation:f.frameData.rotation]) {
        [self emit:@{@"type": @"videoSize", @"endpoint": endpoint, @"textureId": @(texture.textureId), @"width": @(texture.width), @"height": @(texture.height)}];
      }
    }
    return;
  }
  if (device != NTG_STREAM_CAMERA) return;
  std::lock_guard<std::mutex> frameLock(self->_remoteFrameMutex);
  if (![self isActiveNtgHandle:handle] ||
      !self->_directVideoDimensions.AcceptsRemote(self->_directSession)) return;
  CallVideoTexture* tex = nil;
  {
    std::lock_guard<std::mutex> lock(self->_textureMutex);
    tex = self->_remoteTexture;
  }
  ntg_frame_struct* latest = nullptr;
  size_t latestSize = 0;
  for (uint64_t i = 0; i < count; ++i) {
    ntg_frame_struct& f = frames[i];
    if (!f.data || f.sizeData <= 0) continue;
    size_t required = 0;
    if (!CheckedI420Size(f.frameData.width, f.frameData.height,
                         static_cast<size_t>(f.sizeData), &required)) {
      static std::atomic<int64_t> rejected{0};
      if (rejected.fetch_add(1) % 300 == 0) {
        NSLog(@"CallMediaVid: reject remote I420 %dx%d bytes=%d", f.frameData.width,
              f.frameData.height, f.sizeData);
      }
      continue;
    }
    latest = &f;
    latestSize = required;
  }
  if (!latest) return;
  [self publishDirectVideoRole:@"remote" width:latest->frameData.width
                       height:latest->frameData.height rotation:latest->frameData.rotation
                        bytes:latestSize];
  const BOOL sizeChanged = tex && [tex updateWithI420:latest->data
                                          size:static_cast<int>(latestSize)
                                         width:latest->frameData.width
                                        height:latest->frameData.height
                                      rotation:latest->frameData.rotation];
  if (tex) {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"NavoRemoteCallVideoFrame"
                      object:tex];
  }
  if (sizeChanged) {
    [self emitVideoSizeForRole:@"remote" texture:tex];
  }
}

// ntgcalls has no NTG_DEVICE audio backend on Apple platforms, so both
// directions use NTG_EXTERNAL PCM16 @ 48 kHz mono (10 ms = 960 bytes), bridged
// by DesktopAudioIO (VoiceProcessingIO).
static ntg_audio_description_struct ExternalAudioDesc() {
  return ntg_audio_description_struct{NTG_EXTERNAL, (char*)"", 48000, 1, true};
}


static void OnGroupTime(uintptr_t handle, int64_t, void* data) {
  auto* self = (__bridge CallMediaPluginObjC*)data;
  if ([self isActiveNtgHandle:handle]) [self emit:@{@"type": @"broadcastTime"}];
}
static void OnGroupPart(uintptr_t handle, int64_t, ntg_segment_part_request_struct request, void* data) {
  auto* self = (__bridge CallMediaPluginObjC*)data;
  if ([self isActiveNtgHandle:handle]) [self emit:@{@"type": @"broadcastPart", @"segmentId": @(request.segmentId), @"partId": @(request.partId), @"timestamp": @(request.timestamp), @"channelId": @(request.channelId), @"quality": @(request.quality), @"qualityUpdate": @(request.qualityUpdate)}];
}
- (void)handleGroupScreenSources:(FlutterResult)result { result(@[]); }
// These entry points run on _worker. ReplayKit waits for consent outside of
// the queue so stopping the call never waits for a system prompt.
- (void)prepareScreen:(FlutterResult)result {
  if (!_ntg || _screen) throw std::runtime_error("Screen capture unavailable");
  CallScreenCapture* capture = [[CallScreenCapture alloc] init];
  _screen = capture;
  __weak CallMediaPluginObjC* weakSelf = self;
  __weak CallScreenCapture* weakCapture = capture;
  capture.onInterrupted = ^{
    CallMediaPluginObjC* plugin = weakSelf;
    CallScreenCapture* interrupted = weakCapture;
    if (!plugin || !interrupted) return;
    dispatch_async(plugin->_worker, ^{
      if (plugin->_screen != interrupted) return;
      try {
        [plugin stopMobileScreen];
      } catch (const NtgTimeoutError& ex) {
        [plugin markNativeTimeoutForHandle:plugin->_ntg message:@(ex.what())];
      } catch (const std::exception&) {}
      [plugin emit:@{@"type": @"screenShareStopped"}];
    });
  };
  [capture prepare:^(BOOL granted, NSString* failure) {
    if (!granted) {
      dispatch_async(self->_worker, ^{
        if (self->_screen == capture) self->_screen = nil;
      });
    }
    if (failure) [self replyError:result message:failure];
    else result(@(granted));
  }];
}

- (void)publishScreen {
  if (!_ntg || !_screen.ready || _screenSender || (_groupMode && !_presentationCreated)) {
    throw std::runtime_error("No active screen capture");
  }
  auto sender = std::make_shared<VideoSendState>(_ntg, _chatId, [self activeVideoGeneration], true);
  // Private calls have a single outgoing video track. Group presentations
  // have a separate transport and keep the existing camera sender active.
  sender->device = _groupMode ? NTG_STREAM_SCREEN : NTG_STREAM_CAMERA;
  __weak CallScreenCapture* weakCapture = _screen;
  sender->onFailure = [weakCapture] { [weakCapture sendFailed]; };
  _screenSender = sender;
  try {
    [self setCaptureSourcesVideo:_videoEnabled];
  } catch (...) {
    _screenSender.reset();
    throw;
  }
  if (!_groupMode) {
    [self setVideoSendingEnabled:NO];
    [self stopCameraCapture];
    _videoEnabled = NO;
  }
  [_screen publish:^(NSData* i420, int64_t timestampMs) {
    if (!sender->IsAccepting(sender->generation) || i420.length != 720 * 1280 * 3 / 2) return;
    auto frame = std::make_unique<VideoFrameToSend>();
    frame->generation = sender->generation;
    frame->timestampMs = timestampMs;
    const auto* bytes = static_cast<const uint8_t*>(i420.bytes);
    frame->bytes.assign(bytes, bytes + i420.length);
    sender->Enqueue(std::move(frame));
  }];
}

- (BOOL)detachScreen {
  [_screen stop];
  _screen = nil;
  auto sender = std::move(_screenSender);
  return !sender || sender->DeactivateAndDrain(std::chrono::milliseconds(1200));
}

- (void)stopMobileScreen {
  const bool publishing = _screenSender != nullptr;
  if (![self detachScreen]) throw NtgTimeoutError("screen send drain timed out");
  if (!_ntg) return;
  if (_presentationCreated) {
    RunSync([&](ntg_async_struct f) { return ntg_stop_presentation(_ntg, _chatId, f); });
    _presentationCreated = NO;
  }
  if (publishing) [self setCaptureSourcesVideo:_videoEnabled];
}

- (void)handleGroupMethod:(FlutterMethodCall*)call result:(FlutterResult)result {
  if ([call.method isEqualToString:@"isAvailable"]) { result(@(!_nativeTimedOut.load())); return; }
  NSDictionary* args = [call.arguments isKindOfClass:[NSDictionary class]] ? call.arguments : @{};
  if ([call.method isEqualToString:@"listScreenSources"]) {
    [self handleGroupScreenSources:result]; return;
  }
  dispatch_async(_worker, ^{
    try {
      if (self->_nativeTimedOut.load()) throw std::runtime_error("native media unavailable after timeout");
      NSString* method = call.method;
      if (![method isEqualToString:@"create"] && [args[@"session"] longLongValue] != self->_groupSession) throw std::runtime_error("stale group session");
      if ([method isEqualToString:@"create"]) {
        [self stopInternal];
        self->_groupSession = [args[@"session"] longLongValue];
        self->_groupMuted.store(true);
        self->_chatId = self->_groupSession;
        self->_ntg = ntg_init();
        if (!self->_ntg) throw std::runtime_error("ntg_init failed");
        [self beginVideoSendSessionWithHandle:self->_ntg chatId:self->_chatId enabled:NO];
        ntg_on_connection_change(self->_ntg, &OnConnection, (__bridge void*)self);
        ntg_on_frames(self->_ntg, &OnFrames, (__bridge void*)self);
        ntg_on_request_broadcast_timestamp(self->_ntg, &OnGroupTime, (__bridge void*)self);
        ntg_on_request_broadcast_part(self->_ntg, &OnGroupPart, (__bridge void*)self);
        auto output = std::make_shared<navo::NtgOutput>();
        RunSync([&](ntg_async_struct f) { return ntg_create(self->_ntg, self->_chatId, &output->payload, f); },
                std::chrono::seconds(8), "group payload", false, output);
        NSString* text = output->payload ? @(output->payload) : @"";
        NSDictionary* json = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        ntg_audio_description_struct audio = ExternalAudioDesc();
        ntg_video_description_struct video{NTG_EXTERNAL, (char*)"", 0, 0, 0, false};
        ntg_media_description_struct playback{&audio, nullptr, &video, &video};
        RunSync([&](ntg_async_struct f) { return ntg_set_stream_sources(self->_ntg, self->_chatId, NTG_STREAM_PLAYBACK, playback, f); });
        dispatch_sync(dispatch_get_main_queue(), ^{
          std::lock_guard<std::mutex> lock(self->_textureMutex);
          for (CallVideoTexture* old in self->_groupTextures.allValues) [old dispose];
          [self->_groupTextures removeAllObjects]; [self->_groupEndpoints removeAllObjects];
          [self->_localTexture dispose];
          self->_localTexture = [[CallVideoTexture alloc] initWithRegistry:self->_textures];
          self->_groupTextures[@"local"] = self->_localTexture;
          self->_groupTextures[@"unified"] = [[CallVideoTexture alloc] initWithRegistry:self->_textures];
        });
        dispatch_async(dispatch_get_main_queue(), ^{ result(@{@"payload": text, @"audio_source_id": @([json[@"ssrc"] intValue])}); });
        return;
      } else if ([method isEqualToString:@"stop"]) {
        [self stopInternal];
        dispatch_sync(dispatch_get_main_queue(), ^{
          [self releaseGroupTextures];
          [self endAudioSession];
        });
      } else if ([method isEqualToString:@"connect"] || [method isEqualToString:@"connectPresentation"]) {
        NSString* payload = args[@"payload"];
        bool presentation = [method isEqualToString:@"connectPresentation"];
        RunSync([&](ntg_async_struct f) { return ntg_connect(self->_ntg, self->_chatId, (char*)payload.UTF8String, presentation, f); });
        if (!presentation) [self startGroupPlayback];
      } else if ([method isEqualToString:@"prepareScreenShare"]) {
        [self prepareScreen:result];
        return;
      } else if ([method isEqualToString:@"initPresentation"]) {
        if (!_screen.ready) throw std::runtime_error("No screen capture grant");
        auto output = std::make_shared<navo::NtgOutput>();
        RunSync([&](ntg_async_struct f) { return ntg_init_presentation(self->_ntg, self->_chatId, &output->payload, f); },
                std::chrono::seconds(8), "group payload", false, output);
        self->_presentationCreated = YES;
        NSString* text = output->payload ? @(output->payload) : @"";
        NSDictionary* json = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{ result(@{@"payload": text, @"audio_source_id": @([json[@"ssrc"] intValue])}); }); return;
      } else if ([method isEqualToString:@"addVideo"]) {
        NSString* endpoint = args[@"endpoint"];
        std::vector<std::string> semantics;
        std::vector<std::vector<uint32_t>> sources;
        std::vector<ntg_ssrc_group_struct> groups;
        for (NSDictionary* source in args[@"source_groups"]) {
          semantics.emplace_back([source[@"semantics"] UTF8String] ?: "");
          sources.emplace_back();
          for (NSNumber* id in source[@"source_ids"]) sources.back().push_back(id.unsignedIntValue);
        }
        for (size_t i = 0; i < sources.size(); ++i) groups.push_back({semantics[i].data(), sources[i].data(), (int)sources[i].size()});
        auto output = std::make_shared<navo::NtgOutput>();
        RunSync([&](ntg_async_struct f) { return ntg_add_incoming_video(self->_ntg, self->_chatId, (char*)endpoint.UTF8String, groups.data(), (int)groups.size(), &output->source, f); },
                std::chrono::seconds(8), "add video", false, output);
        const uint32_t ssrc = output->source;
        dispatch_sync(dispatch_get_main_queue(), ^{
          std::lock_guard<std::mutex> lock(self->_textureMutex);
          self->_groupEndpoints[@(ssrc)] = endpoint;
          if (!self->_groupTextures[endpoint]) self->_groupTextures[endpoint] = [[CallVideoTexture alloc] initWithRegistry:self->_textures];
        });
      } else if ([method isEqualToString:@"removeVideo"]) {
        NSString* endpoint = args[@"endpoint"];
        RunSync([&](ntg_async_struct f) { return ntg_remove_incoming_video(self->_ntg, self->_chatId, (char*)endpoint.UTF8String, f); });
        dispatch_sync(dispatch_get_main_queue(), ^{
          std::lock_guard<std::mutex> lock(self->_textureMutex);
          [self->_groupTextures[endpoint] dispose]; [self->_groupTextures removeObjectForKey:endpoint];
          for (NSNumber* key in self->_groupEndpoints.allKeys) if ([self->_groupEndpoints[key] isEqualToString:endpoint]) [self->_groupEndpoints removeObjectForKey:key];
        });
      } else if ([method isEqualToString:@"broadcastTime"]) {
        RunSync([&](ntg_async_struct f) { return ntg_send_broadcast_timestamp(self->_ntg, self->_chatId, [args[@"timestamp"] longLongValue], f); });
      } else if ([method isEqualToString:@"broadcastPart"]) {
        NSData* data = [args[@"data"] isKindOfClass:[FlutterStandardTypedData class]] ? [args[@"data"] data] : nil;
        RunSync([&](ntg_async_struct f) { return ntg_send_broadcast_part(self->_ntg, self->_chatId, [args[@"segmentId"] longLongValue], [args[@"partId"] intValue], (ntg_media_segment_status_enum)[args[@"status"] intValue], [args[@"qualityUpdate"] boolValue], (const uint8_t*)data.bytes, (int)data.length, f); });
      } else if ([method isEqualToString:@"setMuted"]) {
        BOOL muted = [args[@"muted"] boolValue];
        self->_groupMuted.store(muted);
        if (!muted) { [self stopAudioIO]; [self setCaptureSourcesVideo:self->_videoEnabled]; [self startAudioIO]; }
        RunSync([&](ntg_async_struct f) { return muted ? ntg_mute(self->_ntg, self->_chatId, f) : ntg_unmute(self->_ntg, self->_chatId, f); }, std::chrono::seconds(8), "group mute", true);
        std::lock_guard<std::mutex> lock(self->_audioMutex); self->_audioIO.muted = muted;
      } else if ([method isEqualToString:@"setVideoEnabled"] || [method isEqualToString:@"pauseVideo"]) {
        BOOL enabled = [method isEqualToString:@"pauseVideo"] ? ![args[@"paused"] boolValue] : [args[@"enabled"] boolValue];
        [self applyVideoEnabled:enabled];
      } else if ([method isEqualToString:@"switchCamera"]) {
        self->_useFront = !self->_useFront; [self->_camera switchCamera];
      } else if ([method isEqualToString:@"setSpeaker"]) {
        std::lock_guard<std::mutex> lock(self->_audioMutex); [self->_audioIO setSpeakerphoneOn:[args[@"enabled"] boolValue]];
      } else if ([method isEqualToString:@"startScreenShare"]) {
        [self publishScreen];
      } else if ([method isEqualToString:@"stopScreenShare"]) {
        [self stopMobileScreen];
      } else { dispatch_async(dispatch_get_main_queue(), ^{ result(FlutterMethodNotImplemented); }); return; }
      [self replyOk:result];
    } catch (const NtgTimeoutError& ex) {
      [self markNativeTimeoutForHandle:self->_ntg message:@(ex.what())]; [self replyError:result message:@"Native media timed out"];
    } catch (const std::exception& ex) { [self replyError:result message:@(ex.what())]; }
  });
}
- (void)setCaptureSourcesVideo:(BOOL)video {
  if (_nativeTimedOut.load()) {
    throw std::runtime_error("ntgcalls unavailable after timeout; restart the app");
  }
  if (_ntg == 0) return;
  ntg_audio_description_struct mic = ExternalAudioDesc();
  ntg_video_description_struct camera{NTG_EXTERNAL, (char*)"", 720, 1280, 30, false};
  ntg_video_description_struct screen{NTG_EXTERNAL, (char*)"", 720, 1280, 15, false};
  ntg_media_description_struct capture{
      (_groupMode || _microphoneEnabled) ? &mic : nullptr, nullptr,
      (!_groupMode && _screenSender) ? &screen : (video ? &camera : nullptr),
      (_groupMode && _screenSender) ? &screen : nullptr};
  RunSync([&](ntg_async_struct f) {
    return ntg_set_stream_sources(_ntg, _chatId, NTG_STREAM_CAPTURE, capture, f);
  });
}

- (void)startGroupPlayback {
  const uint64_t generation = _sessionGeneration;
  dispatch_async(dispatch_get_main_queue(), ^{
    std::lock_guard<std::mutex> lock(self->_audioMutex);
    if (generation != self->_sessionGeneration || self->_ntg == 0 || self->_audioIO) return;
    DesktopAudioIO* audio = [[DesktopAudioIO alloc] init];
    if ([audio startPlaybackOnlyWithSampleRate:48000]) self->_audioIO = audio;
  });
}

- (void)startAudioIO {
  if (!_groupMode && !_microphoneEnabled) { [self startGroupPlayback]; return; }
  const uint64_t audioGeneration = _sessionGeneration;
  dispatch_async(dispatch_get_main_queue(), ^{
    {
      std::lock_guard<std::mutex> lock(self->_audioMutex);
      if (self->_audioIO) return;
    }
    [DesktopAudioIO requestMicrophoneAccess:^(BOOL granted) {
      if (self->_sessionGeneration != audioGeneration) return;
      if (!granted) {
        NSLog(@"CallMedia: microphone permission denied — remote peer cannot hear you");
        return;
      }
      {
        std::lock_guard<std::mutex> lock(self->_audioMutex);
        if (self->_audioIO) return;
        if (self->_ntg == 0 || self->_nativeTimedOut.load()) return;
      }
      DesktopAudioIO* audio = [[DesktopAudioIO alloc] init];
      __weak CallMediaPluginObjC* weakSelf = self;
      audio.onCapturePcm = ^(NSData* pcm, int64_t timestampMs) {
        CallMediaPluginObjC* strong = weakSelf;
        if (!strong) return;
        if (strong->_nativeTimedOut.load()) return;
        uintptr_t ntg = strong->_ntg;
        int64_t chatId = strong->_chatId;
        if (ntg == 0) return;
        if (pcm.length != 960) {
          static int64_t bad = 0;
          if (bad++ % 100 == 0) {
            NSLog(@"CallMediaAud: unexpected frame size %lu (want 960)",
                  (unsigned long)pcm.length);
          }
          return;
        }
        // Sync send on the paced emit queue — avoids reordering/bursts.
        NSData* copy = [pcm copy];
        ntg_frame_data_struct fd{};
        fd.absoluteCaptureTimestampMs = timestampMs;
        try {
          RunSync([ntg, chatId, copy, fd](ntg_async_struct f) {
            return ntg_send_external_frame(ntg, chatId, NTG_STREAM_MICROPHONE,
                                           (uint8_t*)copy.bytes, (int)copy.length, fd, f);
          }, std::chrono::seconds(2), "audio frame");
        } catch (const NtgTimeoutError& ex) {
          [strong markNativeTimeoutForHandle:ntg
                                     message:[NSString stringWithUTF8String:ex.what()]];
        } catch (const std::exception& ex) {
          static int64_t logged = 0;
          if (logged++ % 100 == 0) {
            NSLog(@"CallMediaAud: send mic failed: %s", ex.what());
          }
          return;
        }
        static int64_t sentAudio = 0;
        if (sentAudio++ % 500 == 0) {
          NSLog(@"CallMediaAud: sent mic frame #%lld (%lu bytes) ts=%lld", sentAudio,
                (unsigned long)copy.length, timestampMs);
        }
      };
      if (![audio startWithSampleRate:48000 channels:1]) {
        NSLog(@"CallMedia: DesktopAudioIO (VPIO) failed to start");
        return;
      }
      std::lock_guard<std::mutex> lock(self->_audioMutex);
      if (self->_ntg == 0 || self->_nativeTimedOut.load()) {
        [audio stop];
        return;
      }
      if (self->_groupMode) audio.muted = self->_groupMuted.load();
      self->_audioIO = audio;
    }];
  });
}

- (void)stopAudioIO {
  dispatch_async(dispatch_get_main_queue(), ^{
    DesktopAudioIO* audio = nil;
    {
      std::lock_guard<std::mutex> lock(self->_audioMutex);
      audio = self->_audioIO;
      self->_audioIO = nil;
    }
    [audio stop];
  });
}

- (void)startCameraCapture {
  const uint64_t generation = [self activeVideoGeneration];
  if (generation == 0) return;
  if (![self acceptsVideoGeneration:generation]) return;
  if (!_camera) {
    _camera = [[DesktopCameraCapture alloc] init];
    __weak CallMediaPluginObjC* weakSelf = self;
    _camera.onFrame = ^(NSData* i420, int width, int height, int rotation,
                        int64_t timestampMs) {
        CallMediaPluginObjC* strong = weakSelf;
        if (!strong || ![strong acceptsVideoGeneration:generation]) return;
        size_t required = 0;
        if (!CheckedI420Size(width, height, static_cast<size_t>(i420.length), &required)) {
          return;
        }
        [strong publishDirectVideoRole:@"local" width:width height:height
                              rotation:0 bytes:required];
        CallVideoTexture* local = nil;
        {
          std::lock_guard<std::mutex> lock(strong->_textureMutex);
          local = strong->_localTexture;
        }
        if (local) {
          const BOOL sizeChanged = [local updateWithI420:(const uint8_t*)i420.bytes
                                                    size:static_cast<int>(required)
                                                   width:width
                                                  height:height
                                                rotation:0];
          if (sizeChanged) {
            [strong emitVideoSizeForRole:@"local" texture:local];
          }
        }
        [strong enqueueOutgoingI420:i420
                              width:width
                             height:height
                        timestampMs:timestampMs
                         generation:generation];
    };
  }
  [_camera startFront:_useFront];
}

- (void)stopCameraCapture {
  DesktopCameraCapture* camera = _camera;
  _camera = nil;
  camera.onFrame = nil;
  [camera stop];
}

- (void)applyVideoEnabled:(BOOL)enabled {
  if (!_groupMode && _screenSender) return;
  if (enabled && !_groupMode) _directVideoDimensions.ResetLocal(_directSession);
  _videoEnabled = enabled;
  if (_ntg != 0) {
    [self setCaptureSourcesVideo:enabled];
  }
  [self setVideoSendingEnabled:enabled];
  if (enabled) {
    [self startCameraCapture];
  } else {
    [self stopCameraCapture];
  }
}

- (void)startWithConfig:(NSDictionary*)config {
  if (_nativeTimedOut.load()) {
    throw std::runtime_error("ntgcalls unavailable after timeout; restart the app");
  }
  [self stopInternal];
  _directSession = [config[@"session"] longLongValue];
  _microphoneEnabled = config[@"microphoneEnabled"] ? [config[@"microphoneEnabled"] boolValue] : YES;
  _chatId = [config[@"callId"] longLongValue];
  const BOOL isOutgoing = [config[@"isOutgoing"] boolValue];
  const BOOL isVideo = [config[@"isVideo"] boolValue];
  const BOOL p2pAllowed = config[@"p2pAllowed"] ? [config[@"p2pAllowed"] boolValue] : YES;
  FlutterStandardTypedData* keyData = config[@"encryptionKey"];
  NSArray* versions = config[@"libraryVersions"] ?: @[];
  NSArray* servers = config[@"servers"] ?: @[];
  if (![keyData isKindOfClass:[FlutterStandardTypedData class]] || keyData.data.length != 256) {
    throw std::runtime_error("invalid encryption key length");
  }
  if (versions.count == 0) throw std::runtime_error("unsupported protocol versions");
  _videoEnabled = isVideo;
  _useFront = config[@"front"] ? [config[@"front"] boolValue] : YES;

  _ntg = ntg_init();
  if (_ntg == 0) {
    throw std::runtime_error("ntg_init failed");
  }
  [self beginVideoSendSessionWithHandle:_ntg chatId:_chatId enabled:isVideo];
  ntg_on_signaling_data(_ntg, &OnSignaling, (__bridge void*)self);
  ntg_on_connection_change(_ntg, &OnConnection, (__bridge void*)self);
  ntg_on_remote_source_change(_ntg, &OnRemoteSource, (__bridge void*)self);
  ntg_on_frames(_ntg, &OnFrames, (__bridge void*)self);

  RunSync([&](ntg_async_struct f) { return ntg_create_p2p(_ntg, _chatId, f); });

  ntg_audio_description_struct mic = ExternalAudioDesc();
  // PLAYBACK's *microphone* slot is the remote audio track (ntgcalls binds the
  // incoming audio to Device::Microphone); EXTERNAL delivers PCM via OnFrames.
  ntg_audio_description_struct remoteMic = ExternalAudioDesc();
  ntg_video_description_struct camera{NTG_EXTERNAL, (char*)"", 720, 1280, 30, false};
  // Always accept remote video (even in audio calls) so the peer can enable
  // the camera mid-call; width/height 0 → frame native size.
  ntg_video_description_struct remoteCam{NTG_EXTERNAL, (char*)"", 0, 0, 0, false};
  ntg_media_description_struct capture{_microphoneEnabled ? &mic : nullptr, nullptr, isVideo ? &camera : nullptr, nullptr};
  ntg_media_description_struct playback{&remoteMic, nullptr, &remoteCam, nullptr};
  RunSync([&](ntg_async_struct f) {
    return ntg_set_stream_sources(_ntg, _chatId, NTG_STREAM_CAPTURE, capture, f);
  });
  RunSync([&](ntg_async_struct f) {
    return ntg_set_stream_sources(_ntg, _chatId, NTG_STREAM_PLAYBACK, playback, f);
  });

  NSData* keyBytes = keyData.data;
  RunSync([&](ntg_async_struct f) {
    return ntg_skip_exchange(_ntg, _chatId, (const uint8_t*)keyBytes.bytes, (int)keyBytes.length,
                             isOutgoing, f);
  });

  std::vector<navo::RtcServerInput> inputs;
  for (NSDictionary* s in servers) {
    navo::RtcServerInput input;
    input.id = [s[@"id"] unsignedLongLongValue];
    input.ipv4 = [s[@"ipv4"] UTF8String] ?: "";
    input.ipv6 = [s[@"ipv6"] UTF8String] ?: "";
    input.username = [s[@"username"] UTF8String] ?: "";
    input.password = [s[@"password"] UTF8String] ?: "";
    input.port = (uint16_t)[s[@"port"] intValue];
    input.turn = [s[@"turn"] boolValue];
    input.stun = [s[@"stun"] boolValue];
    input.tcp = [s[@"tcp"] boolValue];
    FlutterStandardTypedData* tag = s[@"peerTag"];
    if ([tag isKindOfClass:[FlutterStandardTypedData class]] && tag.data.length > 0) {
      const auto* bytes = static_cast<const uint8_t*>(tag.data.bytes);
      input.peerTag.assign(bytes, bytes + tag.data.length);
    }
    inputs.push_back(std::move(input));
  }
  navo::OwnedRtcServers<ntg_rtc_server_struct> rtcServers(std::move(inputs));
  // ntgcalls 2.2.5 parseRTCServers copies these inputs synchronously inside
  // ntg_connect_p2p, before scheduling asynchronous connection work.

  std::vector<std::string> versionStorage;
  for (NSString* v in versions) {
    versionStorage.emplace_back(v.UTF8String ?: "");
  }
  navo::OwnedRtcVersions versionPtrs(std::move(versionStorage));

  RunSync([&](ntg_async_struct f) {
    return ntg_connect_p2p(_ntg, _chatId, rtcServers.data(), (int)rtcServers.size(),
                           versionPtrs.data(), (int)versionPtrs.size(), p2pAllowed, f);
  });

  [self startAudioIO];
  if (isVideo) {
    [self startCameraCapture];
  }

  try {
    RunSync([&](ntg_async_struct f) { return ntg_unmute(_ntg, _chatId, f); });
  } catch (const NtgTimeoutError&) {
    throw;
  } catch (const std::exception& ex) {
    NSLog(@"CallMedia: ntg_unmute ignored: %s", ex.what());
  }
}

- (void)stopInternal {
  // Capture is stopped synchronously before the call generation is invalidated.
  const BOOL screenDrained = [self detachScreen];
  _presentationCreated = NO;
  [self stopCameraCapture];
  _videoEnabled = NO;
  auto staleSender = [self invalidateVideoSendSession];
  const bool drained =
      !staleSender || staleSender->DeactivateAndDrain(std::chrono::milliseconds(1200));
  if (!drained || !screenDrained) {
    const uintptr_t handle = _ntg;
    [self stopAudioIO];
    [self markNativeTimeoutForHandle:handle message:@"video send drain timed out"];
    return;
  }
  [self stopAudioIO];
  if (_ntg == 0) return;
  const uintptr_t handle = _ntg;
  try {
    RunSync([&](ntg_async_struct f) { return ntg_stop(handle, _chatId, f); },
            std::chrono::seconds(2), "stop");
  } catch (const NtgTimeoutError& ex) {
    [self markNativeTimeoutForHandle:handle
                             message:[NSString stringWithUTF8String:ex.what()]];
    return;
  } catch (...) {
  }
  if (!DestroyNtgBounded(handle)) {
    [self markNativeTimeoutForHandle:handle message:@"ntgcalls destroy timed out"];
    return;
  }
  _ntg = 0;
  _chatId = 0;
}

#endif  // NAVO_HAS_NTGCALLS

@end
