#ifndef DesktopAec_h
#define DesktopAec_h

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <vector>

/// Coherence-based echo suppressor for macOS HAL duplex (EXTERNAL ntgcalls).
class DesktopAec {
 public:
  explicit DesktopAec(uint32_t sampleRate = 48000);

  void reset();

  void pushFarPlayed(const int16_t* samples, size_t count);
  void pushFarQueued(const int16_t* samples, size_t count);

  double process(int16_t* near, size_t count);

  double lastErleDb() const { return lastErleDb_; }
  int lastDelayMs() const { return lastDelayMs_; }
  float lastCorr() const { return lastCorr_; }
  float lastFarRms() const { return lastFarRms_; }
  float lastQueuedNowRms() const { return lastQueuedNowRms_; }

  void setPlayPrebufferMs(int ms) { playPrebufferMs_ = ms; }

 private:
  uint32_t rate_;
  int playPrebufferMs_;

  std::vector<float> playedRing_;
  std::vector<float> queuedRing_;
  std::atomic<size_t> playedWrite_;
  std::atomic<size_t> queuedWrite_;
  size_t ringCap_;

  double lastErleDb_;
  int lastDelayMs_;
  float lastCorr_;
  float lastFarRms_;
  float lastQueuedNowRms_;
  float adaptedGain_;

  void limitFrame(int16_t* near, size_t count) const;
  float farAtPlayed(size_t writePos, size_t delaySamples) const;
  float farAtQueued(size_t writePos, size_t delaySamples) const;
};

#endif
