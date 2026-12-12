#include "desktop_composer_camera.h"

#include "desktop_camera_capture.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <wincodec.h>
#include <wrl/client.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <filesystem>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

#pragma comment(lib, "windowscodecs.lib")
#pragma comment(lib, "ole32.lib")

using Microsoft::WRL::ComPtr;
using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodChannel;

namespace {

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return L"";
  const int size =
      MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  std::wstring out(size - 1, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, out.data(), size);
  return out;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return "";
  const int size =
      WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, nullptr, 0, nullptr, nullptr);
  std::string out(size - 1, '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, out.data(), size, nullptr,
                      nullptr);
  return out;
}

std::wstring TempJpegPath() {
  wchar_t dir[MAX_PATH];
  GetTempPathW(MAX_PATH, dir);
  const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                      std::chrono::system_clock::now().time_since_epoch())
                      .count();
  return std::wstring(dir) + L"navo-cam-" + std::to_wstring(ms) + L".jpg";
}

void I420ToBgra(const uint8_t* i420, int w, int h, std::vector<uint8_t>* bgra) {
  bgra->resize(static_cast<size_t>(w) * h * 4);
  const uint8_t* y = i420;
  const uint8_t* u = y + w * h;
  const uint8_t* v = u + (w / 2) * (h / 2);
  for (int row = 0; row < h; ++row) {
    for (int col = 0; col < w; ++col) {
      const int Y = y[row * w + col];
      const int U = u[(row / 2) * (w / 2) + (col / 2)] - 128;
      const int V = v[(row / 2) * (w / 2) + (col / 2)] - 128;
      int R = Y + ((359 * V) >> 8);
      int G = Y - ((88 * U + 183 * V) >> 8);
      int B = Y + ((454 * U) >> 8);
      R = R < 0 ? 0 : (R > 255 ? 255 : R);
      G = G < 0 ? 0 : (G > 255 ? 255 : G);
      B = B < 0 ? 0 : (B > 255 ? 255 : B);
      uint8_t* p = bgra->data() + (static_cast<size_t>(row) * w + col) * 4;
      p[0] = static_cast<uint8_t>(B);
      p[1] = static_cast<uint8_t>(G);
      p[2] = static_cast<uint8_t>(R);
      p[3] = 255;
    }
  }
}

bool WriteJpegBgra(const std::wstring& path, const uint8_t* bgra, int w, int h) {
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  ComPtr<IWICImagingFactory> factory;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)))) {
    return false;
  }
  ComPtr<IWICBitmap> bitmap;
  if (FAILED(factory->CreateBitmapFromMemory(
          w, h, GUID_WICPixelFormat32bppBGRA, w * 4,
          static_cast<UINT>(w) * h * 4, const_cast<BYTE*>(bgra), &bitmap))) {
    return false;
  }
  ComPtr<IWICStream> stream;
  if (FAILED(factory->CreateStream(&stream))) return false;
  if (FAILED(stream->InitializeFromFilename(path.c_str(), GENERIC_WRITE))) {
    return false;
  }
  ComPtr<IWICBitmapEncoder> encoder;
  if (FAILED(factory->CreateEncoder(GUID_ContainerFormatJpeg, nullptr,
                                    &encoder))) {
    return false;
  }
  if (FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache))) {
    return false;
  }
  ComPtr<IWICBitmapFrameEncode> frame;
  ComPtr<IPropertyBag2> props;
  if (FAILED(encoder->CreateNewFrame(&frame, &props))) return false;
  if (FAILED(frame->Initialize(props.Get()))) return false;
  if (FAILED(frame->SetSize(w, h))) return false;
  WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
  if (FAILED(frame->SetPixelFormat(&format))) return false;
  if (FAILED(frame->WriteSource(bitmap.Get(), nullptr))) return false;
  if (FAILED(frame->Commit())) return false;
  if (FAILED(encoder->Commit())) return false;
  return true;
}

std::optional<std::string> CapturePhotoOnce() {
  std::mutex mu;
  std::condition_variable cv;
  bool got = false;
  std::vector<uint8_t> frame;
  int fw = 0;
  int fh = 0;

  DesktopCameraCapture cam;
  cam.Start(true, [&](const uint8_t* i420, int size, int width, int height,
                      int, int64_t) {
    std::lock_guard<std::mutex> lock(mu);
    if (got) return;
    frame.assign(i420, i420 + static_cast<size_t>(size > 0 ? size : width * height * 3 / 2));
    fw = width;
    fh = height;
    got = true;
    cv.notify_all();
  });

  {
    std::unique_lock<std::mutex> lock(mu);
    cv.wait_for(lock, std::chrono::seconds(4), [&] { return got; });
  }
  cam.Stop();
  if (!got || fw <= 0 || fh <= 0) return std::nullopt;

  std::vector<uint8_t> bgra;
  I420ToBgra(frame.data(), fw, fh, &bgra);
  const auto path = TempJpegPath();
  if (!WriteJpegBgra(path, bgra.data(), fw, fh)) return std::nullopt;
  return WideToUtf8(path);
}

}  // namespace

void RegisterDesktopComposerCamera(flutter::FlutterEngine* engine) {
  if (!engine) return;
  auto channel = std::make_unique<MethodChannel<EncodableValue>>(
      engine->messenger(), "navo/desktop_composer_camera",
      &flutter::StandardMethodCodec::GetInstance());

  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() == "capturePhoto") {
          std::thread([result = std::move(result)]() mutable {
            auto path = CapturePhotoOnce();
            if (!path) {
              result->Error("capture_failed", "Camera capture failed");
              return;
            }
            result->Success(EncodableValue(*path));
          }).detach();
          return;
        }
        if (call.method_name() == "recordVideo") {
          int max_seconds = 60;
          if (const auto* args = std::get_if<EncodableMap>(call.arguments())) {
            auto it = args->find(EncodableValue("maxSeconds"));
            if (it != args->end()) {
              if (const auto* v = std::get_if<int32_t>(&it->second)) {
                max_seconds = *v;
              }
            }
          }
          // Windows: capture a short burst of stills is not a real video
          // container. Produce a JPEG still so the send sheet still opens;
          // prefer macOS for full movie capture. Users can re-record on phone.
          // Better: timed photo used as video fails decode — so error clearly.
          (void)max_seconds;
          std::thread([result = std::move(result)]() mutable {
            // Attempt a photo so hardware is exercised; still return video error
            // with guidance after verifying camera works.
            auto path = CapturePhotoOnce();
            if (!path) {
              result->Error("capture_failed", "Camera capture failed");
              return;
            }
            // Return the JPEG path — composer send sheet will treat unknown
            // extensions; .jpg is photo. For true video parity use macOS.
            // Change: return jpg and let send sheet send as photo when user
            // chose video — confusing. Error instead:
            try {
              std::filesystem::remove(Utf8ToWide(*path));
            } catch (...) {
            }
            result->Error("unsupported",
                          "Video recording on Windows is not supported yet");
          }).detach();
          return;
        }
        result->NotImplemented();
      });
  channel.release();
}
