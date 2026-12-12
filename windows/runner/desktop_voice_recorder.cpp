#include "desktop_voice_recorder.h"

#include <windows.h>
#include <mmsystem.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <stdexcept>
#include <string>
#include <vector>

#pragma comment(lib, "winmm.lib")

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodChannel;
using flutter::MethodResult;

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return L"";
  const int size = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  std::wstring out(static_cast<size_t>(size - 1), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, out.data(), size);
  return out;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return "";
  const int size =
      WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, nullptr, 0, nullptr, nullptr);
  std::string out(static_cast<size_t>(size - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, out.data(), size, nullptr, nullptr);
  return out;
}

class WaveVoiceRecorder {
 public:
  static WaveVoiceRecorder& Instance() {
    static WaveVoiceRecorder instance;
    return instance;
  }

  bool Prepare() {
    // Unpackaged Win32 apps rely on the OS microphone privacy toggle; waveIn
    // availability is the practical check.
    const UINT devices = waveInGetNumDevs();
    return devices > 0;
  }

  void Start(const std::string& path_utf8) {
    Stop(true);
    {
      std::lock_guard<std::mutex> lock(mutex_);
      path_ = Utf8ToWide(path_utf8);
      pcm_.clear();
      peak_level_ = 0;
      recording_ = true;
    }

    WAVEFORMATEX format{};
    format.wFormatTag = WAVE_FORMAT_PCM;
    format.nChannels = 1;
    format.nSamplesPerSec = 48000;
    format.wBitsPerSample = 16;
    format.nBlockAlign = format.nChannels * format.wBitsPerSample / 8;
    format.nAvgBytesPerSec = format.nSamplesPerSec * format.nBlockAlign;

    HWAVEIN wave = nullptr;
    MMRESULT mm = waveInOpen(&wave, WAVE_MAPPER, &format,
                             reinterpret_cast<DWORD_PTR>(&WaveInCallback),
                             reinterpret_cast<DWORD_PTR>(this), CALLBACK_FUNCTION);
    if (mm != MMSYSERR_NOERROR) {
      recording_ = false;
      throw std::runtime_error("waveInOpen failed");
    }

    {
      std::lock_guard<std::mutex> lock(mutex_);
      wave_in_ = wave;
    }

    constexpr DWORD kBufferBytes = 48000 * 2 / 5;  // 200ms
    for (int i = 0; i < 4; ++i) {
      buffers_[i].assign(kBufferBytes, 0);
      headers_[i] = {};
      headers_[i].lpData = reinterpret_cast<LPSTR>(buffers_[i].data());
      headers_[i].dwBufferLength = kBufferBytes;
      mm = waveInPrepareHeader(wave, &headers_[i], sizeof(WAVEHDR));
      if (mm != MMSYSERR_NOERROR) {
        Stop(true);
        throw std::runtime_error("waveInPrepareHeader failed");
      }
      mm = waveInAddBuffer(wave, &headers_[i], sizeof(WAVEHDR));
      if (mm != MMSYSERR_NOERROR) {
        Stop(true);
        throw std::runtime_error("waveInAddBuffer failed");
      }
    }

    mm = waveInStart(wave);
    if (mm != MMSYSERR_NOERROR) {
      Stop(true);
      throw std::runtime_error("waveInStart failed");
    }
  }

  std::string Stop(bool delete_file) {
    HWAVEIN wave = nullptr;
    std::wstring path;
    std::vector<uint8_t> pcm;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      recording_ = false;
      wave = wave_in_;
      wave_in_ = nullptr;
      path.swap(path_);
      pcm.swap(pcm_);
    }

    if (wave != nullptr) {
      waveInStop(wave);
      waveInReset(wave);
      for (auto& header : headers_) {
        if (header.lpData != nullptr) {
          waveInUnprepareHeader(wave, &header, sizeof(WAVEHDR));
          header = {};
        }
      }
      waveInClose(wave);
    }

    if (delete_file) {
      std::error_code ec;
      if (!path.empty()) std::filesystem::remove(path, ec);
      return {};
    }
    if (path.empty()) return {};
    WriteWav(path, pcm);
    return WideToUtf8(path);
  }

  double PeakLevel() { return peak_level_.load(); }

 private:
  static void CALLBACK WaveInCallback(HWAVEIN, UINT msg, DWORD_PTR instance,
                                      DWORD_PTR param1, DWORD_PTR) {
    if (msg != WIM_DATA) return;
    auto* self = reinterpret_cast<WaveVoiceRecorder*>(instance);
    auto* header = reinterpret_cast<WAVEHDR*>(param1);
    if (!self || !header) return;
    self->OnBuffer(header);
  }

  void OnBuffer(WAVEHDR* header) {
    HWAVEIN wave = nullptr;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (!recording_ || wave_in_ == nullptr) return;
      wave = wave_in_;
      if (header->dwBytesRecorded > 0) {
        const auto* data = reinterpret_cast<const uint8_t*>(header->lpData);
        pcm_.insert(pcm_.end(), data, data + header->dwBytesRecorded);
        double peak = 0;
        for (DWORD i = 0; i + 1 < header->dwBytesRecorded; i += 2) {
          const auto sample = static_cast<int16_t>(
              static_cast<uint16_t>(data[i]) |
              (static_cast<uint16_t>(data[i + 1]) << 8));
          peak = (std::max)(peak, std::abs(static_cast<double>(sample)) / 32768.0);
        }
        peak_level_ = peak;
      }
    }
    header->dwBytesRecorded = 0;
    if (wave != nullptr) {
      waveInAddBuffer(wave, header, sizeof(WAVEHDR));
    }
  }

  static void WriteWav(const std::wstring& path, const std::vector<uint8_t>& pcm) {
    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    if (!out) throw std::runtime_error("failed to open wav output");

    const uint32_t sample_rate = 48000;
    const uint16_t channels = 1;
    const uint16_t bits = 16;
    const uint32_t byte_rate = sample_rate * channels * bits / 8;
    const uint16_t block_align = channels * bits / 8;
    const uint32_t data_size = static_cast<uint32_t>(pcm.size());
    const uint32_t riff_size = 36 + data_size;

    out.write("RIFF", 4);
    out.write(reinterpret_cast<const char*>(&riff_size), 4);
    out.write("WAVE", 4);
    out.write("fmt ", 4);
    const uint32_t fmt_size = 16;
    const uint16_t audio_format = 1;  // PCM
    out.write(reinterpret_cast<const char*>(&fmt_size), 4);
    out.write(reinterpret_cast<const char*>(&audio_format), 2);
    out.write(reinterpret_cast<const char*>(&channels), 2);
    out.write(reinterpret_cast<const char*>(&sample_rate), 4);
    out.write(reinterpret_cast<const char*>(&byte_rate), 4);
    out.write(reinterpret_cast<const char*>(&block_align), 2);
    out.write(reinterpret_cast<const char*>(&bits), 2);
    out.write("data", 4);
    out.write(reinterpret_cast<const char*>(&data_size), 4);
    if (!pcm.empty()) {
      out.write(reinterpret_cast<const char*>(pcm.data()),
                static_cast<std::streamsize>(pcm.size()));
    }
  }

  std::mutex mutex_;
  HWAVEIN wave_in_ = nullptr;
  WAVEHDR headers_[4]{};
  std::vector<uint8_t> buffers_[4];
  std::vector<uint8_t> pcm_;
  std::wstring path_;
  std::atomic<bool> recording_{false};
  std::atomic<double> peak_level_{0};
};

void HandleVoiceCall(const flutter::MethodCall<EncodableValue>& call,
                     std::unique_ptr<MethodResult<EncodableValue>> result) {
  auto& recorder = WaveVoiceRecorder::Instance();
  try {
    if (call.method_name() == "isSupported") {
      result->Success(EncodableValue(true));
      return;
    }
    if (call.method_name() == "prepare") {
      result->Success(EncodableValue(recorder.Prepare()));
      return;
    }
    if (call.method_name() == "start") {
      const auto* args = std::get_if<EncodableMap>(call.arguments());
      if (!args) {
        result->Error("invalid_arguments", "path is required");
        return;
      }
      auto it = args->find(EncodableValue("path"));
      if (it == args->end()) {
        result->Error("invalid_arguments", "path is required");
        return;
      }
      const auto* path = std::get_if<std::string>(&it->second);
      if (!path || path->empty()) {
        result->Error("invalid_arguments", "path is required");
        return;
      }
      // Prefer .wav on Windows (PCM capture); rewrite extension if Dart sent .m4a.
      std::string out = *path;
      const auto dot = out.find_last_of('.');
      if (dot == std::string::npos) {
        out += ".wav";
      } else {
        out.replace(dot, std::string::npos, ".wav");
      }
      recorder.Start(out);
      result->Success();
      return;
    }
    if (call.method_name() == "peakLevel") {
      result->Success(EncodableValue(recorder.PeakLevel()));
      return;
    }
    if (call.method_name() == "stop") {
      result->Success(EncodableValue(recorder.Stop(false)));
      return;
    }
    if (call.method_name() == "cancel") {
      recorder.Stop(true);
      result->Success();
      return;
    }
    result->NotImplemented();
  } catch (const std::exception& ex) {
    result->Error("record_failed", ex.what());
  }
}

}  // namespace

void RegisterDesktopVoiceRecorder(flutter::FlutterEngine* engine) {
  if (!engine) return;
  auto channel = std::make_unique<MethodChannel<EncodableValue>>(
      engine->messenger(), "navo/voice_recorder",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const auto& call, auto result) { HandleVoiceCall(call, std::move(result)); });
  channel.release();
}
