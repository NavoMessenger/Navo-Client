#include "DesktopWebRtcAec.h"

#if NAVO_DESKTOP_AEC_AVAILABLE

#include <algorithm>
#include <cmath>

namespace {

constexpr int kExtraDelayMs = 100;  // HAL + acoustic beyond play jitter buffer

}  // namespace

DesktopWebRtcAec::DesktopWebRtcAec(uint32_t sampleRate)
    : rate_(sampleRate == 0 ? 48000 : sampleRate),
      frameSamples_(static_cast<size_t>(webrtc::AudioProcessing::GetFrameSize(rate_))),
      playPrebufferMs_(60),
      streamDelayMs_(playPrebufferMs_ + kExtraDelayMs),
      extraDelayMs_(kExtraDelayMs),
      lastErleDb_(0.0),
      lastQueuedNowRms_(0.f) {
  apm_ = webrtc::AudioProcessingBuilder().Create();

  webrtc::AudioProcessing::Config config;
  config.echo_canceller.enabled = true;
  config.echo_canceller.mobile_mode = false;
  config.high_pass_filter.enabled = true;
  // Keep AGC/NS off — VPIO/HAL path must stay full-duplex; we only want AEC3.
  config.gain_controller1.enabled = false;
  config.gain_controller2.enabled = false;
  config.noise_suppression.enabled = false;
  apm_->ApplyConfig(config);

  stream_ = webrtc::StreamConfig(rate_, 1);
  farBuf_.reserve(frameSamples_ * 4);
}

void DesktopWebRtcAec::setPlayPrebufferMs(int ms) {
  playPrebufferMs_ = ms;
  streamDelayMs_ = playPrebufferMs_ + extraDelayMs_;
}

void DesktopWebRtcAec::reset() {
  std::lock_guard<std::mutex> lock(mutex_);
  if (apm_) apm_->Initialize();
  farBuf_.clear();
  lastErleDb_ = 0.0;
  lastQueuedNowRms_ = 0.f;
}

void DesktopWebRtcAec::pushFarPlayed(const int16_t* samples, size_t count) {
  (void)samples;
  (void)count;
}

void DesktopWebRtcAec::pushFarQueued(const int16_t* samples, size_t count) {
  if (!samples || count == 0 || !apm_) return;

  std::lock_guard<std::mutex> lock(mutex_);
  double sum = 0;
  for (size_t i = 0; i < count; ++i) {
    farBuf_.push_back(samples[i]);
    const float v = samples[i] / 32768.f;
    sum += v * v;
  }
  lastQueuedNowRms_ = static_cast<float>(std::sqrt(sum / count) * 32768.0);

  drainFarFrames();
}

void DesktopWebRtcAec::drainFarFrames() {
  while (farBuf_.size() >= frameSamples_) {
    std::vector<int16_t> frame(farBuf_.begin(), farBuf_.begin() + static_cast<long>(frameSamples_));
    farBuf_.erase(farBuf_.begin(), farBuf_.begin() + static_cast<long>(frameSamples_));
    (void)apm_->ProcessReverseStream(frame.data(), stream_, stream_, frame.data());
  }
}

double DesktopWebRtcAec::RmsI16(const int16_t* s, size_t n) {
  if (!s || n == 0) return 0.0;
  double sum = 0;
  for (size_t i = 0; i < n; ++i) {
    const double v = s[i];
    sum += v * v;
  }
  return std::sqrt(sum / n);
}

double DesktopWebRtcAec::process(int16_t* near, size_t count) {
  if (!near || count == 0 || !apm_) return 0.0;
  if (count != frameSamples_) return RmsI16(near, count);

  const double rmsPre = RmsI16(near, count);

  std::lock_guard<std::mutex> lock(mutex_);
  drainFarFrames();
  (void)apm_->set_stream_delay_ms(streamDelayMs_);
  const int rc = apm_->ProcessStream(near, stream_, stream_, near);
  if (rc != 0) {
    lastErleDb_ = 0.0;
    return rmsPre;
  }

  const double rmsPost = RmsI16(near, count);
  if (rmsPost > 0.0 && rmsPre > 0.0) {
    lastErleDb_ = 20.0 * std::log10(rmsPre / rmsPost);
  } else {
    lastErleDb_ = 0.0;
  }
  return rmsPost;
}

#endif
