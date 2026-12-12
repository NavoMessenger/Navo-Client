#include "desktop_camera_capture.h"
#include "nv12_i420_converter.h"

#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cmath>

#pragma comment(lib, "mfplat.lib")
#pragma comment(lib, "mfreadwrite.lib")
#pragma comment(lib, "mfuuid.lib")
#pragma comment(lib, "mf.lib")

using Microsoft::WRL::ComPtr;

namespace {

class MfInit {
 public:
  MfInit() { MFStartup(MF_VERSION); }
  ~MfInit() { MFShutdown(); }
};

MfInit& EnsureMf() {
  static MfInit init;
  return init;
}


}  // namespace

DesktopCameraCapture::DesktopCameraCapture() = default;

DesktopCameraCapture::~DesktopCameraCapture() { Stop(); }

void DesktopCameraCapture::Start(bool front, FrameCallback cb) {
  Stop();
  {
    std::lock_guard<std::mutex> lock(mutex_);
    front_ = front;
    callback_ = std::move(cb);
    running_ = true;
  }
  thread_ = std::thread([this] { CaptureLoop(); });
}

void DesktopCameraCapture::Stop() {
  std::function<void()> interrupt;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    running_ = false;
    interrupt = std::move(interrupt_read_);
  }
  // Shutdown releases the device and wakes a synchronous ReadSample, including
  // a disconnected camera that would otherwise keep Stop/join blocked.
  if (interrupt) interrupt();
  if (thread_.joinable()) thread_.join();
  std::lock_guard<std::mutex> lock(mutex_);
  callback_ = nullptr;
}

void DesktopCameraCapture::SwitchCamera() {
  FrameCallback cb;
  bool next;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    cb = callback_;
    next = !front_;
  }
  if (cb) Start(next, std::move(cb));
}

namespace {
std::string CameraAttribute(IMFActivate* device, const GUID& key) {
  wchar_t* value = nullptr; UINT32 length = 0;
  if (FAILED(device->GetAllocatedString(key, &value, &length))) return {};
  const int size = WideCharToMultiByte(CP_UTF8, 0, value, static_cast<int>(length), nullptr, 0, nullptr, nullptr);
  std::string result(static_cast<size_t>(size), '\0');
  if (size > 0) WideCharToMultiByte(CP_UTF8, 0, value, static_cast<int>(length), result.data(), size, nullptr, nullptr);
  CoTaskMemFree(value); return result;
}
}
std::vector<std::pair<std::string, std::string>> DesktopCameraCapture::ListDevices() {
  const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  EnsureMf();
  std::vector<std::pair<std::string, std::string>> result;
  ComPtr<IMFAttributes> attrs;
  if (SUCCEEDED(MFCreateAttributes(&attrs, 1)) && SUCCEEDED(attrs->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE, MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID))) {
    IMFActivate** devices = nullptr; UINT32 count = 0;
    if (SUCCEEDED(MFEnumDeviceSources(attrs.Get(), &devices, &count))) {
      for (UINT32 i = 0; i < count; ++i) {
        result.emplace_back(CameraAttribute(devices[i], MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_SYMBOLIC_LINK), CameraAttribute(devices[i], MF_DEVSOURCE_ATTRIBUTE_FRIENDLY_NAME));
        devices[i]->Release();
      }
      CoTaskMemFree(devices);
    }
  }
  attrs.Reset();
  if (SUCCEEDED(com)) CoUninitialize();
  return result;
}
void DesktopCameraCapture::SetDeviceId(const std::string& id) {
  std::lock_guard<std::mutex> lock(mutex_); device_id_ = id;
}

void DesktopCameraCapture::CaptureLoop() {
  // COM initialization is per-thread; the platform thread's apartment does
  // not carry into this capture worker. Release MF objects before uninitializing.
  struct ComApartment {
    HRESULT status = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    ~ComApartment() { if (SUCCEEDED(status)) CoUninitialize(); }
  } apartment;
  if (FAILED(apartment.status)) return;
  EnsureMf();
  HRESULT hr = S_OK;
  ComPtr<IMFAttributes> attrs;
  hr = MFCreateAttributes(&attrs, 1);
  if (FAILED(hr)) return;
  hr = attrs->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE,
                      MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID);
  if (FAILED(hr)) return;

  IMFActivate** devices = nullptr;
  UINT32 count = 0;
  hr = MFEnumDeviceSources(attrs.Get(), &devices, &count);
  if (FAILED(hr) || count == 0) return;

  std::string requested;
  { std::lock_guard<std::mutex> lock(mutex_); requested = device_id_; }
  UINT32 index = 0;
  bool found = requested.empty();
  for (UINT32 i = 0; !found && i < count; ++i) {
    if (CameraAttribute(devices[i], MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_SYMBOLIC_LINK) == requested) { index = i; found = true; }
  }
  if (!found) {
    for (UINT32 i = 0; i < count; ++i) devices[i]->Release();
    CoTaskMemFree(devices); return;
  }
  ComPtr<IMFMediaSource> source;
  hr = devices[index]->ActivateObject(IID_PPV_ARGS(&source));
  for (UINT32 i = 0; i < count; ++i) devices[i]->Release();
  CoTaskMemFree(devices);
  if (FAILED(hr)) return;

  struct SourceShutdown {
    ComPtr<IMFMediaSource> source;
    ~SourceShutdown() { source->Shutdown(); }
  } shutdown{source};
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!running_) return;
    interrupt_read_ = [source] { source->Shutdown(); };
  }

  ComPtr<IMFSourceReader> reader;
  hr = MFCreateSourceReaderFromMediaSource(source.Get(), nullptr, &reader);
  if (FAILED(hr)) return;

  // Prefer NV12.
  ComPtr<IMFMediaType> type;
  hr = MFCreateMediaType(&type);
  if (SUCCEEDED(hr)) {
    type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12);
    MFSetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, target_w_, target_h_);
    reader->SetCurrentMediaType((DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, nullptr,
                                type.Get());
  }

  std::vector<uint8_t> i420;
  while (true) {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (!running_) break;
    }
    DWORD stream = 0;
    DWORD flags = 0;
    LONGLONG ts = 0;
    ComPtr<IMFSample> sample;
    hr = reader->ReadSample((DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, 0, &stream,
                            &flags, &ts, &sample);
    if (FAILED(hr)) break;
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    if (!sample) continue;

    ComPtr<IMFMediaBuffer> buffer;
    hr = sample->ConvertToContiguousBuffer(&buffer);
    if (FAILED(hr)) continue;
    BYTE* data = nullptr;
    DWORD max_len = 0, cur_len = 0;
    hr = buffer->Lock(&data, &max_len, &cur_len);
    if (FAILED(hr)) continue;

    ComPtr<IMFMediaType> cur;
    reader->GetCurrentMediaType((DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, &cur);
    UINT32 w = target_w_, h = target_h_;
    if (cur) MFGetAttributeSize(cur.Get(), MF_MT_FRAME_SIZE, &w, &h);
    GUID subtype{};
    UINT32 raw_stride = w;
    if (cur) cur->GetUINT32(MF_MT_DEFAULT_STRIDE, &raw_stride);
    const bool nv12 = cur && SUCCEEDED(cur->GetGUID(MF_MT_SUBTYPE, &subtype)) &&
                      subtype == MFVideoFormat_NV12;
    const bool converted = nv12 && ConvertNv12ToI420(
        data, cur_len, static_cast<int>(w), static_cast<int>(h),
        static_cast<int32_t>(raw_stride), target_w_, target_h_, &i420);
    buffer->Unlock();
    if (!converted) continue;

    FrameCallback cb;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      cb = callback_;
    }
    if (cb) {
      const int64_t ts_ms = ts / 10000;
      cb(i420.data(), static_cast<int>(i420.size()), target_w_, target_h_, 0, ts_ms);
    }
  }
}
