#ifndef DesktopWebRtcAec_h
#define DesktopWebRtcAec_h

#include <cstddef>
#include <cstdint>
#include <mutex>
#include <vector>

#if __has_include("modules/audio_processing/include/audio_processing.h") && \
    defined(NAVO_HAS_WEBRTC_APM)

#include "api/scoped_refptr.h"
#include "modules/audio_processing/include/audio_processing.h"

/// WebRTC AudioProcessing (AEC3) for macOS HAL duplex + ntgcalls EXTERNAL.
class DesktopWebRtcAec {
 public:
  explicit DesktopWebRtcAec(uint32_t sampleRate = 48000);

  void reset();

  /// Far-end PCM queued for speaker (call ProcessReverseStream per 10 ms).
  void pushFarQueued(const int16_t* samples, size_t count);

  /// Optional played tap (ignored — reverse stream fed from pushFarQueued).
  void pushFarPlayed(const int16_t* samples, size_t count);

  /// Process near-end mic frame in-place. Returns post-process RMS.
  double process(int16_t* near, size_t count);

  double lastErleDb() const { return lastErleDb_; }
  int streamDelayMs() const { return streamDelayMs_; }
  float lastQueuedNowRms() const { return lastQueuedNowRms_; }

  void setPlayPrebufferMs(int ms);

 private:
  uint32_t rate_;
  size_t frameSamples_;
  int playPrebufferMs_;
  int streamDelayMs_;
  int extraDelayMs_;

  rtc::scoped_refptr<webrtc::AudioProcessing> apm_;
  webrtc::StreamConfig stream_;
  std::vector<int16_t> farBuf_;
  mutable std::mutex mutex_;

  double lastErleDb_;
  float lastQueuedNowRms_;

  void drainFarFrames();
  static double RmsI16(const int16_t* s, size_t n);
};

#define NAVO_DESKTOP_AEC_AVAILABLE 1

#else

#define NAVO_DESKTOP_AEC_AVAILABLE 0

#endif

#endif
