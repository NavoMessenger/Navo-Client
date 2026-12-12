#import "DesktopAudioIO.h"
#if TARGET_OS_OSX
#if NAVO_HAS_WEBRTC_APM
#import "DesktopWebRtcAec.h"
#else
#import "DesktopAec.h"
#endif
#endif

#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#if TARGET_OS_OSX
#import <CoreAudio/CoreAudio.h>
#endif

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <memory>
#include <mutex>
#include <vector>

namespace {

constexpr uint32_t kRate = 48000;
constexpr size_t kFrameSamples = 480;  // 10 ms mono @ 48 kHz
constexpr size_t kFrameBytes = kFrameSamples * sizeof(int16_t);
constexpr size_t kRingSamples = kRate * 2;  // 2 s
constexpr size_t kMaxCallbackFrames = 4096;

AudioStreamBasicDescription MakeFloatMonoASBD(Float64 sampleRate) {
  AudioStreamBasicDescription asbd{};
  asbd.mSampleRate = sampleRate;
  asbd.mFormatID = kAudioFormatLinearPCM;
  asbd.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked |
                      kAudioFormatFlagsNativeEndian;
  asbd.mBytesPerPacket = 4;
  asbd.mFramesPerPacket = 1;
  asbd.mBytesPerFrame = 4;
  asbd.mChannelsPerFrame = 1;
  asbd.mBitsPerChannel = 32;
  return asbd;
}

inline int16_t FloatToI16(float s) {
  const float x = std::max(-1.0f, std::min(1.0f, s));
  return static_cast<int16_t>(x < 0.f ? x * 32768.f : x * 32767.f);
}

#if TARGET_OS_OSX
AudioDeviceID DefaultDevice(AudioObjectPropertySelector selector) {
  AudioDeviceID device = kAudioObjectUnknown;
  UInt32 sz = sizeof(device);
  AudioObjectPropertyAddress addr{selector, kAudioObjectPropertyScopeGlobal,
                                  kAudioObjectPropertyElementMain};
  AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, nullptr, &sz, &device);
  return device;
}

AudioDeviceID BuiltInOutputDevice() {
  AudioObjectPropertyAddress addr{kAudioHardwarePropertyDevices,
                                  kAudioObjectPropertyScopeGlobal,
                                  kAudioObjectPropertyElementMain};
  UInt32 size = 0;
  if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &addr, 0, nullptr, &size) !=
      noErr) {
    return kAudioObjectUnknown;
  }
  const UInt32 count = size / sizeof(AudioDeviceID);
  std::vector<AudioDeviceID> devices(count);
  if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, nullptr, &size,
                                 devices.data()) != noErr) {
    return kAudioObjectUnknown;
  }
  for (AudioDeviceID dev : devices) {
    addr.mSelector = kAudioDevicePropertyStreams;
    addr.mScope = kAudioDevicePropertyScopeOutput;
    if (AudioObjectGetPropertyDataSize(dev, &addr, 0, nullptr, &size) != noErr || size == 0) {
      continue;
    }
    addr.mSelector = kAudioDevicePropertyTransportType;
    addr.mScope = kAudioObjectPropertyScopeGlobal;
    UInt32 transport = 0;
    size = sizeof(transport);
    if (AudioObjectGetPropertyData(dev, &addr, 0, nullptr, &size, &transport) == noErr &&
        transport == kAudioDeviceTransportTypeBuiltIn) {
      return dev;
    }
  }
  return kAudioObjectUnknown;
}
#endif

}  // namespace

@implementation DesktopAudioIO {
  // macOS: separate HAL input + output (full duplex).
  // iOS: single VoiceProcessingIO (system AEC works better there).
  AudioUnit _inputUnit;
  AudioUnit _outputUnit;
  uint32_t _sampleRate;

  std::mutex _capMutex;
  std::vector<int16_t> _capRing;
  size_t _capWrite;
  size_t _capRead;

  std::mutex _playMutex;
  std::vector<int16_t> _playRing;
  size_t _playWrite;
  size_t _playRead;

  std::vector<float> _inScratch;
  AudioBufferList _inAbl;

  std::atomic<bool> _running;
  std::atomic<bool> _muted;
  int64_t _nextCaptureTsMs;
  dispatch_source_t _emitTimer;
  dispatch_queue_t _emitQueue;
  int64_t _loggedCapture;

  // Playback jitter prebuffer (~60 ms) before draining to the speaker.
  std::atomic<bool> _playPrimed;
  size_t _playPrebufferSamples;

  // macOS echo cancellation: WebRTC AEC3 when built, else coherence suppressor.
#if TARGET_OS_OSX
#if NAVO_HAS_WEBRTC_APM
  std::unique_ptr<DesktopWebRtcAec> _aec;
#else
  std::unique_ptr<DesktopAec> _aec;
#endif
#endif
}

+ (void)requestMicrophoneAccess:(void (^)(BOOL granted))completion {
  if (!completion) return;
  switch ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio]) {
    case AVAuthorizationStatusAuthorized: {
      completion(YES);
      break;
    }
    case AVAuthorizationStatusNotDetermined: {
      [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio
                               completionHandler:^(BOOL granted) {
                                 dispatch_async(dispatch_get_main_queue(), ^{
                                   completion(granted);
                                 });
                               }];
      break;
    }
    default: {
      completion(NO);
      break;
    }
  }
}

- (instancetype)init {
  self = [super init];
  if (!self) return nil;
  _inputUnit = nullptr;
  _outputUnit = nullptr;
  _running = false;
  _muted = false;
  _sampleRate = kRate;
  _capRing.assign(kRingSamples, 0);
  _playRing.assign(kRingSamples, 0);
  _capWrite = _capRead = 0;
  _playWrite = _playRead = 0;
  _inScratch.resize(kMaxCallbackFrames);
  _inAbl.mNumberBuffers = 1;
  _inAbl.mBuffers[0].mNumberChannels = 1;
  _inAbl.mBuffers[0].mData = _inScratch.data();
  _inAbl.mBuffers[0].mDataByteSize =
      static_cast<UInt32>(kMaxCallbackFrames * sizeof(float));
  _nextCaptureTsMs = 0;
  _loggedCapture = 0;
  _playPrimed = false;
  _playPrebufferSamples = kFrameSamples * 6;  // ~60 ms
  _emitQueue = dispatch_queue_create("im.navo.app.audio_emit", DISPATCH_QUEUE_SERIAL);
  _emitTimer = nullptr;
#if TARGET_OS_OSX
#if NAVO_HAS_WEBRTC_APM
  _aec = std::make_unique<DesktopWebRtcAec>(kRate);
#else
  _aec = std::make_unique<DesktopAec>(kRate);
#endif
  _aec->setPlayPrebufferMs(60);
#endif
  return self;
}

- (void)setMuted:(BOOL)muted {
  _muted = muted;
}

- (BOOL)muted {
  return _muted.load();
}

- (void)stopEmitTimer {
  if (_emitTimer) {
    dispatch_source_cancel(_emitTimer);
    _emitTimer = nullptr;
  }
}

- (void)disposeUnit:(AudioUnit*)unit {
  if (!unit || !*unit) return;
  AudioOutputUnitStop(*unit);
  AudioUnitUninitialize(*unit);
  AudioComponentInstanceDispose(*unit);
  *unit = nullptr;
}

- (void)stop {
  _running = false;
  [self stopEmitTimer];
#if TARGET_OS_OSX
  [self disposeUnit:&_inputUnit];
  [self disposeUnit:&_outputUnit];
#else
  // iOS VPIO uses one unit aliased on both pointers.
  if (_inputUnit) {
    AudioOutputUnitStop(_inputUnit);
    AudioUnitUninitialize(_inputUnit);
    AudioComponentInstanceDispose(_inputUnit);
  }
  _inputUnit = nullptr;
  _outputUnit = nullptr;
#endif
  {
    std::lock_guard<std::mutex> lock(_capMutex);
    _capWrite = _capRead = 0;
  }
  {
    std::lock_guard<std::mutex> lock(_playMutex);
    _playWrite = _playRead = 0;
  }
  _playPrimed = false;
  _nextCaptureTsMs = 0;
#if TARGET_OS_OSX
  if (_aec) _aec->reset();
#endif
}

- (size_t)capAvailable {
  return (_capWrite + kRingSamples - _capRead) % kRingSamples;
}

- (void)pushCaptureSamples:(const int16_t*)samples count:(size_t)count {
  if (!samples || count == 0) return;
  std::unique_lock<std::mutex> lock(_capMutex, std::try_to_lock);
  if (!lock.owns_lock()) return;
  for (size_t i = 0; i < count; ++i) {
    const size_t next = (_capWrite + 1) % kRingSamples;
    if (next == _capRead) {
      _capRead = (_capRead + 1) % kRingSamples;
    }
    _capRing[_capWrite] = samples[i];
    _capWrite = next;
  }
}

- (BOOL)popCaptureFrame:(int16_t*)out {
  std::lock_guard<std::mutex> lock(_capMutex);
  if ([self capAvailable] < kFrameSamples) return NO;
  for (size_t i = 0; i < kFrameSamples; ++i) {
    out[i] = _capRing[_capRead];
    _capRead = (_capRead + 1) % kRingSamples;
  }
  return YES;
}

- (void)pushPlaySamples:(const int16_t*)samples count:(size_t)count {
  if (!samples || count == 0) return;
  std::lock_guard<std::mutex> lock(_playMutex);
  for (size_t i = 0; i < count; ++i) {
    const size_t next = (_playWrite + 1) % kRingSamples;
    if (next == _playRead) {
      _playRead = (_playRead + 1) % kRingSamples;
    }
    _playRing[_playWrite] = samples[i];
    _playWrite = next;
  }
  if (!_playPrimed.load()) {
    const size_t avail = (_playWrite + kRingSamples - _playRead) % kRingSamples;
    if (avail >= _playPrebufferSamples) {
      _playPrimed = true;
    }
  }
}

- (void)popPlaySamples:(int16_t*)out count:(size_t)count {
  std::unique_lock<std::mutex> lock(_playMutex, std::try_to_lock);
  if (!lock.owns_lock()) {
    std::memset(out, 0, count * sizeof(int16_t));
    return;
  }
  if (!_playPrimed.load()) {
    std::memset(out, 0, count * sizeof(int16_t));
    return;
  }
  for (size_t i = 0; i < count; ++i) {
    if (_playRead == _playWrite) {
      out[i] = 0;
      // Underrun: re-prime so the next burst of remote audio fills the jitter buffer.
      _playPrimed = false;
    } else {
      out[i] = _playRing[_playRead];
      _playRead = (_playRead + 1) % kRingSamples;
    }
  }
}

- (void)emitDueFrames {
  if (!_running.load() || !self.onCapturePcm) return;

  int dropped = 0;
  while ([self capAvailable] > kFrameSamples * 5) {
    int16_t discard[kFrameSamples];
    if (![self popCaptureFrame:discard]) break;
    dropped++;
  }
  if (dropped > 0 && (_loggedCapture < 5 || _loggedCapture % 500 == 0)) {
    NSLog(@"DesktopAudioIO: dropped %d late capture frame(s)", dropped);
  }

  int16_t frame[kFrameSamples];
  if (![self popCaptureFrame:frame]) return;

#if TARGET_OS_OSX
  double rmsPre = 0;
  if (_aec) {
    double sumPre = 0;
    for (size_t i = 0; i < kFrameSamples; ++i) {
      const double v = frame[i];
      sumPre += v * v;
    }
    rmsPre = std::sqrt(sumPre / kFrameSamples);
    const double rmsPost = _aec->process(frame, kFrameSamples);
    if (_loggedCapture < 5 || _loggedCapture % 500 == 0) {
#if NAVO_HAS_WEBRTC_APM
      NSLog(@"DesktopAudioIO: AEC3 rms_pre=%.1f rms_post=%.1f erle=%.1fdB delay=%dms qNow=%.0f",
            rmsPre, rmsPost, _aec->lastErleDb(), _aec->streamDelayMs(),
            _aec->lastQueuedNowRms());
#else
      NSLog(@"DesktopAudioIO: AEC rms_pre=%.1f rms_post=%.1f erle=%.1fdB delay=%dms far=%.0f qNow=%.0f corr=%.2f",
            rmsPre, rmsPost, _aec->lastErleDb(), _aec->lastDelayMs(),
            _aec->lastFarRms(), _aec->lastQueuedNowRms(), _aec->lastCorr());
#endif
    }
  }
#endif

  if (_nextCaptureTsMs == 0) {
    _nextCaptureTsMs = (int64_t)([[NSDate date] timeIntervalSince1970] * 1000.0);
  }
  const int64_t ts = _nextCaptureTsMs;
  _nextCaptureTsMs += 10;
  NSData* chunk = [NSData dataWithBytes:frame length:kFrameBytes];

  if (_loggedCapture < 5 || _loggedCapture % 500 == 0) {
    double sum = 0;
    int16_t peak = 0;
    for (size_t i = 0; i < kFrameSamples; ++i) {
      const int16_t v = frame[i];
      sum += static_cast<double>(v) * v;
      if (std::abs(v) > peak) peak = static_cast<int16_t>(std::abs(v));
    }
    const double rms = std::sqrt(sum / kFrameSamples);
    NSLog(@"DesktopAudioIO: capture frame #%lld rms=%.1f peak=%d muted=%d ts=%lld",
          _loggedCapture, rms, (int)peak, (int)_muted.load(), ts);
  }
  _loggedCapture++;

  void (^cb)(NSData*, int64_t) = self.onCapturePcm;
  if (cb) cb(chunk, ts);
}

static OSStatus InputCallback(void* inRefCon, AudioUnitRenderActionFlags* ioActionFlags,
                              const AudioTimeStamp* inTimeStamp, UInt32 inBusNumber,
                              UInt32 inNumberFrames, AudioBufferList* ioData) {
  (void)ioActionFlags;
  (void)inBusNumber;
  (void)ioData;
  DesktopAudioIO* self = (__bridge DesktopAudioIO*)inRefCon;
  if (!self || !self->_inputUnit || !self->_running.load() || inNumberFrames == 0) {
    return noErr;
  }

  const UInt32 frames = std::min(inNumberFrames, static_cast<UInt32>(kMaxCallbackFrames));
  self->_inAbl.mBuffers[0].mData = self->_inScratch.data();
  self->_inAbl.mBuffers[0].mDataByteSize = frames * sizeof(float);
  self->_inAbl.mBuffers[0].mNumberChannels = 1;

  AudioUnitRenderActionFlags flags = 0;
  const OSStatus st =
      AudioUnitRender(self->_inputUnit, &flags, inTimeStamp, 1, frames, &self->_inAbl);
  if (st != noErr) {
    static int64_t logged = 0;
    if (logged++ % 100 == 0) {
      NSLog(@"DesktopAudioIO: AudioUnitRender(input) failed: %d", (int)st);
    }
    return st;
  }

  // Hardware may deliver stereo even when we asked for mono — take channel 0.
  const UInt32 channels = std::max<UInt32>(1, self->_inAbl.mBuffers[0].mNumberChannels);
  const float* src = self->_inScratch.data();
  int16_t tmp[kMaxCallbackFrames];
  const bool muted = self->_muted.load();
  for (UInt32 i = 0; i < frames; ++i) {
    tmp[i] = muted ? 0 : FloatToI16(src[i * channels]);
  }
  [self pushCaptureSamples:tmp count:frames];
  return noErr;
}

static OSStatus OutputCallback(void* inRefCon, AudioUnitRenderActionFlags* ioActionFlags,
                               const AudioTimeStamp* inTimeStamp, UInt32 inBusNumber,
                               UInt32 inNumberFrames, AudioBufferList* ioData) {
  (void)ioActionFlags;
  (void)inTimeStamp;
  (void)inBusNumber;
  DesktopAudioIO* self = (__bridge DesktopAudioIO*)inRefCon;
  if (!ioData || ioData->mNumberBuffers == 0 || !ioData->mBuffers[0].mData) return noErr;

  float* dst = static_cast<float*>(ioData->mBuffers[0].mData);
  const UInt32 frames = inNumberFrames;
  const UInt32 channels = std::max<UInt32>(1, ioData->mBuffers[0].mNumberChannels);
  if (!self || !self->_running.load()) {
    std::memset(dst, 0, frames * channels * sizeof(float));
    return noErr;
  }

  int16_t tmp[kMaxCallbackFrames];
  const UInt32 n = std::min(frames, static_cast<UInt32>(kMaxCallbackFrames));
  [self popPlaySamples:tmp count:n];
#if TARGET_OS_OSX
  if (self->_aec) {
    self->_aec->pushFarPlayed(tmp, n);
  }
#endif
  for (UInt32 i = 0; i < n; ++i) {
    const float s = tmp[i] / 32768.f;
    for (UInt32 c = 0; c < channels; ++c) {
      dst[i * channels + c] = s;
    }
  }
  for (UInt32 i = n; i < frames; ++i) {
    for (UInt32 c = 0; c < channels; ++c) dst[i * channels + c] = 0.f;
  }
  ioData->mBuffers[0].mDataByteSize = frames * channels * sizeof(float);
  return noErr;
}

- (AudioUnit)createUnitWithSubtype:(OSType)subtype {
  AudioComponentDescription desc{};
  desc.componentType = kAudioUnitType_Output;
  desc.componentSubType = subtype;
  desc.componentManufacturer = kAudioUnitManufacturer_Apple;
  AudioComponent comp = AudioComponentFindNext(nullptr, &desc);
  if (!comp) return nullptr;
  AudioUnit unit = nullptr;
  if (AudioComponentInstanceNew(comp, &unit) != noErr) return nullptr;
  return unit;
}

- (void)startEmitTimer {
  [self stopEmitTimer];
  _emitTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _emitQueue);
  dispatch_source_set_timer(_emitTimer, dispatch_time(DISPATCH_TIME_NOW, 0),
                            10 * NSEC_PER_MSEC, 1 * NSEC_PER_MSEC);
  __weak DesktopAudioIO* weakSelf = self;
  dispatch_source_set_event_handler(_emitTimer, ^{
    [weakSelf emitDueFrames];
  });
  dispatch_resume(_emitTimer);
}

#if TARGET_OS_OSX
- (BOOL)startHalDuplex {
  // Dual HAL: full duplex. VoiceProcessingIO on macOS aggressively gates the mic
  // whenever remote audio plays (half-duplex) — official clients then hear silence.
  _inputUnit = [self createUnitWithSubtype:kAudioUnitSubType_HALOutput];
  _outputUnit = [self createUnitWithSubtype:kAudioUnitSubType_HALOutput];
  if (!_inputUnit || !_outputUnit) {
    NSLog(@"DesktopAudioIO: HALOutput not available");
    return NO;
  }

  UInt32 enable = 1;
  UInt32 disable = 0;
  OSStatus st;

  // Input unit: capture only.
  st = AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_EnableIO,
                            kAudioUnitScope_Input, 1, &enable, sizeof(enable));
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: input EnableIO(in) failed: %d", (int)st);
    return NO;
  }
  st = AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_EnableIO,
                            kAudioUnitScope_Output, 0, &disable, sizeof(disable));
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: input EnableIO(out) failed: %d", (int)st);
    return NO;
  }

  // Output unit: playback only.
  st = AudioUnitSetProperty(_outputUnit, kAudioOutputUnitProperty_EnableIO,
                            kAudioUnitScope_Input, 1, &disable, sizeof(disable));
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: output EnableIO(in) failed: %d", (int)st);
    return NO;
  }
  st = AudioUnitSetProperty(_outputUnit, kAudioOutputUnitProperty_EnableIO,
                            kAudioUnitScope_Output, 0, &enable, sizeof(enable));
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: output EnableIO(out) failed: %d", (int)st);
    return NO;
  }

  AudioDeviceID inDev = DefaultDevice(kAudioHardwarePropertyDefaultInputDevice);
  AudioDeviceID outDev = DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice);
  if (inDev != kAudioObjectUnknown) {
    st = AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_CurrentDevice,
                              kAudioUnitScope_Global, 0, &inDev, sizeof(inDev));
    NSLog(@"DesktopAudioIO: HAL input device=%u status=%d", (unsigned)inDev, (int)st);
  }
  if (outDev != kAudioObjectUnknown) {
    st = AudioUnitSetProperty(_outputUnit, kAudioOutputUnitProperty_CurrentDevice,
                              kAudioUnitScope_Global, 0, &outDev, sizeof(outDev));
    NSLog(@"DesktopAudioIO: HAL output device=%u status=%d", (unsigned)outDev, (int)st);
  }

  AudioStreamBasicDescription asbd = MakeFloatMonoASBD(_sampleRate);
  // Input unit: AU → client (bus 1, output scope).
  st = AudioUnitSetProperty(_inputUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output,
                            1, &asbd, sizeof(asbd));
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: input format failed: %d", (int)st);
    return NO;
  }
  // Output unit: client → AU (bus 0, input scope).
  st = AudioUnitSetProperty(_outputUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input,
                            0, &asbd, sizeof(asbd));
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: output format failed: %d", (int)st);
    return NO;
  }

  AURenderCallbackStruct inCb{};
  inCb.inputProc = InputCallback;
  inCb.inputProcRefCon = (__bridge void*)self;
  st = AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_SetInputCallback,
                            kAudioUnitScope_Global, 0, &inCb, sizeof(inCb));
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: SetInputCallback failed: %d", (int)st);
    return NO;
  }

  AURenderCallbackStruct outCb{};
  outCb.inputProc = OutputCallback;
  outCb.inputProcRefCon = (__bridge void*)self;
  st = AudioUnitSetProperty(_outputUnit, kAudioUnitProperty_SetRenderCallback,
                            kAudioUnitScope_Input, 0, &outCb, sizeof(outCb));
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: SetRenderCallback failed: %d", (int)st);
    return NO;
  }

  st = AudioUnitInitialize(_inputUnit);
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: input Initialize failed: %d", (int)st);
    return NO;
  }
  st = AudioUnitInitialize(_outputUnit);
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: output Initialize failed: %d", (int)st);
    return NO;
  }

  _running = true;
  [self startEmitTimer];
  st = AudioOutputUnitStart(_inputUnit);
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: input Start failed: %d", (int)st);
    _running = false;
    return NO;
  }
  st = AudioOutputUnitStart(_outputUnit);
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: output Start failed: %d", (int)st);
    _running = false;
    return NO;
  }

  NSLog(@"DesktopAudioIO: HAL duplex started %u Hz float->i16 mono (frame=%zu bytes, %@)",
        _sampleRate, kFrameBytes,
#if NAVO_HAS_WEBRTC_APM
        @"AEC3=WebRTC");
#else
        @"AEC=suppressor");
#endif
  return YES;
}
#else
- (BOOL)startVpioDuplex {
  // iOS: VoiceProcessingIO is the supported full-duplex path with AEC.
  _inputUnit = [self createUnitWithSubtype:kAudioUnitSubType_VoiceProcessingIO];
  if (!_inputUnit) {
    NSLog(@"DesktopAudioIO: VoiceProcessingIO not found");
    return NO;
  }
  _outputUnit = _inputUnit;  // same unit

  NSError* sessionErr = nil;
  AVAudioSession* session = [AVAudioSession sharedInstance];
  [session setCategory:AVAudioSessionCategoryPlayAndRecord
           withOptions:AVAudioSessionCategoryOptionAllowBluetooth |
                       AVAudioSessionCategoryOptionDefaultToSpeaker
                 error:&sessionErr];
  [session setMode:AVAudioSessionModeVoiceChat error:&sessionErr];
  [session setActive:YES error:&sessionErr];
  if (sessionErr) {
    NSLog(@"DesktopAudioIO: AVAudioSession error: %@", sessionErr);
  }

  UInt32 one = 1;
  AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1,
                       &one, sizeof(one));
  AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0,
                       &one, sizeof(one));

  AudioStreamBasicDescription asbd = MakeFloatMonoASBD(_sampleRate);
  OSStatus st = AudioUnitSetProperty(_inputUnit, kAudioUnitProperty_StreamFormat,
                                     kAudioUnitScope_Input, 0, &asbd, sizeof(asbd));
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: VPIO output format failed: %d", (int)st);
    return NO;
  }
  st = AudioUnitSetProperty(_inputUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output,
                            1, &asbd, sizeof(asbd));
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: VPIO input format failed: %d", (int)st);
    return NO;
  }

  AURenderCallbackStruct inCb{};
  inCb.inputProc = InputCallback;
  inCb.inputProcRefCon = (__bridge void*)self;
  st = AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_SetInputCallback,
                            kAudioUnitScope_Global, 0, &inCb, sizeof(inCb));
  if (st != noErr) return NO;

  AURenderCallbackStruct outCb{};
  outCb.inputProc = OutputCallback;
  outCb.inputProcRefCon = (__bridge void*)self;
  st = AudioUnitSetProperty(_inputUnit, kAudioUnitProperty_SetRenderCallback,
                            kAudioUnitScope_Input, 0, &outCb, sizeof(outCb));
  if (st != noErr) return NO;

  UInt32 agc = 1;
  AudioUnitSetProperty(_inputUnit, kAUVoiceIOProperty_VoiceProcessingEnableAGC,
                       kAudioUnitScope_Global, 0, &agc, sizeof(agc));

  st = AudioUnitInitialize(_inputUnit);
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: VPIO Initialize failed: %d", (int)st);
    return NO;
  }

  _running = true;
  [self startEmitTimer];
  st = AudioOutputUnitStart(_inputUnit);
  if (st != noErr) {
    NSLog(@"DesktopAudioIO: VPIO Start failed: %d", (int)st);
    _running = false;
    return NO;
  }

  NSLog(@"DesktopAudioIO: VPIO started %u Hz float→i16 mono (frame=%zu bytes)", _sampleRate,
        kFrameBytes);
  return YES;
}
#endif

- (BOOL)startPlaybackOnlyWithSampleRate:(uint32_t)sampleRate {
  [self stop]; _sampleRate = sampleRate;
#if TARGET_OS_OSX
  AudioUnit* output = &_outputUnit;
  *output = [self createUnitWithSubtype:kAudioUnitSubType_DefaultOutput];
#else
  NSError* error = nil;
  [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:&error];
  [[AVAudioSession sharedInstance] setActive:YES error:&error];
  AudioUnit* output = &_inputUnit;
  *output = [self createUnitWithSubtype:kAudioUnitSubType_RemoteIO];
  UInt32 disabled = 0;
  if (*output) AudioUnitSetProperty(*output, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &disabled, sizeof(disabled));
#endif
  if (!*output) return NO;
  AudioStreamBasicDescription format = MakeFloatMonoASBD(sampleRate);
  AURenderCallbackStruct callback{OutputCallback, (__bridge void*)self};
  if (AudioUnitSetProperty(*output, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, sizeof(format)) != noErr ||
      AudioUnitSetProperty(*output, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, sizeof(callback)) != noErr ||
      AudioUnitInitialize(*output) != noErr) { [self stop]; return NO; }
  _running = true;
  if (AudioOutputUnitStart(*output) != noErr) { [self stop]; return NO; }
  return YES;
}

- (BOOL)startWithSampleRate:(uint32_t)sampleRate channels:(uint8_t)channels {
  [self stop];
  _sampleRate = sampleRate == 0 ? kRate : sampleRate;
  (void)channels;
  _loggedCapture = 0;
  _nextCaptureTsMs = 0;

#if TARGET_OS_OSX
  if (![self startHalDuplex]) {
    [self stop];
    return NO;
  }
#else
  if (![self startVpioDuplex]) {
    [self stop];
    return NO;
  }
#endif
  return YES;
}

- (void)enqueuePlaybackPcm:(const uint8_t*)data length:(int)length {
  if (!data || length <= 0 || !_running.load()) return;
  const size_t samples = static_cast<size_t>(length) / sizeof(int16_t);
  const int16_t* src = reinterpret_cast<const int16_t*>(data);
  if (samples == kFrameSamples * 2) {
    int16_t mono[kFrameSamples];
    for (size_t i = 0; i < kFrameSamples; ++i) {
      mono[i] = static_cast<int16_t>(
          (static_cast<int32_t>(src[i * 2]) + src[i * 2 + 1]) / 2);
    }
#if TARGET_OS_OSX
  if (_aec) _aec->pushFarQueued(mono, kFrameSamples);
#endif
    [self pushPlaySamples:mono count:kFrameSamples];
    return;
  }
#if TARGET_OS_OSX
  if (_aec && samples > 0) _aec->pushFarQueued(src, samples);
#endif
  [self pushPlaySamples:src count:samples];
}

- (void)setSpeakerphoneOn:(BOOL)on {
#if TARGET_OS_OSX
  if (!_outputUnit || !_running.load()) return;
  AudioDeviceID dev = on ? BuiltInOutputDevice()
                         : DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice);
  if (dev == kAudioObjectUnknown) {
    dev = DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice);
  }
  const AudioDeviceID deviceId = dev;
  // Never hot-swap HAL devices on the main thread or while the IO proc is live —
  // that races CoreMediaIO (camera) and triggers os_unfair_lock aborts.
  dispatch_async(_emitQueue, ^{
    if (!self->_running.load() || !self->_outputUnit) return;
    const OSStatus stopSt = AudioOutputUnitStop(self->_outputUnit);
    const OSStatus setSt = AudioUnitSetProperty(self->_outputUnit,
                                                kAudioOutputUnitProperty_CurrentDevice,
                                                kAudioUnitScope_Global, 0, &deviceId,
                                                sizeof(deviceId));
    OSStatus startSt = noErr;
    if (stopSt == noErr || setSt == noErr) {
      startSt = AudioOutputUnitStart(self->_outputUnit);
    }
    NSLog(@"DesktopAudioIO: speaker=%d output device=%u stop=%d set=%d start=%d", on,
          (unsigned)deviceId, (int)stopSt, (int)setSt, (int)startSt);
  });
#else
  NSError* err = nil;
  AVAudioSession* session = [AVAudioSession sharedInstance];
  [session overrideOutputAudioPort:on ? AVAudioSessionPortOverrideSpeaker
                                     : AVAudioSessionPortOverrideNone
                             error:&err];
  [session setActive:YES error:&err];
  if (err) {
    NSLog(@"DesktopAudioIO: setSpeakerphoneOn(%d) error: %@", on, err);
  }
#endif
}

@end
