#include "desktop_audio_io.h"

#include "DesktopAec.h"
#if defined(NAVO_HAS_WEBRTC_APM)
#include "DesktopWebRtcAec.h"
#endif
#include <audioclient.h>
#include <initguid.h>
#include <ksmedia.h>
#include <mmdeviceapi.h>
#include <mmreg.h>
#include <windows.h>

#ifndef AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM
#define AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM 0x80000000
#endif
#ifndef AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY
#define AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY 0x08000000
#endif

#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

namespace {

constexpr uint32_t kRate = 48000;
constexpr size_t kFrameSamples = 480;
constexpr size_t kFrameBytes = kFrameSamples * sizeof(int16_t);
constexpr size_t kRingSamples = kRate * 2;

void Log(const char* fmt, ...) {
  char buf[512];
  va_list args;
  va_start(args, fmt);
  vsnprintf(buf, sizeof(buf), fmt, args);
  va_end(args);
  OutputDebugStringA(buf);
  fprintf(stderr, "%s", buf);
}

WAVEFORMATEX MakePcm16Mono(uint32_t rate) {
  WAVEFORMATEX wfx{};
  wfx.wFormatTag = WAVE_FORMAT_PCM;
  wfx.nChannels = 1;
  wfx.nSamplesPerSec = rate;
  wfx.wBitsPerSample = 16;
  wfx.nBlockAlign = static_cast<WORD>(wfx.nChannels * wfx.wBitsPerSample / 8);
  wfx.nAvgBytesPerSec = wfx.nSamplesPerSec * wfx.nBlockAlign;
  wfx.cbSize = 0;
  return wfx;
}

// Convert one WASAPI packet (mix format) into int16 mono @ engine rate samples.
// Supports PCM16 / float32, 1–2 channels. Rate must already match sample_rate
// (caller initializes with AUTOCONVERTPCM or matching mix rate).
size_t MixToPcm16Mono(const BYTE* data, UINT32 frames, const WAVEFORMATEX* wfx,
                      int16_t* out_mono, size_t out_cap) {
  if (!data || !wfx || !out_mono || frames == 0 || out_cap == 0) return 0;
  const UINT32 ch = wfx->nChannels == 0 ? 1 : wfx->nChannels;
  const size_t n = frames < out_cap ? frames : out_cap;

  const bool is_float =
      wfx->wFormatTag == WAVE_FORMAT_IEEE_FLOAT ||
      (wfx->wFormatTag == WAVE_FORMAT_EXTENSIBLE && wfx->cbSize >= 22 &&
       reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(wfx)->SubFormat ==
           KSDATAFORMAT_SUBTYPE_IEEE_FLOAT);

  if (is_float || wfx->wBitsPerSample == 32) {
    const auto* src = reinterpret_cast<const float*>(data);
    for (size_t i = 0; i < n; ++i) {
      float s = src[i * ch];
      if (ch >= 2) s = 0.5f * (src[i * ch] + src[i * ch + 1]);
      if (s > 1.f) s = 1.f;
      if (s < -1.f) s = -1.f;
      out_mono[i] = static_cast<int16_t>(s * 32767.f);
    }
    return n;
  }

  const auto* src = reinterpret_cast<const int16_t*>(data);
  for (size_t i = 0; i < n; ++i) {
    if (ch >= 2) {
      out_mono[i] = static_cast<int16_t>(
          (static_cast<int32_t>(src[i * ch]) + src[i * ch + 1]) / 2);
    } else {
      out_mono[i] = src[i];
    }
  }
  return n;
}

void Pcm16MonoToMix(const int16_t* mono, UINT32 frames, const WAVEFORMATEX* wfx,
                    BYTE* data) {
  if (!mono || !wfx || !data || frames == 0) return;
  const UINT32 ch = wfx->nChannels == 0 ? 1 : wfx->nChannels;
  const bool is_float =
      wfx->wFormatTag == WAVE_FORMAT_IEEE_FLOAT ||
      (wfx->wFormatTag == WAVE_FORMAT_EXTENSIBLE && wfx->cbSize >= 22 &&
       reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(wfx)->SubFormat ==
           KSDATAFORMAT_SUBTYPE_IEEE_FLOAT);

  if (is_float || wfx->wBitsPerSample == 32) {
    auto* dst = reinterpret_cast<float*>(data);
    for (UINT32 i = 0; i < frames; ++i) {
      const float s = mono[i] / 32768.f;
      for (UINT32 c = 0; c < ch; ++c) dst[i * ch + c] = s;
    }
    return;
  }

  auto* dst = reinterpret_cast<int16_t*>(data);
  for (UINT32 i = 0; i < frames; ++i) {
    for (UINT32 c = 0; c < ch; ++c) dst[i * ch + c] = mono[i];
  }
}

}  // namespace

struct DesktopAudioIO::Impl {
  std::atomic<bool> running{false};
  std::atomic<bool> muted{false};
  std::atomic<bool> speaker_on{false};

  std::mutex cap_mutex;
  std::vector<int16_t> cap_ring;
  size_t cap_write = 0;
  size_t cap_read = 0;

  std::mutex play_mutex;
  std::mutex route_mutex;
  std::vector<int16_t> play_ring;
  size_t play_write = 0;
  size_t play_read = 0;
  std::atomic<bool> play_primed{false};
  // ~60 ms prebuffer (aligned with macOS / WebRTC AEC3 delay estimate).
  // RenderLoop still drains in ~20 ms chunks to avoid WASAPI large-hole underruns.
  size_t play_prebuffer_samples = kFrameSamples * 6;
  size_t play_underrun_samples = 0;

#if defined(NAVO_HAS_WEBRTC_APM)
  std::unique_ptr<DesktopWebRtcAec> aec;
#else
  std::unique_ptr<DesktopAec> aec;
#endif

  IMMDeviceEnumerator* enumerator = nullptr;
  IMMDevice* cap_device = nullptr;
  IAudioClient* cap_client = nullptr;
  IAudioCaptureClient* cap_capture = nullptr;
  HANDLE cap_event = nullptr;
  std::thread cap_thread;
  // Stream format after Initialize (PCM16 mono when autoconvert succeeds).
  WAVEFORMATEXTENSIBLE cap_wfx{};
  bool cap_is_engine_pcm = true;

  IMMDevice* render_device = nullptr;
  IAudioClient* render_client = nullptr;
  IAudioRenderClient* render_render = nullptr;
  HANDLE render_event = nullptr;
  std::thread render_thread;
  WAVEFORMATEXTENSIBLE render_wfx{};
  bool render_is_engine_pcm = true;

  std::thread emit_thread;

  int64_t next_capture_ts_ms = 0;
  int64_t logged_capture = 0;
  uint32_t sample_rate = kRate;

  DesktopAudioIO* owner = nullptr;

  size_t CapAvailable() const {
    return (cap_write + kRingSamples - cap_read) % kRingSamples;
  }

  void PushCaptureSamples(const int16_t* samples, size_t count) {
    if (!samples || count == 0) return;
    std::unique_lock<std::mutex> lock(cap_mutex, std::try_to_lock);
    if (!lock.owns_lock()) return;
    for (size_t i = 0; i < count; ++i) {
      const size_t next = (cap_write + 1) % kRingSamples;
      if (next == cap_read) cap_read = (cap_read + 1) % kRingSamples;
      cap_ring[cap_write] = samples[i];
      cap_write = next;
    }
  }

  bool PopCaptureFrame(int16_t* out) {
    std::lock_guard<std::mutex> lock(cap_mutex);
    if (CapAvailable() < kFrameSamples) return false;
    for (size_t i = 0; i < kFrameSamples; ++i) {
      out[i] = cap_ring[cap_read];
      cap_read = (cap_read + 1) % kRingSamples;
    }
    return true;
  }

  void PushPlaySamples(const int16_t* samples, size_t count) {
    if (!samples || count == 0) return;
    std::lock_guard<std::mutex> lock(play_mutex);
    for (size_t i = 0; i < count; ++i) {
      const size_t next = (play_write + 1) % kRingSamples;
      if (next == play_read) play_read = (play_read + 1) % kRingSamples;
      play_ring[play_write] = samples[i];
      play_write = next;
    }
    if (!play_primed.load()) {
      const size_t avail = (play_write + kRingSamples - play_read) % kRingSamples;
      if (avail >= play_prebuffer_samples) play_primed = true;
    }
  }

  void PopPlaySamples(int16_t* out, size_t count) {
    std::lock_guard<std::mutex> lock(play_mutex);
    if (!play_primed.load()) {
      std::memset(out, 0, count * sizeof(int16_t));
      return;
    }
    // Soft underrun: fill silence but only drop primed after ~40 ms continuous
    // shortfall (avoids WASAPI large-buffer refill thrashing).
    constexpr size_t kUnprimeAfterSamples = kFrameSamples * 4;
    for (size_t i = 0; i < count; ++i) {
      if (play_read == play_write) {
        out[i] = 0;
        play_underrun_samples++;
        if (play_underrun_samples >= kUnprimeAfterSamples) {
          play_primed = false;
          play_underrun_samples = 0;
        }
      } else {
        out[i] = play_ring[play_read];
        play_read = (play_read + 1) % kRingSamples;
        play_underrun_samples = 0;
      }
    }
  }

  void EmitDueFrames() {
    if (!running.load() || !owner || !owner->on_capture_pcm) return;

    int dropped = 0;
    while (CapAvailable() > kFrameSamples * 5) {
      int16_t discard[kFrameSamples];
      if (!PopCaptureFrame(discard)) break;
      dropped++;
    }
    if (dropped > 0 && (logged_capture < 5 || logged_capture % 500 == 0)) {
      Log("DesktopAudioIO: dropped %d late capture frame(s)\n", dropped);
    }

    int16_t frame[kFrameSamples];
    if (!PopCaptureFrame(frame)) return;

    if (muted.load()) {
      std::memset(frame, 0, kFrameBytes);
    }

    double rms_pre = 0;
    if (aec) {
      double sum_pre = 0;
      for (size_t i = 0; i < kFrameSamples; ++i) {
        const double v = frame[i];
        sum_pre += v * v;
      }
      rms_pre = std::sqrt(sum_pre / kFrameSamples);
      const double rms_post = aec->process(frame, kFrameSamples);
      if (logged_capture < 5 || logged_capture % 500 == 0) {
#if defined(NAVO_HAS_WEBRTC_APM)
        Log("DesktopAudioIO: AEC3 rms_pre=%.1f rms_post=%.1f erle=%.1fdB delay=%dms qNow=%.0f\n",
            rms_pre, rms_post, aec->lastErleDb(), aec->streamDelayMs(),
            aec->lastQueuedNowRms());
#else
        Log("DesktopAudioIO: AEC rms_pre=%.1f rms_post=%.1f erle=%.1fdB delay=%dms far=%.0f "
            "qNow=%.0f corr=%.2f\n",
            rms_pre, rms_post, aec->lastErleDb(), aec->lastDelayMs(), aec->lastFarRms(),
            aec->lastQueuedNowRms(), aec->lastCorr());
#endif
      }
    }

    if (next_capture_ts_ms == 0) {
      next_capture_ts_ms =
          std::chrono::duration_cast<std::chrono::milliseconds>(
              std::chrono::system_clock::now().time_since_epoch())
              .count();
    }
    const int64_t ts = next_capture_ts_ms;
    next_capture_ts_ms += 10;

    if (logged_capture < 5 || logged_capture % 500 == 0) {
      double sum = 0;
      int16_t peak = 0;
      for (size_t i = 0; i < kFrameSamples; ++i) {
        const int16_t v = frame[i];
        sum += static_cast<double>(v) * v;
        const int16_t a = static_cast<int16_t>(std::abs(v));
        if (a > peak) peak = a;
      }
      const double rms = std::sqrt(sum / kFrameSamples);
      Log("DesktopAudioIO: capture frame #%lld rms=%.1f peak=%d muted=%d ts=%lld\n",
          logged_capture, rms, static_cast<int>(peak), muted.load() ? 1 : 0, ts);
    }
    logged_capture++;

    owner->on_capture_pcm(frame, kFrameBytes, ts);
  }

  void CaptureLoop() {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    std::vector<int16_t> mono;
    while (running.load() && cap_client && cap_capture) {
      WaitForSingleObject(cap_event, 200);
      if (!running.load()) break;
      UINT32 packet = 0;
      // GetNextPacketSize lives on IAudioCaptureClient, not IAudioClient.
      HRESULT hr = cap_capture->GetNextPacketSize(&packet);
      if (FAILED(hr) || packet == 0) continue;
      BYTE* data = nullptr;
      UINT32 frames = 0;
      DWORD flags = 0;
      hr = cap_capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr);
      if (FAILED(hr)) continue;
      if (frames > 0) {
        // Align with macOS: always push a packet (zeros on SILENT) so emit keeps
        // a steady 10 ms uplink cadence.
        if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) || !data) {
          if (mono.size() < frames) mono.assign(frames, 0);
          else std::fill_n(mono.begin(), frames, 0);
          PushCaptureSamples(mono.data(), frames);
        } else if (cap_is_engine_pcm) {
          PushCaptureSamples(reinterpret_cast<const int16_t*>(data), frames);
        } else {
          if (mono.size() < frames) mono.resize(frames);
          const size_t n =
              MixToPcm16Mono(data, frames, &cap_wfx.Format, mono.data(), mono.size());
          PushCaptureSamples(mono.data(), n);
        }
      }
      cap_capture->ReleaseBuffer(frames);
    }
    CoUninitialize();
  }

  void RenderLoop() {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    UINT32 buffer_frames = 0;
    if (render_client) render_client->GetBufferSize(&buffer_frames);
    std::vector<int16_t> mono;
    // Cap each Pop to ~20 ms so a large WASAPI hole does not empty the ring.
    const UINT32 max_chunk =
        sample_rate > 0 ? static_cast<UINT32>(sample_rate / 50) : 960;

    while (running.load() && render_client && render_render) {
      WaitForSingleObject(render_event, 200);
      if (!running.load()) break;
      UINT32 padding = 0;
      HRESULT hr = render_client->GetCurrentPadding(&padding);
      if (FAILED(hr)) continue;
      UINT32 available = buffer_frames > padding ? buffer_frames - padding : 0;
      if (available == 0) continue;

      while (available > 0 && running.load()) {
        const UINT32 chunk = available > max_chunk ? max_chunk : available;
        BYTE* data = nullptr;
        hr = render_render->GetBuffer(chunk, &data);
        if (FAILED(hr) || !data) break;

        if (mono.size() < chunk) mono.resize(chunk);
        PopPlaySamples(mono.data(), chunk);
        // Align with macOS: feed AEC the PCM that actually hits the speaker.
        if (aec) aec->pushFarPlayed(mono.data(), chunk);

        if (render_is_engine_pcm) {
          std::memcpy(data, mono.data(), chunk * sizeof(int16_t));
        } else {
          Pcm16MonoToMix(mono.data(), chunk, &render_wfx.Format, data);
        }
        render_render->ReleaseBuffer(chunk, 0);
        available -= chunk;
      }
    }
    CoUninitialize();
  }

  void EmitLoop() {
    // Wall-clock 10 ms cadence (macOS uses dispatch_source with 1 ms leeway).
    auto next = std::chrono::steady_clock::now();
    while (running.load()) {
      EmitDueFrames();
      next += std::chrono::milliseconds(10);
      std::this_thread::sleep_until(next);
    }
  }

  bool EnsureEnumerator() {
    if (enumerator) return true;
    const HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                                        __uuidof(IMMDeviceEnumerator),
                                        reinterpret_cast<void**>(&enumerator));
    if (FAILED(hr) || !enumerator) {
      Log("DesktopAudioIO: MMDeviceEnumerator failed (0x%08lx)\n", hr);
      return false;
    }
    return true;
  }

  static void CopyWaveFormat(WAVEFORMATEXTENSIBLE* dst, const WAVEFORMATEX* src) {
    *dst = {};
    if (!src) return;
    if (src->wFormatTag == WAVE_FORMAT_EXTENSIBLE && src->cbSize >= 22) {
      *dst = *reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(src);
    } else {
      dst->Format = *src;
    }
  }

  bool OpenEndpoint(EDataFlow flow, ERole role, IMMDevice** device, IAudioClient** client,
                    HANDLE* event, WAVEFORMATEXTENSIBLE* out_wfx, bool* out_engine_pcm,
                    const char* label) {
    *device = nullptr;
    *client = nullptr;
    *event = nullptr;
    if (out_engine_pcm) *out_engine_pcm = true;
    if (!EnsureEnumerator()) return false;

    HRESULT hr = enumerator->GetDefaultAudioEndpoint(flow, role, device);
    if (FAILED(hr) || !*device) {
      Log("DesktopAudioIO: GetDefaultAudioEndpoint(%s) failed (0x%08lx)\n", label, hr);
      return false;
    }

    auto activate = [&]() -> bool {
      if (*client) {
        (*client)->Release();
        *client = nullptr;
      }
      hr = (*device)->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                               reinterpret_cast<void**>(client));
      if (FAILED(hr) || !*client) {
        Log("DesktopAudioIO: Activate(%s) failed (0x%08lx)\n", label, hr);
        return false;
      }
      return true;
    };
    if (!activate()) return false;

    // Prefer fixed VoIP format (48 kHz PCM16 mono) via the audio engine converter.
    // Raw Initialize with that format often returns AUDCLNT_E_UNSUPPORTED_FORMAT
    // (0x88890008) when the endpoint mix format is float/stereo.
    WAVEFORMATEX desired = MakePcm16Mono(sample_rate);
    const DWORD autoconvert_flags = AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                                    AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                                    AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
    hr = (*client)->Initialize(AUDCLNT_SHAREMODE_SHARED, autoconvert_flags, 0, 0, &desired,
                               nullptr);
    bool engine_pcm = true;
    WAVEFORMATEXTENSIBLE used{};
    used.Format = desired;
    if (FAILED(hr)) {
      Log("DesktopAudioIO: Initialize(%s) autoconvert failed (0x%08lx); trying mix format\n",
          label, hr);
      if (!activate()) return false;
      WAVEFORMATEX* mix = nullptr;
      hr = (*client)->GetMixFormat(&mix);
      if (FAILED(hr) || !mix) {
        Log("DesktopAudioIO: GetMixFormat(%s) failed (0x%08lx)\n", label, hr);
        return false;
      }
      CopyWaveFormat(&used, mix);
      hr = (*client)->Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
                                 0, 0, mix, nullptr);
      CoTaskMemFree(mix);
      if (FAILED(hr)) {
        Log("DesktopAudioIO: Initialize(%s) mix format failed (0x%08lx)\n", label, hr);
        return false;
      }
      engine_pcm = (used.Format.wFormatTag == WAVE_FORMAT_PCM && used.Format.nChannels == 1 &&
                    used.Format.wBitsPerSample == 16 &&
                    used.Format.nSamplesPerSec == sample_rate);
      if (used.Format.nSamplesPerSec != sample_rate) {
        Log("DesktopAudioIO: %s mix rate %u != engine %u (AEC quality may degrade)\n", label,
            used.Format.nSamplesPerSec, sample_rate);
      }
    }

    if (out_wfx) *out_wfx = used;
    if (out_engine_pcm) *out_engine_pcm = engine_pcm;

    *event = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    if (!*event) return false;
    hr = (*client)->SetEventHandle(*event);
    if (FAILED(hr)) return false;
    Log("DesktopAudioIO: %s format %u Hz ch=%u bits=%u tag=0x%x engine_pcm=%d\n", label,
        used.Format.nSamplesPerSec, used.Format.nChannels, used.Format.wBitsPerSample,
        used.Format.wFormatTag, engine_pcm ? 1 : 0);
    return true;
  }

  void ReleaseWasapi() {
    if (cap_thread.joinable()) cap_thread.join();
    if (render_thread.joinable()) render_thread.join();
    if (emit_thread.joinable()) emit_thread.join();

    if (cap_client) {
      cap_client->Stop();
      cap_client->Release();
      cap_client = nullptr;
    }
    if (cap_capture) {
      cap_capture->Release();
      cap_capture = nullptr;
    }
    if (cap_device) {
      cap_device->Release();
      cap_device = nullptr;
    }
    if (cap_event) {
      CloseHandle(cap_event);
      cap_event = nullptr;
    }

    if (render_client) {
      render_client->Stop();
      render_client->Release();
      render_client = nullptr;
    }
    if (render_render) {
      render_render->Release();
      render_render = nullptr;
    }
    if (render_device) {
      render_device->Release();
      render_device = nullptr;
    }
    if (render_event) {
      CloseHandle(render_event);
      render_event = nullptr;
    }

    if (enumerator) {
      enumerator->Release();
      enumerator = nullptr;
    }
  }

  bool SwitchRenderDevice() {
    if (!running.load()) return false;
    std::lock_guard<std::mutex> lock(route_mutex);

    if (render_client) {
      render_client->Stop();
    }
    if (render_thread.joinable()) {
      render_thread.join();
    }
    if (render_render) {
      render_render->Release();
      render_render = nullptr;
    }
    if (render_client) {
      render_client->Release();
      render_client = nullptr;
    }
    if (render_device) {
      render_device->Release();
      render_device = nullptr;
    }
    if (render_event) {
      CloseHandle(render_event);
      render_event = nullptr;
    }

    const ERole role = speaker_on.load() ? eMultimedia : eConsole;
    if (!OpenEndpoint(eRender, role, &render_device, &render_client, &render_event, &render_wfx,
                      &render_is_engine_pcm, "render")) {
      Log("DesktopAudioIO: speaker switch failed to open render endpoint\n");
      return false;
    }
    HRESULT hr = render_client->GetService(__uuidof(IAudioRenderClient),
                                            reinterpret_cast<void**>(&render_render));
    if (FAILED(hr) || !render_render) {
      Log("DesktopAudioIO: speaker switch GetService(render) failed (0x%08lx)\n", hr);
      return false;
    }

    hr = render_client->Start();
    if (FAILED(hr)) {
      Log("DesktopAudioIO: speaker switch render Start failed (0x%08lx)\n", hr);
      return false;
    }
    render_thread = std::thread([this] { RenderLoop(); });
    Log("DesktopAudioIO: render switched speaker=%d role=%d\n", speaker_on.load() ? 1 : 0,
        static_cast<int>(role));
    return true;
  }
};

DesktopAudioIO::DesktopAudioIO() : impl_(std::make_unique<Impl>()) {
  impl_->owner = this;
  impl_->cap_ring.assign(kRingSamples, 0);
  impl_->play_ring.assign(kRingSamples, 0);
#if defined(NAVO_HAS_WEBRTC_APM)
  impl_->aec = std::make_unique<DesktopWebRtcAec>(kRate);
#else
  impl_->aec = std::make_unique<DesktopAec>(kRate);
#endif
  impl_->aec->setPlayPrebufferMs(60);
}

DesktopAudioIO::~DesktopAudioIO() {
  Stop();
}

bool DesktopAudioIO::muted() const {
  return impl_->muted.load();
}

void DesktopAudioIO::SetMuted(bool muted) {
  impl_->muted = muted;
}

void DesktopAudioIO::SetSpeakerphone(bool on) {
  impl_->speaker_on = on;
  if (!impl_->running.load()) return;
  Impl* impl = impl_.get();
  std::thread([impl]() {
    if (impl) impl->SwitchRenderDevice();
  }).detach();
}

bool DesktopAudioIO::Start(uint32_t sample_rate, uint8_t channels) {
  Stop();
  (void)channels;
  impl_->sample_rate = sample_rate == 0 ? kRate : sample_rate;

  CoInitializeEx(nullptr, COINIT_MULTITHREADED);

  if (!impl_->OpenEndpoint(eCapture, eConsole, &impl_->cap_device, &impl_->cap_client,
                           &impl_->cap_event, &impl_->cap_wfx, &impl_->cap_is_engine_pcm,
                           "capture")) {
    Stop();
    return false;
  }
  HRESULT hr = impl_->cap_client->GetService(__uuidof(IAudioCaptureClient),
                                             reinterpret_cast<void**>(&impl_->cap_capture));
  if (FAILED(hr) || !impl_->cap_capture) {
    Log("DesktopAudioIO: GetService(capture) failed (0x%08lx)\n", hr);
    Stop();
    return false;
  }

  if (!impl_->OpenEndpoint(eRender, eConsole, &impl_->render_device, &impl_->render_client,
                           &impl_->render_event, &impl_->render_wfx, &impl_->render_is_engine_pcm,
                           "render")) {
    Stop();
    return false;
  }
  hr = impl_->render_client->GetService(__uuidof(IAudioRenderClient),
                                         reinterpret_cast<void**>(&impl_->render_render));
  if (FAILED(hr) || !impl_->render_render) {
    Log("DesktopAudioIO: GetService(render) failed (0x%08lx)\n", hr);
    Stop();
    return false;
  }

  impl_->running = true;
  hr = impl_->cap_client->Start();
  if (FAILED(hr)) {
    Log("DesktopAudioIO: capture Start failed (0x%08lx)\n", hr);
    Stop();
    return false;
  }
  hr = impl_->render_client->Start();
  if (FAILED(hr)) {
    Log("DesktopAudioIO: render Start failed (0x%08lx)\n", hr);
    Stop();
    return false;
  }

  impl_->cap_thread = std::thread([this] { impl_->CaptureLoop(); });
  impl_->render_thread = std::thread([this] { impl_->RenderLoop(); });
  impl_->emit_thread = std::thread([this] { impl_->EmitLoop(); });

#if defined(NAVO_HAS_WEBRTC_APM)
  Log("DesktopAudioIO: WASAPI duplex started %u Hz mono (frame=%zu bytes, AEC3=WebRTC)\n",
      impl_->sample_rate, kFrameBytes);
#else
  Log("DesktopAudioIO: WASAPI duplex started %u Hz mono (frame=%zu bytes, AEC=suppressor)\n",
      impl_->sample_rate, kFrameBytes);
#endif
  return true;
}

bool DesktopAudioIO::StartPlaybackOnly(uint32_t sample_rate) {
  Stop(); impl_->sample_rate = sample_rate;
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (!impl_->OpenEndpoint(eRender, eConsole, &impl_->render_device, &impl_->render_client,
      &impl_->render_event, &impl_->render_wfx, &impl_->render_is_engine_pcm, "render")) { Stop(); return false; }
  HRESULT hr = impl_->render_client->GetService(__uuidof(IAudioRenderClient), reinterpret_cast<void**>(&impl_->render_render));
  if (FAILED(hr) || !impl_->render_render) { Stop(); return false; }
  impl_->running = true;
  if (FAILED(impl_->render_client->Start())) { Stop(); return false; }
  impl_->render_thread = std::thread([this] { impl_->RenderLoop(); });
  return true;
}

void DesktopAudioIO::Stop() {
  impl_->running = false;
  impl_->ReleaseWasapi();

  {
    std::lock_guard<std::mutex> lock(impl_->cap_mutex);
    impl_->cap_write = impl_->cap_read = 0;
  }
  {
    std::lock_guard<std::mutex> lock(impl_->play_mutex);
    impl_->play_write = impl_->play_read = 0;
  }
  impl_->play_primed = false;
  impl_->play_underrun_samples = 0;
  impl_->next_capture_ts_ms = 0;
  if (impl_->aec) impl_->aec->reset();
}

void DesktopAudioIO::EnqueuePlaybackPcm(const uint8_t* data, int length) {
  if (!data || length <= 0 || !impl_->running.load()) return;
  const size_t samples = static_cast<size_t>(length) / sizeof(int16_t);
  const int16_t* src = reinterpret_cast<const int16_t*>(data);
  if (samples == kFrameSamples * 2) {
    int16_t mono[kFrameSamples];
    for (size_t i = 0; i < kFrameSamples; ++i) {
      mono[i] = static_cast<int16_t>(
          (static_cast<int32_t>(src[i * 2]) + src[i * 2 + 1]) / 2);
    }
    if (impl_->aec) impl_->aec->pushFarQueued(mono, kFrameSamples);
    impl_->PushPlaySamples(mono, kFrameSamples);
    return;
  }
  if (impl_->aec && samples > 0) impl_->aec->pushFarQueued(src, samples);
  impl_->PushPlaySamples(src, samples);
}
