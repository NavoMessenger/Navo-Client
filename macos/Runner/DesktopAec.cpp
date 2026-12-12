#include "DesktopAec.h"

#include <algorithm>
#include <cmath>

namespace {

constexpr float kMinFarRms = 80.f;
constexpr float kMaxGain = 0.98f;
constexpr float kGainAdapt = 0.15f;
constexpr int kAcousticMinMs = 20;
constexpr int kAcousticMaxMs = 220;
constexpr int kDelayStepMs = 5;

inline float I16ToF(int16_t s) {
  return s / 32768.f;
}

inline int16_t FToI16(float x) {
  const float c = std::max(-1.f, std::min(1.f, x));
  return static_cast<int16_t>(c < 0.f ? c * 32768.f : c * 32767.f);
}

inline float RmsToDisplay(float rms) {
  return rms * 32768.f;
}

}  // namespace

DesktopAec::DesktopAec(uint32_t sampleRate)
    : rate_(sampleRate == 0 ? 48000 : sampleRate),
      playPrebufferMs_(60),
      playedWrite_(0),
      queuedWrite_(0),
      ringCap_(rate_ * 3),
      lastErleDb_(0.0),
      lastDelayMs_(100),
      lastCorr_(0.f),
      lastFarRms_(0.f),
      lastQueuedNowRms_(0.f),
      adaptedGain_(0.5f) {
  playedRing_.assign(ringCap_, 0.f);
  queuedRing_.assign(ringCap_, 0.f);
}

void DesktopAec::reset() {
  std::fill(playedRing_.begin(), playedRing_.end(), 0.f);
  std::fill(queuedRing_.begin(), queuedRing_.end(), 0.f);
  playedWrite_ = 0;
  queuedWrite_ = 0;
  lastErleDb_ = 0.0;
  lastDelayMs_ = 100;
  lastCorr_ = 0.f;
  lastFarRms_ = 0.f;
  lastQueuedNowRms_ = 0.f;
  adaptedGain_ = 0.5f;
}

void DesktopAec::pushFarPlayed(const int16_t* samples, size_t count) {
  if (!samples || count == 0) return;
  size_t w = playedWrite_.load(std::memory_order_relaxed);
  for (size_t i = 0; i < count; ++i) {
    const int16_t s = samples[i];
    if (s == 0) continue;  // skip underrun / silence — don't poison reference
    playedRing_[w % ringCap_] = I16ToF(s);
    ++w;
  }
  playedWrite_.store(w, std::memory_order_release);
}

void DesktopAec::pushFarQueued(const int16_t* samples, size_t count) {
  if (!samples || count == 0) return;
  size_t w = queuedWrite_.load(std::memory_order_relaxed);
  for (size_t i = 0; i < count; ++i) {
    queuedRing_[w % ringCap_] = I16ToF(samples[i]);
    ++w;
  }
  queuedWrite_.store(w, std::memory_order_release);
}

float DesktopAec::farAtPlayed(size_t writePos, size_t delaySamples) const {
  if (delaySamples >= writePos) return 0.f;
  return playedRing_[(writePos - 1 - delaySamples) % ringCap_];
}

float DesktopAec::farAtQueued(size_t writePos, size_t delaySamples) const {
  if (delaySamples >= writePos) return 0.f;
  return queuedRing_[(writePos - 1 - delaySamples) % ringCap_];
}

void DesktopAec::limitFrame(int16_t* near, size_t count) const {
  int16_t peak = 0;
  for (size_t i = 0; i < count; ++i) {
    const int16_t a = static_cast<int16_t>(std::abs(near[i]));
    if (a > peak) peak = a;
  }
  constexpr int16_t kTargetPeak = 24000;
  if (peak <= kTargetPeak) return;
  const float scale = static_cast<float>(kTargetPeak) / peak;
  for (size_t i = 0; i < count; ++i) {
    near[i] = FToI16(I16ToF(near[i]) * scale);
  }
}

double DesktopAec::process(int16_t* near, size_t count) {
  if (!near || count == 0) return 0.0;

  limitFrame(near, count);

  double sumNear = 0;
  for (size_t i = 0; i < count; ++i) {
    const float y = I16ToF(near[i]);
    sumNear += y * y;
  }
  const float rmsNear = static_cast<float>(std::sqrt(sumNear / count));

  const size_t playedW = playedWrite_.load(std::memory_order_acquire);
  const size_t queuedW = queuedWrite_.load(std::memory_order_acquire);
  const int step = std::max(1, kDelayStepMs * static_cast<int>(rate_) / 1000);

  // Latest queued energy (remote PCM just received from ntgcalls).
  double qNowE = 0;
  const size_t qProbe = std::min(count, static_cast<size_t>(480));
  for (size_t i = 0; i < qProbe; ++i) {
    const float x = farAtQueued(queuedW, i);
    qNowE += x * x;
  }
  lastQueuedNowRms_ = RmsToDisplay(static_cast<float>(std::sqrt(qNowE / qProbe)));

  float bestCorr = 0.f;
  float bestFarRms = 0.f;
  float maxFarRms = 0.f;
  int bestDelay = lastDelayMs_ * static_cast<int>(rate_) / 1000;
  bool bestFromPlayed = false;

  auto searchPath = [&](bool played, size_t writePos, int minD, int maxD) {
    if (writePos <= count) return;
    for (int d = minD; d <= maxD; d += step) {
      double dot = 0;
      double farE = 0;
      for (size_t i = 0; i < count; ++i) {
        const float y = I16ToF(near[i]);
        const size_t back = static_cast<size_t>(d + static_cast<int>(count - 1 - i));
        const float x = played ? farAtPlayed(writePos, back) : farAtQueued(writePos, back);
        dot += y * x;
        farE += x * x;
      }
      if (farE < 1e-9 || sumNear < 1e-9) continue;
      const float farRms = static_cast<float>(std::sqrt(farE / count));
      maxFarRms = std::max(maxFarRms, farRms);
      const float corr = static_cast<float>(std::fabs(dot) / std::sqrt(farE * sumNear));
      if (corr > bestCorr || (corr > bestCorr * 0.9f && farRms > bestFarRms)) {
        bestCorr = corr;
        bestFarRms = farRms;
        bestDelay = d;
        bestFromPlayed = played;
      }
    }
  };

  if (playedW > count * 2) {
    const int minD = kAcousticMinMs * static_cast<int>(rate_) / 1000;
    const int maxD = kAcousticMaxMs * static_cast<int>(rate_) / 1000;
    searchPath(true, playedW, minD, maxD);
  }
  if (queuedW > count * 2) {
    const int pre = playPrebufferMs_ * static_cast<int>(rate_) / 1000;
    const int minD = pre + kAcousticMinMs * static_cast<int>(rate_) / 1000;
    const int maxD = pre + kAcousticMaxMs * static_cast<int>(rate_) / 1000;
    searchPath(false, queuedW, minD, maxD);
  }

  lastDelayMs_ = bestDelay * 1000 / static_cast<int>(rate_);
  lastCorr_ = bestCorr;
  lastFarRms_ = RmsToDisplay(std::max(bestFarRms, maxFarRms));

  const float qNow = lastQueuedNowRms_;
  const bool farActive = lastFarRms_ >= kMinFarRms || qNow >= kMinFarRms;
  const bool echoLikely =
      farActive && (bestCorr >= 0.10f || qNow >= kMinFarRms * 2.f || rmsNear < RmsToDisplay(maxFarRms) * 2.f);

  if (!farActive) {
    lastErleDb_ = 0.0;
    return rmsNear * 32768.0;
  }

  if (!echoLikely) {
    lastErleDb_ = 0.0;
    return rmsNear * 32768.0;
  }

  auto fetchFar = [&](size_t back) -> float {
    if (bestFromPlayed) return farAtPlayed(playedW, back);
    return farAtQueued(queuedW, back);
  };

  double dot = 0;
  double farE = 0;
  for (size_t i = 0; i < count; ++i) {
    const float y = I16ToF(near[i]);
    const size_t back = static_cast<size_t>(bestDelay + static_cast<int>(count - 1 - i));
    const float x = fetchFar(back);
    dot += y * x;
    farE += x * x;
  }

  float gain = static_cast<float>(dot / (farE + 1e-6));
  gain = std::max(0.f, std::min(kMaxGain, gain));

  const float farScaled = static_cast<float>(std::sqrt(farE / count)) * std::fabs(gain);
  if (rmsNear > farScaled * 2.5f) {
    gain = adaptedGain_;
  } else {
    adaptedGain_ = (1.f - kGainAdapt) * adaptedGain_ + kGainAdapt * gain;
    gain = adaptedGain_;
  }

  const float farDisplay = std::max(lastFarRms_, qNow);

  double sumOut = 0;
  for (size_t i = 0; i < count; ++i) {
    const float y = I16ToF(near[i]);
    const size_t back = static_cast<size_t>(bestDelay + static_cast<int>(count - 1 - i));
    const float x = fetchFar(back);
    float e = y - gain * x;

    if (bestCorr >= 0.10f && std::fabs(x) > 0.001f) {
      const float suppress = std::min(0.95f, bestCorr * std::min(1.f, std::fabs(x) * 10.f));
      e *= (1.f - suppress);
    }

    // Remote is playing (qNow high): duck uplink to kill speaker bleed.
    if (qNow >= kMinFarRms) {
      const float duck = std::min(0.93f, qNow / (qNow + RmsToDisplay(rmsNear) + 1e-3f));
      e *= (1.f - duck * 0.8f);
    } else if (farDisplay > RmsToDisplay(rmsNear) * 0.3f) {
      const float duck = std::min(0.90f, farDisplay / (farDisplay + RmsToDisplay(rmsNear) + 1e-3f));
      e *= (1.f - duck * 0.75f);
    }

    if (std::fabs(e) > std::fabs(y)) e = y * 0.2f;
    sumOut += e * e;
    near[i] = FToI16(e);
  }

  if (sumOut > 1e-12 && sumNear > 1e-12) {
    lastErleDb_ = 10.0 * std::log10(sumNear / sumOut);
  } else {
    lastErleDb_ = 0.0;
  }

  return std::sqrt(sumOut / count) * 32768.0;
}
