#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>

/// Duplex VoIP audio for ntgcalls EXTERNAL mode on Windows (WASAPI + AEC3).
///
/// Contract: PCM16 LE, 48 kHz, mono, exact 10 ms frames (960 bytes).
class DesktopAudioIO {
 public:
  using CaptureCallback =
      std::function<void(const int16_t* pcm, size_t bytes, int64_t timestamp_ms)>;

  DesktopAudioIO();
  ~DesktopAudioIO();

  DesktopAudioIO(const DesktopAudioIO&) = delete;
  DesktopAudioIO& operator=(const DesktopAudioIO&) = delete;

  bool Start(uint32_t sample_rate = 48000, uint8_t channels = 1);
  bool StartPlaybackOnly(uint32_t sample_rate = 48000);
  void Stop();

  void EnqueuePlaybackPcm(const uint8_t* data, int length);
  void SetMuted(bool muted);
  void SetSpeakerphone(bool on);
  bool muted() const;

  CaptureCallback on_capture_pcm;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};
