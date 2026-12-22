#include "../../native/call_media/owned_rtc_servers.h"
#include "../../native/call_media/video_frame_dimensions.h"
#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <flutter/texture_registrar.h>

#include <windows.h>
#include <mmsystem.h>

#include <atomic>
#include <algorithm>
#include <cmath>
#include <cctype>
#include <condition_variable>
#include <chrono>
#include <cstring>
#include <deque>
#include <functional>
#include <future>
#include <exception>
#include <memory>
#include <mutex>
#include <optional>
#include <regex>
#include <stdexcept>
#include <string>
#include <system_error>
#include <thread>
#include <unordered_map>
#include <vector>

#include "desktop_camera_capture.h"
#include "call_video_texture.h"
#include "desktop_audio_io.h"
#include "group_screen_preview.h"

#if __has_include("ntgcalls/ntgcalls.h")
#include "ntgcalls/ntgcalls.h"
#define NAVO_HAS_NTGCALLS 1
#elif __has_include("ntgcalls/include/ntgcalls.h")
#include "ntgcalls/include/ntgcalls.h"
#define NAVO_HAS_NTGCALLS 1
#else
#define NAVO_HAS_NTGCALLS 0
#endif

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

bool HandleRingtone(const flutter::MethodCall<EncodableValue>& call,
                    flutter::MethodResult<EncodableValue>& result) {
  const auto& method = call.method_name();
  if (method != "startRingtone" && method != "stopRingtone") return false;

  // PlaySound borrows this memory until asynchronous playback stops.
  static std::vector<uint8_t> audio;
  if (!audio.empty()) {
    if (!PlaySoundW(nullptr, nullptr, 0)) {
      result.Error("call_ringtone", "Unable to stop ringtone");
      return true;
    }
    audio.clear();
  }
  if (method == "stopRingtone") {
    result.Success();
    return true;
  }

  const auto* args = call.arguments()
                         ? std::get_if<EncodableMap>(call.arguments())
                         : nullptr;
  const auto* bytes = args && args->count(EncodableValue("audio"))
                          ? std::get_if<std::vector<uint8_t>>(
                                &args->at(EncodableValue("audio")))
                          : nullptr;
  if (!bytes || bytes->size() < 44) {
    result.Error("call_ringtone", "Missing ringtone audio");
    return true;
  }
  audio = *bytes;
  if (!PlaySoundW(reinterpret_cast<LPCWSTR>(audio.data()), nullptr,
                  SND_MEMORY | SND_ASYNC | SND_LOOP | SND_NODEFAULT)) {
    audio.clear();
    result.Error("call_ringtone", "Unable to play ringtone");
    return true;
  }
  result.Success();
  return true;
}

struct AttachedCallTexture {
  int64_t id;
  std::string role;
  std::weak_ptr<CallVideoTexture> texture;
};

std::mutex g_attached_call_texture_mutex;
std::vector<AttachedCallTexture> g_attached_call_textures;

void RegisterAttachedCallTexture(const std::string& role,
                                 const std::shared_ptr<CallVideoTexture>& texture) {
  std::lock_guard<std::mutex> lock(g_attached_call_texture_mutex);
  g_attached_call_textures.push_back(
      {texture->texture_id(), role, std::weak_ptr<CallVideoTexture>(texture)});
}

void UnregisterAttachedCallTexture(int64_t id) {
  std::lock_guard<std::mutex> lock(g_attached_call_texture_mutex);
  g_attached_call_textures.erase(
      std::remove_if(g_attached_call_textures.begin(), g_attached_call_textures.end(),
                     [id](const auto& entry) { return entry.id == id; }),
      g_attached_call_textures.end());
}

void BroadcastAttachedCallFrame(const char* role, const uint8_t* data, int size,
                                int width, int height, int rotation) {
  std::vector<std::shared_ptr<CallVideoTexture>> targets;
  {
    std::lock_guard<std::mutex> lock(g_attached_call_texture_mutex);
    for (auto it = g_attached_call_textures.begin();
         it != g_attached_call_textures.end();) {
      auto texture = it->texture.lock();
      if (!texture) {
        it = g_attached_call_textures.erase(it);
        continue;
      }
      if (it->role == role) targets.push_back(std::move(texture));
      ++it;
    }
  }
  for (const auto& texture : targets) {
    texture->UpdateI420(data, size, width, height, rotation);
  }
}

}  // namespace

namespace {

class CallMediaViewAttachment : public flutter::Plugin {
 public:
  explicit CallMediaViewAttachment(flutter::PluginRegistrarWindows* registrar)
      : channel_(registrar->messenger(), "navo/call_media_view",
                 &flutter::StandardMethodCodec::GetInstance()),
        textures_(registrar->texture_registrar()) {
    channel_.SetMethodCallHandler(
        [this](const auto& call, auto result) { Handle(call, std::move(result)); });
  }

  ~CallMediaViewAttachment() {
    for (const auto& entry : owned_) UnregisterAttachedCallTexture(entry.first);
    owned_.clear();
  }

 private:

  void Handle(const flutter::MethodCall<EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
    if (call.method_name() == "createVideoTexture") {
      std::string role = "remote";
      if (const auto* map = std::get_if<EncodableMap>(call.arguments())) {
        const auto it = map->find(EncodableValue("role"));
        if (it != map->end()) {
          if (const auto* value = std::get_if<std::string>(&it->second)) role = *value;
        }
      }
      auto texture = std::make_shared<CallVideoTexture>(textures_);
      const auto id = texture->texture_id();
      owned_[id] = texture;
      RegisterAttachedCallTexture(role, texture);
      result->Success(EncodableValue(id));
      return;
    }
    if (call.method_name() == "disposeVideoTexture") {
      int64_t id = -1;
      if (const auto* map = std::get_if<EncodableMap>(call.arguments())) {
        const auto it = map->find(EncodableValue("textureId"));
        if (it != map->end()) {
          if (const auto* value = std::get_if<int64_t>(&it->second)) id = *value;
          if (const auto* value = std::get_if<int32_t>(&it->second)) id = *value;
        }
      }
      UnregisterAttachedCallTexture(id);
      owned_.erase(id);
      result->Success();
      return;
    }
    result->NotImplemented();
  }

  flutter::MethodChannel<EncodableValue> channel_;
  flutter::TextureRegistrar* textures_;
  std::unordered_map<int64_t, std::shared_ptr<CallVideoTexture>> owned_;
};

}  // namespace

void RegisterWindowsCallMediaView(flutter::FlutterEngine* engine) {
  if (!engine) return;
  auto* registrar = flutter::PluginRegistrarManager::GetInstance()
                        ->GetRegistrar<flutter::PluginRegistrarWindows>(
                            engine->GetRegistrarForPlugin("NavoCallMediaView"));
  registrar->AddPlugin(std::make_unique<CallMediaViewAttachment>(registrar));
}

#if NAVO_HAS_NTGCALLS

#include "../../native/call_media/ntg_results.h"

namespace {

struct SyncWaitState {
  std::mutex mutex;
  std::condition_variable cv;
  bool done = false;
  int errorCode = 0;
  std::string errorMessage;
};

struct SyncCallbackContext {
  std::shared_ptr<SyncWaitState> state;
  std::shared_ptr<navo::NtgOutput> output;
  int errorCode = 0;
  char* errorMessage = nullptr;

  static void OnDone(void* userData) {
    std::unique_ptr<SyncCallbackContext> self(
        static_cast<SyncCallbackContext*>(userData));
    auto state = self->state;
    const int errorCode = self->errorCode;
    const std::string errorMessage = self->errorMessage ? self->errorMessage : "";
    if (self->errorMessage) ntg_navo_release_error(self->errorMessage);
    {
      std::lock_guard<std::mutex> lock(state->mutex);
      state->errorCode = errorCode;
      state->errorMessage = errorMessage;
      state->done = true;
    }
    state->cv.notify_one();
  }

  ntg_async_struct Make() {
    return ntg_async_struct{this, &errorCode, &errorMessage, &OnDone};
  }
};

void RunSync(const char* operation, const std::function<int(ntg_async_struct)>& fn,
             bool booleanResult = false,
             std::shared_ptr<navo::NtgOutput> output = nullptr) {
  const auto timeout = std::chrono::seconds(8);
  auto state = std::make_shared<SyncWaitState>();
  auto* context = new SyncCallbackContext();
  context->state = state;
  context->output = std::move(output);
  const int rc = fn(context->Make());
  if (rc != 0) {
    // A synchronous rejection doesn't schedule the completion callback.
    context->errorCode = rc;
    SyncCallbackContext::OnDone(context);
  }
  std::unique_lock<std::mutex> lock(state->mutex);
  if (!state->cv.wait_for(lock, timeout, [&] { return state->done; })) {
    // Do not delete `context`: ntgcalls still owns its raw pointer.  A late
    // callback will safely release it; a permanently wedged native operation
    // costs one tiny context instead of causing a UAF or blocking forever.
    throw std::runtime_error(std::string("ntgcalls ") + operation + " timed out");
  }
  if (state->errorCode != 0 && !(booleanResult && state->errorCode == 1)) {
    const std::string message = state->errorMessage.empty()
                                    ? "ntgcalls call failed: " +
                                          std::to_string(state->errorCode)
                                    : state->errorMessage;
    throw std::runtime_error(message);
  }
}

// Serializes ntgcalls C API use (mic/camera/signaling/stop). Concurrent
// ntg_send_external_frame + ntg_destroy was crashing after CONNECTED.
class NtgSendQueue {
 public:
  void Start() {
    std::lock_guard<std::mutex> lock(mu_);
    if (thr_.joinable()) return;
    stop_ = false;
    thr_ = std::thread([this] { Loop(); });
  }

  void Shutdown() {
    {
      std::lock_guard<std::mutex> lock(mu_);
      stop_ = true;
    }
    cv_.notify_all();
    if (thr_.joinable()) thr_.join();
    std::lock_guard<std::mutex> lock(mu_);
    jobs_.clear();
  }

  void Post(std::function<void()> job) {
    {
      std::lock_guard<std::mutex> lock(mu_);
      if (stop_ || !thr_.joinable()) return;
      jobs_.push_back(std::move(job));
    }
    cv_.notify_one();
  }

 private:
  void Loop() {
    for (;;) {
      std::function<void()> job;
      {
        std::unique_lock<std::mutex> lock(mu_);
        cv_.wait(lock, [&] { return stop_ || !jobs_.empty(); });
        if (stop_ && jobs_.empty()) return;
        job = std::move(jobs_.front());
        jobs_.pop_front();
      }
      try {
        job();
      } catch (...) {
      }
    }
  }

  std::mutex mu_;
  std::condition_variable cv_;
  std::deque<std::function<void()>> jobs_;
  std::thread thr_;
  bool stop_ = false;
};

static ntg_audio_description_struct ExternalAudioDesc() {
  return ntg_audio_description_struct{NTG_EXTERNAL, (char*)"", 48000, 1, true};
}

class CallMediaHost {
 public:
  explicit CallMediaHost(flutter::PluginRegistrarWindows* registrar, bool group = false)
      : methods_(registrar->messenger(), group ? "navo/group_call_media" : "navo/call_media",
                 &flutter::StandardMethodCodec::GetInstance()),
        events_(registrar->messenger(), group ? "navo/group_call_media/events" : "navo/call_media/events",
                &flutter::StandardMethodCodec::GetInstance()),
        textures_(registrar->texture_registrar()), group_mode_(group) {
    // Own message-only HWND so PostMessage always lands on a WndProc we control.
    // (Top-level Flutter window proc hopping is unreliable across embedder versions.)
    task_hwnd_ = CreateTaskWindow();
    if (!task_hwnd_) {
      fprintf(stderr, "CallMedia: CreateTaskWindow failed (%lu)\n", GetLastError());
    }

    methods_.SetMethodCallHandler(
        [this](const auto& call, auto result) { Handle(call, std::move(result)); });
    events_.SetStreamHandler(
        std::make_unique<flutter::StreamHandlerFunctions<EncodableValue>>(
            [this](const EncodableValue*, auto&& events) {
              sink_ = std::move(events);
              return nullptr;
            },
            [this](const EncodableValue*) {
              sink_.reset();
              return nullptr;
            }));
  }

  ~CallMediaHost() {
    {
      std::lock_guard<std::mutex> queue_lock(worker_queue_mutex_);
      worker_stopping_ = true;
    }
    worker_queue_ready_.notify_all();
    if (worker_thread_.joinable()) worker_thread_.join();
    // Flutter engine destruction is the last-resort path when Dart could not
    // issue an orderly stop. Never leave ntgcalls callbacks/threads alive past
    // the host object's native mutexes.
    try {
      std::lock_guard<std::mutex> worker_lock(worker_mutex_);
      Stop();
    } catch (...) {
    }
    if (task_hwnd_) {
      // Posted closures own event buffers and method replies. The window
      // cannot dispatch them after teardown and Windows only frees the MSG.
      MSG pending{};
      while (PeekMessageW(&pending, task_hwnd_, kWmPostTask, kWmPostTask, PM_REMOVE)) {
        if (pending.message == WM_QUIT) {
          PostQuitMessage(static_cast<int>(pending.wParam));
          break;
        }
        delete reinterpret_cast<std::function<void()>*>(pending.lParam);
      }
      DestroyWindow(task_hwnd_);
      task_hwnd_ = nullptr;
    }
  }

 private:
  static constexpr size_t kMaxPendingWork = 16;

  bool HasWorkerCapacity(bool urgent = false) {
    std::lock_guard<std::mutex> lock(worker_queue_mutex_);
    if (worker_stopping_) return false;
    if (worker_retired_) {
      // WorkerLoop has released the queue lock for the last time.
      worker_thread_.join();
      worker_retired_ = false;
    }
    if (!worker_thread_.joinable()) {
      // A client that never starts a call should not retain a native worker.
      try {
        worker_thread_ = std::thread([this] { WorkerLoop(); });
      } catch (const std::system_error& error) {
        fprintf(stderr, "CallMedia: worker unavailable (%d)\n", error.code().value());
        return false;
      }
    }
    // Reserve a few slots so an end-call request can still be queued when
    // ordinary media controls have filled the queue.
    const size_t limit = urgent ? kMaxPendingWork : kMaxPendingWork - 4;
    if (worker_queue_.size() >= limit) return false;
    // Reserve the gap between the platform thread's check and EnqueueWork.
    ++worker_reservations_;
    return true;
  }

  void EnqueueWork(std::packaged_task<void()> task) {
    {
      std::lock_guard<std::mutex> lock(worker_queue_mutex_);
      --worker_reservations_;
      worker_queue_.emplace_back(std::move(task));
    }
    worker_queue_ready_.notify_one();
  }

  void WorkerLoop() {
    for (;;) {
      std::packaged_task<void()> task;
      {
        std::unique_lock<std::mutex> lock(worker_queue_mutex_);
        const auto ready = [this] { return worker_stopping_ || !worker_queue_.empty(); };
        if (NtgAlive()) {
          worker_queue_ready_.wait(lock, ready);
        } else if (!worker_queue_ready_.wait_for(lock, std::chrono::seconds(30), ready)) {
          if (worker_reservations_ != 0) continue;
          worker_retired_ = true;
          return;
        }
        if (worker_queue_.empty()) return;
        task = std::move(worker_queue_.front());
        worker_queue_.pop_front();
      }
      task();
    }
  }

  static constexpr UINT kWmPostTask = WM_APP + 0x4e54;  // 'NT'

  static LRESULT CALLBACK TaskWndProc(HWND hwnd, UINT message, WPARAM wparam,
                                      LPARAM lparam) {
    if (message == kWmPostTask) {
      auto* task = reinterpret_cast<std::function<void()>*>(lparam);
      if (task) {
        (*task)();
        delete task;
      }
      return 0;
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
  }

  static HWND CreateTaskWindow() {
    static const wchar_t* kClass = L"NavoCallMediaTaskWindow";
    static bool registered = false;
    if (!registered) {
      WNDCLASSW wc{};
      wc.lpfnWndProc = TaskWndProc;
      wc.hInstance = GetModuleHandleW(nullptr);
      wc.lpszClassName = kClass;
      if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        return nullptr;
      }
      registered = true;
    }
    return CreateWindowExW(0, kClass, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr,
                           GetModuleHandleW(nullptr), nullptr);
  }

  // |allow_inline_fallback|: method replies must complete; events may drop.
  void RunOnPlatformThread(std::function<void()> task, bool allow_inline_fallback) {
    if (!task_hwnd_) {
      fprintf(stderr, "CallMedia: no task HWND for platform-thread hop\n");
      if (allow_inline_fallback) task();
      return;
    }
    auto* heap_task = new std::function<void()>(std::move(task));
    if (PostMessageW(task_hwnd_, kWmPostTask, 0, reinterpret_cast<LPARAM>(heap_task))) {
      return;
    }
    fprintf(stderr, "CallMedia: PostMessage failed (%lu)\n", GetLastError());
    if (allow_inline_fallback) {
      (*heap_task)();
    }
    delete heap_task;
  }

  void Emit(EncodableMap event) {
    event[EncodableValue("session")] = EncodableValue(group_mode_ ? group_session_ : direct_session_);
    RunOnPlatformThread(
        [this, event = std::move(event)]() mutable {
          if (!sink_) return;
          sink_->Success(EncodableValue(std::move(event)));
        },
        /*allow_inline_fallback=*/false);
  }

  void PublishDirectVideoSize(const char* role, int width, int height,
                              int rotation, size_t bytes) {
    if (group_mode_) return;
    auto size = direct_video_dimensions_.Observe(direct_session_,
        std::strcmp(role, "local") == 0, width, height, rotation, bytes);
    if (!size) return;
    Emit({{EncodableValue("type"), EncodableValue("videoSize")},
          {EncodableValue("role"), EncodableValue(role)},
          {EncodableValue("width"), EncodableValue(size->width)},
          {EncodableValue("height"), EncodableValue(size->height)}});
  }

  void EmitVideoSize(const char* role, const std::shared_ptr<CallVideoTexture>& tex) {
    if (!tex || tex->width() <= 0 || tex->height() <= 0) return;
    EncodableMap map;
    map[EncodableValue("type")] = EncodableValue("videoSize");
    map[EncodableValue("role")] = EncodableValue(role);
    if (group_mode_) { map[EncodableValue("endpoint")] = EncodableValue(role); map[EncodableValue("textureId")] = EncodableValue(tex->texture_id()); }
    map[EncodableValue("width")] = EncodableValue(tex->width());
    map[EncodableValue("height")] = EncodableValue(tex->height());
    Emit(std::move(map));
  }

  // std::function requires copyable callables; wrap unique_ptr results in shared_ptr.
  using MethodResultPtr =
      std::shared_ptr<flutter::MethodResult<EncodableValue>>;

  static MethodResultPtr ShareResult(
      std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
    return MethodResultPtr(std::move(result));
  }

  void ReplySuccess(std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
    auto shared = ShareResult(std::move(result));
    RunOnPlatformThread([shared]() { shared->Success(); },
                        /*allow_inline_fallback=*/true);
  }

  void ReplySuccess(std::unique_ptr<flutter::MethodResult<EncodableValue>> result,
                    EncodableValue value) {
    auto shared = ShareResult(std::move(result));
    RunOnPlatformThread(
        [shared, value = std::move(value)]() mutable { shared->Success(value); },
        /*allow_inline_fallback=*/true);
  }

  void ReplyError(std::unique_ptr<flutter::MethodResult<EncodableValue>> result,
                  const std::string& code,
                  const std::string& message) {
    auto shared = ShareResult(std::move(result));
    RunOnPlatformThread([shared, code, message]() { shared->Error(code, message); },
                        /*allow_inline_fallback=*/true);
  }

  void ReplyNotImplemented(
      std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
    auto shared = ShareResult(std::move(result));
    RunOnPlatformThread([shared]() { shared->NotImplemented(); },
                        /*allow_inline_fallback=*/true);
  }

  bool NtgAlive() {
    // Native reconfiguration can join a capture thread while CallNtg holds
    // ntg_mu_. A frame callback must never wait for that same control lock.
    return ntg_.load() != 0;
  }

  static void OnSignaling(uintptr_t handle, int64_t, uint8_t* buffer, int size, void* userData) {
    auto* self = static_cast<CallMediaHost*>(userData);
    if (!self || !buffer || size <= 0) return;
    if (!self->NtgAlive() || self->ntg_ != handle) return;
    std::vector<uint8_t> bytes(buffer, buffer + size);
    EncodableMap map;
    map[EncodableValue("type")] = EncodableValue("signaling");
    map[EncodableValue("data")] = EncodableValue(bytes);
    self->Emit(std::move(map));
  }

  static void OnConnection(uintptr_t handle, int64_t, ntg_network_info_struct info, void* userData) {
    auto* self = static_cast<CallMediaHost*>(userData);
    if (!self || !self->NtgAlive() || self->ntg_ != handle) return;
    const char* state = "UNKNOWN";
    switch (info.state) {
      case NTG_STATE_CONNECTING:
        state = "CONNECTING";
        break;
      case NTG_STATE_CONNECTED:
        state = "CONNECTED";
        // Start-time unmute often fails while still CONNECTING; retry once up.
        if (info.kind == NTG_KIND_NORMAL && self->want_unmuted_.load()) {
          self->ntg_send_queue_.Start();
          self->ntg_send_queue_.Post([self]() {
            uintptr_t ntg = 0;
            int64_t chat = 0;
            {
              std::lock_guard<std::mutex> lock(self->ntg_mu_);
              ntg = self->ntg_;
              chat = self->chat_id_;
            }
            if (ntg == 0 || !self->want_unmuted_.load()) return;
            try {
              self->CallNtg("ntg_unmute(connected)", [&](ntg_async_struct f) {
                return ntg_unmute(ntg, chat, f);
              });
            } catch (const std::exception& ex) {
              fprintf(stderr, "CallMedia: ntg_unmute(connected) ignored: %s\n", ex.what());
            }
          });
        }
        break;
      case NTG_STATE_TIMEOUT:
        state = "TIMEOUT";
        break;
      case NTG_STATE_FAILED:
        state = "FAILED";
        break;
      case NTG_STATE_CLOSED:
        state = "CLOSED";
        break;
    }
    EncodableMap map;
    map[EncodableValue("type")] = EncodableValue(self->group_mode_ && info.kind == NTG_KIND_PRESENTATION ? "presentationState" : "state");
    std::string state_text = state;
    if (self->group_mode_) std::transform(state_text.begin(), state_text.end(), state_text.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    map[EncodableValue("state")] = EncodableValue(state_text);
    self->Emit(std::move(map));
  }

  static void OnRemoteSource(uintptr_t handle, int64_t, ntg_remote_source_struct source,
                             void* userData) {
    auto* self = static_cast<CallMediaHost*>(userData);
    if (!self || self->group_mode_ ||
        (source.device != NTG_STREAM_CAMERA && source.device != NTG_STREAM_SCREEN)) return;
    std::lock_guard<std::mutex> frame_lock(self->remote_frame_mutex_);
    if (!self->NtgAlive() || self->ntg_ != handle ||
        !self->direct_video_dimensions_.SetRemoteActive(self->direct_session_,
            source.device == NTG_STREAM_SCREEN, source.state == NTG_ACTIVE)) return;
    std::shared_ptr<CallVideoTexture> tex;
    {
      std::lock_guard<std::mutex> lock(self->texture_mutex_);
      tex = self->remote_texture_;
    }
    const uint8_t black[] = {16, 16, 16, 16, 128, 128};
    if (tex) tex->UpdateI420(black, 6, 2, 2, 0);
    BroadcastAttachedCallFrame("remote", black, 6, 2, 2, 0);
    self->Emit({{EncodableValue("type"), EncodableValue("remoteVideoStopped")}});
  }

  static void OnFrames(uintptr_t handle, int64_t, ntg_stream_mode_enum mode,
                       ntg_stream_device_enum device, ntg_frame_struct* frames,
                       uint64_t count, void* userData) {
    auto* self = static_cast<CallMediaHost*>(userData);
    if (!self || !frames || count == 0) return;
    if (!self->NtgAlive() || self->ntg_ != handle) return;
    const bool local_screen = self->group_mode_ && mode == NTG_STREAM_CAPTURE && device == NTG_STREAM_SCREEN;
    if (mode != NTG_STREAM_PLAYBACK && !local_screen) return;
    if (local_screen && !self->screen_sharing_.load()) return;

    if (device == NTG_STREAM_MICROPHONE) {
      std::shared_ptr<DesktopAudioIO> audio;
      {
        std::lock_guard<std::mutex> lock(self->audio_mutex_);
        audio = self->audio_io_;
      }
      if (!audio) return;
      for (uint64_t i = 0; i < count; ++i) {
        auto& f = frames[i];
        if (!f.data || f.sizeData <= 0) continue;
        static int64_t pb_log = 0;
        if (pb_log++ < 5 || pb_log % 500 == 0) {
          double sum = 0;
          const auto* pcm = reinterpret_cast<const int16_t*>(f.data);
          const size_t n = static_cast<size_t>(f.sizeData) / sizeof(int16_t);
          for (size_t j = 0; j < n; ++j) {
            const double v = pcm[j];
            sum += v * v;
          }
          const double rms = n > 0 ? std::sqrt(sum / n) : 0;
          fprintf(stderr, "CallMediaAud: playback pcm %d bytes rms=%.1f\n", f.sizeData, rms);
        }
        audio->EnqueuePlaybackPcm(f.data, f.sizeData);
      }
      return;
    }

    if (self->group_mode_ && (device == NTG_STREAM_CAMERA || device == NTG_STREAM_SCREEN)) {
      for (uint64_t i = 0; i < count; ++i) {
        auto& frame = frames[i];
        std::string endpoint;
        std::shared_ptr<CallVideoTexture> texture;
        { std::lock_guard<std::mutex> lock(self->texture_mutex_);
          auto source = self->group_endpoints_.find(static_cast<uint32_t>(frame.ssrc));
          endpoint = local_screen ? "local_screen" : source == self->group_endpoints_.end() ? "unified" : source->second;
          auto it = self->group_textures_.find(endpoint);
          if (it != self->group_textures_.end()) texture = it->second;
        }
        if (texture && texture->UpdateI420(frame.data, frame.sizeData, frame.frameData.width, frame.frameData.height, frame.frameData.rotation)) {
          self->Emit({{EncodableValue("type"), EncodableValue("videoSize")}, {EncodableValue("endpoint"), EncodableValue(endpoint)},
            {EncodableValue("textureId"), EncodableValue(texture->texture_id())}, {EncodableValue("width"), EncodableValue(texture->width())}, {EncodableValue("height"), EncodableValue(texture->height())}});
        }
        const auto role = "group:" + std::to_string(self->group_session_) + ":" + endpoint;
        BroadcastAttachedCallFrame(role.c_str(), frame.data, frame.sizeData,
                                   frame.frameData.width, frame.frameData.height,
                                   frame.frameData.rotation);
      }
      return;
    }
    if (device != NTG_STREAM_CAMERA) return;
    std::lock_guard<std::mutex> frame_lock(self->remote_frame_mutex_);
    if (!self->NtgAlive() || self->ntg_ != handle ||
        !self->direct_video_dimensions_.AcceptsRemote(self->direct_session_)) return;
    std::shared_ptr<CallVideoTexture> tex;
    {
      std::lock_guard<std::mutex> lock(self->texture_mutex_);
      tex = self->remote_texture_;
    }
    for (uint64_t i = 0; i < count; ++i) {
      auto& f = frames[i];
      if (!f.data || f.sizeData <= 0) continue;
      self->PublishDirectVideoSize("remote", f.frameData.width, f.frameData.height,
                                   f.frameData.rotation, f.sizeData);
      if (tex && tex->UpdateI420(f.data, f.sizeData, f.frameData.width,
                                f.frameData.height, f.frameData.rotation)) {
        self->EmitVideoSize("remote", tex);
      }
      BroadcastAttachedCallFrame("remote", f.data, f.sizeData,
                                 f.frameData.width, f.frameData.height,
                                 f.frameData.rotation);
    }
  }

  void CallNtg(const char* step, const std::function<int(ntg_async_struct)>& fn, bool booleanResult = false,
               std::shared_ptr<navo::NtgOutput> output = nullptr) {
    std::lock_guard<std::mutex> lock(ntg_mu_);
    RunSync(step, fn, booleanResult, std::move(output));
  }

  void SetCaptureVideo(bool video) {
    if (ntg_ == 0) return;
    ntg_audio_description_struct mic = ExternalAudioDesc();
    // Desktop landscape CAPTURE — mobile uses 720x1280.
    ntg_video_description_struct camera{NTG_EXTERNAL, (char*)"", 1280, 720, 30, false};
    ntg_video_description_struct screen{NTG_DESKTOP, desktop_metadata_.data(), 1280, 720, 30, false};
    ntg_media_description_struct capture{(group_mode_ || microphone_enabled_) ? &mic : nullptr, nullptr, video ? &camera : nullptr, (group_mode_ && screen_sharing_) ? &screen : nullptr};
    CallNtg("set_stream_sources(capture)", [&](ntg_async_struct f) {
      return ntg_set_stream_sources(ntg_, chat_id_, NTG_STREAM_CAPTURE, capture, f);
    });
  }

  void SetCaptureDesktop(const std::string& metadata_json) {
    if (ntg_ == 0) return;
    desktop_metadata_ = metadata_json;
    ntg_audio_description_struct mic = ExternalAudioDesc();
    ntg_video_description_struct camera{NTG_DESKTOP, desktop_metadata_.data(), 1280, 720, 30,
                                        false};
    ntg_media_description_struct capture{microphone_enabled_ ? &mic : nullptr, nullptr, &camera, nullptr};
    CallNtg("set_stream_sources(desktop)", [&](ntg_async_struct f) {
      return ntg_set_stream_sources(ntg_, chat_id_, NTG_STREAM_CAPTURE, capture, f);
    });
  }

  static bool MetadataLooksLikeDisplay(const std::string& metadata, const std::string& name) {
    // WebRTC screen sources use empty titles (exposed as "Screen") and a non-empty display_id.
    if (name == "Screen" || name.rfind("Screen ", 0) == 0) return true;
    const auto key = std::string("\"display_id\":\"");
    const auto pos = metadata.find(key);
    if (pos == std::string::npos) return false;
    const auto start = pos + key.size();
    if (start >= metadata.size()) return false;
    return metadata[start] != '"';
  }

  EncodableList ListScreenSources() {
    EncodableList out;
    navo::NtgDevices devices;
    if (ntg_get_media_devices(&devices) != 0) return out;
    for (int i = 0; i < devices.sizeScreen; ++i) {
      const auto& info = devices.screen[i];
      const std::string name = info.name ? info.name : "";
      const std::string metadata = info.metadata ? info.metadata : "";
      if (metadata.empty()) continue;
      EncodableMap item;
      item[EncodableValue("id")] = EncodableValue(metadata);
      item[EncodableValue("name")] =
          EncodableValue(name.empty() ? std::string("Screen") : name);
      item[EncodableValue("isDisplay")] =
          EncodableValue(MetadataLooksLikeDisplay(metadata, name));
      out.push_back(EncodableValue(item));
    }
    return out;
  }

  void StartScreenShare(const std::string& source_id) {
    if (ntg_ == 0) throw std::runtime_error("call not started");
    if (source_id.empty()) throw std::runtime_error("missing sourceId");
    StopCamera();
    video_enabled_ = false;
    SetCaptureDesktop(source_id);
    screen_sharing_ = true;
  }

  void StopScreenShare() {
    screen_sharing_ = false;
    desktop_metadata_.clear();
    if (ntg_ != 0 && !video_enabled_) {
      SetCaptureVideo(false);
    }
  }

  void StartCamera() {
    if (!camera_) camera_ = std::make_unique<DesktopCameraCapture>();
    if (!cam_send_busy_) cam_send_busy_ = std::make_shared<std::atomic<bool>>(false);
    ntg_send_queue_.Start();
    camera_->SetDeviceId(camera_device_id_);
    camera_->Start(use_front_, [this](const uint8_t* i420, int size, int width, int height,
                                      int /*rotation*/, int64_t timestamp_ms) {
      PublishDirectVideoSize("local", width, height, 0, size);
      std::shared_ptr<CallVideoTexture> local;
      {
        std::lock_guard<std::mutex> lock(texture_mutex_);
        local = local_texture_;
      }
      if (local && local->UpdateI420(i420, size, width, height, 0)) {
        EmitVideoSize("local", local);
      }
      if (group_mode_) {
        const auto role = "group:" + std::to_string(group_session_) + ":local";
        BroadcastAttachedCallFrame(role.c_str(), i420, size, width, height, 0);
      } else {
        BroadcastAttachedCallFrame("local", i420, size, width, height, 0);
      }
      if (ntg_ == 0 || !video_enabled_ || (screen_sharing_ && !group_mode_)) return;
      bool expected = false;
      if (!cam_send_busy_->compare_exchange_strong(expected, true)) return;
      std::vector<uint8_t> copy(i420, i420 + size);
      uintptr_t ntg = ntg_;
      int64_t chat = chat_id_;
      auto busy = cam_send_busy_;
      ntg_send_queue_.Post([this, ntg, chat, copy = std::move(copy), timestamp_ms, busy]() mutable {
        // width/height MUST stay 0: ntgcalls v2.2.5's C binding
        // (parseFrameData) swaps width/height, corrupting the encoded video.
        ntg_frame_data_struct fd{};
        fd.absoluteCaptureTimestampMs = timestamp_ms;
        fd.width = 0;
        fd.height = 0;
        fd.rotation = 0;
        try {
          CallNtg("send_external_frame(camera)", [&](ntg_async_struct f) {
            return ntg_send_external_frame(ntg, chat, NTG_STREAM_CAMERA, copy.data(),
                                           static_cast<int>(copy.size()), fd, f);
          });
        } catch (...) {
        }
        busy->store(false);
      });
    });
  }

  void StopCamera() {
    if (camera_) camera_->Stop();
  }

  void ApplyVideoEnabled(bool enabled) {
    if (enabled && !group_mode_) direct_video_dimensions_.ResetLocal(direct_session_);
    if (enabled && !group_mode_) {
      StopScreenShare();
    }
    video_enabled_ = enabled;
    if (ntg_ != 0) SetCaptureVideo(enabled);
    if (enabled) {
      StartCamera();
    } else {
      StopCamera();
    }
  }

  void StopAudioIO() {
    std::shared_ptr<DesktopAudioIO> audio;
    {
      std::lock_guard<std::mutex> lock(audio_mutex_);
      audio = audio_io_;
      audio_io_.reset();
    }
    if (audio) audio->Stop();
  }

  struct PendingMicFrame {
    std::vector<uint8_t> data;
    int64_t timestamp_ms = 0;
  };

  // Single in-flight send + latest-frame coalesce (no backlog burst).
  void PostMicFrame(std::vector<uint8_t> copy, int64_t timestamp_ms,
                    std::shared_ptr<std::atomic<bool>> send_busy) {
    ntg_send_queue_.Post([this, copy = std::move(copy), timestamp_ms, send_busy]() mutable {
      uintptr_t ntg = 0;
      int64_t chat = 0;
      {
        std::lock_guard<std::mutex> lock(ntg_mu_);
        ntg = ntg_;
        chat = chat_id_;
      }
      if (ntg != 0) {
        ntg_frame_data_struct fd{};
        fd.absoluteCaptureTimestampMs = timestamp_ms;
        try {
          CallNtg("send_external_frame(mic)", [&](ntg_async_struct f) {
            return ntg_send_external_frame(ntg, chat, NTG_STREAM_MICROPHONE, copy.data(),
                                           static_cast<int>(copy.size()), fd, f);
          });
        } catch (...) {
        }
        static int64_t sent_audio = 0;
        if (sent_audio++ % 500 == 0) {
          fprintf(stderr, "CallMediaAud: sent mic frame #%lld (%zu bytes) ts=%lld\n",
                  static_cast<long long>(sent_audio), copy.size(),
                  static_cast<long long>(timestamp_ms));
        }
      }
      FinishMicSend(send_busy);
    });
  }

  void FinishMicSend(std::shared_ptr<std::atomic<bool>> send_busy) {
    PendingMicFrame next;
    bool have_next = false;
    {
      std::lock_guard<std::mutex> lock(mic_pending_mu_);
      if (mic_pending_) {
        next = std::move(*mic_pending_);
        mic_pending_.reset();
        have_next = true;
      }
    }
    if (have_next) {
      PostMicFrame(std::move(next.data), next.timestamp_ms, send_busy);
      return;
    }
    send_busy->store(false);
    // Race: pending written while busy was still true, after we observed empty.
    {
      std::lock_guard<std::mutex> lock(mic_pending_mu_);
      if (!mic_pending_) return;
      bool expected = false;
      if (!send_busy->compare_exchange_strong(expected, true)) return;
      next = std::move(*mic_pending_);
      mic_pending_.reset();
    }
    PostMicFrame(std::move(next.data), next.timestamp_ms, send_busy);
  }

  void StartAudioIO() {
    {
      std::lock_guard<std::mutex> lock(audio_mutex_);
      if (audio_io_) return;
    }
    auto audio = std::make_shared<DesktopAudioIO>();
    mic_send_busy_ = std::make_shared<std::atomic<bool>>(false);
    {
      std::lock_guard<std::mutex> lock(mic_pending_mu_);
      mic_pending_.reset();
    }
    auto send_busy = mic_send_busy_;
    ntg_send_queue_.Start();
    audio->on_capture_pcm = [this, send_busy](const int16_t* pcm, size_t bytes,
                                              int64_t timestamp_ms) {
      if (!pcm || bytes != 960) return;
      if (!NtgAlive()) return;
      std::vector<uint8_t> copy(reinterpret_cast<const uint8_t*>(pcm),
                                reinterpret_cast<const uint8_t*>(pcm) + bytes);
      bool expected = false;
      if (!send_busy->compare_exchange_strong(expected, true)) {
        {
          std::lock_guard<std::mutex> lock(mic_pending_mu_);
          mic_pending_ = PendingMicFrame{std::move(copy), timestamp_ms};
        }
        static int64_t coalesced = 0;
        if (coalesced++ % 100 == 0) {
          fprintf(stderr, "CallMediaAud: coalesce mic frame (send busy) total=%lld\n",
                  static_cast<long long>(coalesced));
        }
        return;
      }
      PostMicFrame(std::move(copy), timestamp_ms, send_busy);
    };
    if (!audio->Start(48000, 1)) {
      fprintf(stderr, "CallMedia: DesktopAudioIO (WASAPI) failed to start\n");
      return;
    }
    if (!NtgAlive()) {
      audio->Stop();
      return;
    }
    std::lock_guard<std::mutex> lock(audio_mutex_);
    audio_io_ = audio;
  }

  void Stop() {
    // 1) Stop capture/render so new PCM / frames stop arriving.
    StopAudioIO();
    StopScreenShare();
    StopCamera();
    video_enabled_ = false;
    screen_sharing_ = false;
    {
      std::lock_guard<std::mutex> lock(mic_pending_mu_);
      mic_pending_.reset();
    }
    if (mic_send_busy_) mic_send_busy_->store(false);
    if (cam_send_busy_) cam_send_busy_->store(false);

    // 2) Gate callbacks (OnFrames/OnConnection/OnSignaling) before destroy.
    uintptr_t ntg = 0;
    int64_t chat = 0;
    {
      std::lock_guard<std::mutex> lock(ntg_mu_);
      ntg = ntg_;
      chat = chat_id_;
      ntg_ = 0;
      chat_id_ = 0;
    }

    // 3) Drain in-flight mic/camera sends (they may still hold captured ntg).
    ntg_send_queue_.Shutdown();

    if (ntg == 0) return;
    try {
      RunSync("ntg_stop", [&](ntg_async_struct f) { return ntg_stop(ntg, chat, f); });
    } catch (...) {
    }
    // Send queue drained and ntg_ gated; destroy under lock against any stray CallNtg.
    std::lock_guard<std::mutex> lock(ntg_mu_);
    ntg_destroy(ntg);
  }

  void Start(const EncodableMap& config) {
    Stop();
    direct_session_ = GroupInt(config, "session");
    microphone_enabled_ = config.find(EncodableValue("microphoneEnabled")) == config.end() || GroupBool(config, "microphoneEnabled");
    want_unmuted_ = microphone_enabled_;
    {
      const auto& call_id_v = config.at(EncodableValue("callId"));
      if (const auto* v64 = std::get_if<int64_t>(&call_id_v)) {
        chat_id_ = *v64;
      } else if (const auto* v32 = std::get_if<int32_t>(&call_id_v)) {
        chat_id_ = *v32;
      } else {
        throw std::runtime_error("callId missing");
      }
    }
    const bool is_outgoing = std::get<bool>(config.at(EncodableValue("isOutgoing")));
    const bool is_video = std::get<bool>(config.at(EncodableValue("isVideo")));
    bool p2p_allowed = true;
    if (auto it = config.find(EncodableValue("p2pAllowed")); it != config.end()) {
      if (const auto* v = std::get_if<bool>(&it->second)) p2p_allowed = *v;
    }
    const auto& key = std::get<std::vector<uint8_t>>(config.at(EncodableValue("encryptionKey")));
    if (key.size() != 256) throw std::runtime_error("invalid encryption key length");
    const auto& versions = std::get<EncodableList>(config.at(EncodableValue("libraryVersions")));
    const auto& servers = std::get<EncodableList>(config.at(EncodableValue("servers")));
    video_enabled_ = is_video;
    camera_device_id_ = GroupString(config, "cameraDeviceId");
    use_front_ = true;
    if (auto it = config.find(EncodableValue("front")); it != config.end()) {
      if (const auto* front = std::get_if<bool>(&it->second)) use_front_ = *front;
    }

    ntg_ = ntg_init();
    if (ntg_ == 0) throw std::runtime_error("ntg_init failed");
    ntg_on_signaling_data(ntg_, &OnSignaling, this);
    ntg_on_connection_change(ntg_, &OnConnection, this);
    ntg_on_remote_source_change(ntg_, &OnRemoteSource, this);
    ntg_on_frames(ntg_, &OnFrames, this);
    CallNtg("ntg_create_p2p", [&](ntg_async_struct f) {
      return ntg_create_p2p(ntg_, chat_id_, f);
    });

    ntg_audio_description_struct mic = ExternalAudioDesc();
    ntg_audio_description_struct remote_mic = ExternalAudioDesc();
    ntg_video_description_struct camera{NTG_EXTERNAL, (char*)"", 1280, 720, 30, false};
    // Always accept remote video (even in audio calls) so the peer can enable
    // the camera mid-call; width/height 0 → frame native size.
    ntg_video_description_struct remote_cam{NTG_EXTERNAL, (char*)"", 0, 0, 0, false};
    ntg_media_description_struct capture{microphone_enabled_ ? &mic : nullptr, nullptr, is_video ? &camera : nullptr, nullptr};
    ntg_media_description_struct playback{&remote_mic, nullptr, &remote_cam, nullptr};
    CallNtg("set_stream_sources(capture)", [&](ntg_async_struct f) {
      return ntg_set_stream_sources(ntg_, chat_id_, NTG_STREAM_CAPTURE, capture, f);
    });
    CallNtg("set_stream_sources(playback)", [&](ntg_async_struct f) {
      return ntg_set_stream_sources(ntg_, chat_id_, NTG_STREAM_PLAYBACK, playback, f);
    });
    CallNtg("ntg_skip_exchange", [&](ntg_async_struct f) {
      return ntg_skip_exchange(ntg_, chat_id_, key.data(), static_cast<int>(key.size()),
                               is_outgoing, f);
    });

    std::vector<navo::RtcServerInput> inputs;
    for (const auto& item : servers) {
      const auto& s = std::get<EncodableMap>(item);
      auto get_str = [&](const char* key) -> std::string {
        auto it = s.find(EncodableValue(key));
        if (it == s.end()) return "";
        if (const auto* v = std::get_if<std::string>(&it->second)) return *v;
        return "";
      };
      auto get_bool = [&](const char* key) {
        auto it = s.find(EncodableValue(key));
        if (it == s.end()) return false;
        if (const auto* v = std::get_if<bool>(&it->second)) return *v;
        return false;
      };
      auto get_int = [&](const char* key) -> int {
        auto it = s.find(EncodableValue(key));
        if (it == s.end()) return 0;
        if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
        if (const auto* v = std::get_if<int64_t>(&it->second)) return static_cast<int>(*v);
        return 0;
      };
      auto get_id = [&]() -> uint64_t {
        auto it = s.find(EncodableValue("id"));
        if (it == s.end()) return 0;
        if (const auto* v = std::get_if<int64_t>(&it->second)) return static_cast<uint64_t>(*v);
        if (const auto* v = std::get_if<int32_t>(&it->second)) return static_cast<uint64_t>(*v);
        return 0;
      };
      navo::RtcServerInput input;
      input.id = get_id();
      input.ipv4 = get_str("ipv4");
      input.ipv6 = get_str("ipv6");
      input.username = get_str("username");
      input.password = get_str("password");
      input.port = static_cast<uint16_t>(get_int("port"));
      input.turn = get_bool("turn");
      input.stun = get_bool("stun");
      input.tcp = get_bool("tcp");
      auto it_tag = s.find(EncodableValue("peerTag"));
      if (it_tag != s.end()) {
        if (const auto* v = std::get_if<std::vector<uint8_t>>(&it_tag->second)) input.peerTag = *v;
      }
      inputs.push_back(std::move(input));
    }
    navo::OwnedRtcServers<ntg_rtc_server_struct> rtc(std::move(inputs));
    // ntgcalls copies this C view synchronously before scheduling connect.

    std::vector<std::string> version_storage;
    for (const auto& v : versions) {
      version_storage.push_back(std::get<std::string>(v));
    }
    navo::OwnedRtcVersions version_ptrs(std::move(version_storage));

    CallNtg("ntg_connect_p2p", [&](ntg_async_struct f) {
      return ntg_connect_p2p(ntg_, chat_id_, rtc.data(), static_cast<int>(rtc.size()),
                             version_ptrs.data(), static_cast<int>(version_ptrs.size()),
                             p2p_allowed, f);
    });

    // Match macOS: bring up media IO before unmute, and treat unmute as best-effort
    // (ntgcalls often returns a transient empty error while still CONNECTING).
    if (microphone_enabled_) StartAudioIO(); else StartGroupPlayback();
    if (is_video) StartCamera();
    try {
      CallNtg("ntg_unmute", [&](ntg_async_struct f) {
        return ntg_unmute(ntg_, chat_id_, f);
      });
    } catch (const std::exception& ex) {
      fprintf(stderr, "CallMedia: ntg_unmute ignored: %s\n", ex.what());
    }
  }

  static int64_t GroupInt(const EncodableMap& args, const char* key) {
    auto it = args.find(EncodableValue(key)); if (it == args.end()) return 0;
    if (auto value = std::get_if<int64_t>(&it->second)) return *value;
    if (auto value = std::get_if<int32_t>(&it->second)) return *value;
    return 0;
  }
  static std::string GroupString(const EncodableMap& args, const char* key) {
    auto it = args.find(EncodableValue(key)); if (it == args.end()) return "";
    if (auto value = std::get_if<std::string>(&it->second)) return *value;
    return "";
  }
  EncodableList CameraDevices() {
    EncodableList result;
    for (const auto& device : DesktopCameraCapture::ListDevices()) result.emplace_back(EncodableMap{
      {EncodableValue("id"), EncodableValue(device.first)}, {EncodableValue("name"), EncodableValue(device.second)}});
    return result;
  }
  void SelectCamera(const EncodableMap& args) {
    if (GroupInt(args, "session") != (group_mode_ ? group_session_ : direct_session_)) throw std::runtime_error("stale camera session");
    const auto id = GroupString(args, "deviceId");
    const auto devices = DesktopCameraCapture::ListDevices();
    if (std::none_of(devices.begin(), devices.end(), [&](const auto& device) { return device.first == id; })) throw std::runtime_error("camera unavailable");
    camera_device_id_ = id;
    if (video_enabled_) { StopCamera(); StartCamera(); }
  }
  static bool GroupBool(const EncodableMap& args, const char* key) {
    auto it = args.find(EncodableValue(key)); return it != args.end() && std::holds_alternative<bool>(it->second) && std::get<bool>(it->second);
  }
  static void OnGroupTime(uintptr_t handle, int64_t, void* user) {
    auto* self = static_cast<CallMediaHost*>(user);
    if (self->ntg_ == handle && self->NtgAlive()) self->Emit({{EncodableValue("type"), EncodableValue("broadcastTime")}});
  }
  static void OnGroupPart(uintptr_t handle, int64_t, ntg_segment_part_request_struct part, void* user) {
    auto* self = static_cast<CallMediaHost*>(user);
    if (self->ntg_ != handle || !self->NtgAlive()) return;
    self->Emit({{EncodableValue("type"), EncodableValue("broadcastPart")}, {EncodableValue("segmentId"), EncodableValue(part.segmentId)},
      {EncodableValue("partId"), EncodableValue(part.partId)}, {EncodableValue("timestamp"), EncodableValue(part.timestamp)},
      {EncodableValue("channelId"), EncodableValue(part.channelId)}, {EncodableValue("quality"), EncodableValue(static_cast<int>(part.quality))},
      {EncodableValue("qualityUpdate"), EncodableValue(part.qualityUpdate)}});
  }
  void StartGroupPlayback() {
    auto audio = std::make_shared<DesktopAudioIO>();
    if (!audio->StartPlaybackOnly(48000)) throw std::runtime_error("Playback unavailable");
    std::lock_guard<std::mutex> lock(audio_mutex_); audio_io_ = audio;
  }
  void ReplyGroupPayload(std::unique_ptr<flutter::MethodResult<EncodableValue>> result, char* payload) {
    std::string text = payload ? payload : "";
    std::smatch match;
    std::regex expression("\\\"ssrc\\\"\\s*:\\s*(-?[0-9]+)");
    int32_t source = 0;
    if (std::regex_search(text, match, expression)) source = static_cast<int32_t>(std::stoll(match[1].str()));
    ReplySuccess(std::move(result), EncodableValue(EncodableMap{{EncodableValue("payload"), EncodableValue(text)}, {EncodableValue("audio_source_id"), EncodableValue(source)}}));
  }
  void HandleGroup(const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
    const auto method = call.method_name();
    if (method == "isAvailable") { result->Success(EncodableValue(true)); return; }
    EncodableMap args;
    if (call.arguments() && std::holds_alternative<EncodableMap>(*call.arguments())) args = std::get<EncodableMap>(*call.arguments());
    if (!HasWorkerCapacity(method == "stop")) {
      result->Error("group_media_busy", "Group media command queue is full");
      return;
    }
    EnqueueWork(std::packaged_task<void()>(
        [this, method, args, result = std::move(result)]() mutable {
      std::lock_guard<std::mutex> worker(worker_mutex_);
      try {
        if (method != "create" && GroupInt(args, "session") != group_session_) throw std::runtime_error("stale group session");
        if (method == "create") {
          Stop(); group_session_ = GroupInt(args, "session"); chat_id_ = group_session_;
          ntg_ = ntg_init(); want_unmuted_.store(false);
          if (!ntg_) throw std::runtime_error("ntg_init failed");
          ntg_on_connection_change(ntg_, &OnConnection, this); ntg_on_frames(ntg_, &OnFrames, this);
          ntg_on_request_broadcast_timestamp(ntg_, &OnGroupTime, this); ntg_on_request_broadcast_part(ntg_, &OnGroupPart, this);
          auto output = std::make_shared<navo::NtgOutput>();
          CallNtg("group create", [&](ntg_async_struct f) { return ntg_create(ntg_, chat_id_, &output->payload, f); }, false, output);
          ntg_audio_description_struct audio = ExternalAudioDesc();
          ntg_video_description_struct video{NTG_EXTERNAL, (char*)"", 0, 0, 0, false};
          ntg_media_description_struct playback{&audio, nullptr, &video, &video};
          CallNtg("group playback", [&](ntg_async_struct f) { return ntg_set_stream_sources(ntg_, chat_id_, NTG_STREAM_PLAYBACK, playback, f); });
          RunOnPlatformThread([this] { std::lock_guard<std::mutex> lock(texture_mutex_); group_textures_.clear(); group_endpoints_.clear();
            local_texture_ = std::make_shared<CallVideoTexture>(textures_); group_textures_["local"] = local_texture_;
            group_textures_["unified"] = std::make_shared<CallVideoTexture>(textures_); }, false);
          ReplyGroupPayload(std::move(result), output->payload); return;
        }
        if (method == "stop") {
          Stop();
          RunOnPlatformThread([this] {
            std::lock_guard<std::mutex> lock(texture_mutex_);
            group_endpoints_.clear();
            group_textures_.clear();
            local_texture_.reset();
          }, false);
        } else if (method == "connect" || method == "connectPresentation") {
          auto payload = GroupString(args, "payload");
          CallNtg("group connect", [&](ntg_async_struct f) { return ntg_connect(ntg_, chat_id_, payload.data(), method == "connectPresentation", f); });
          if (method == "connect") StartGroupPlayback();
        } else if (method == "initPresentation") {
          auto output = std::make_shared<navo::NtgOutput>();
          CallNtg("presentation create", [&](ntg_async_struct f) { return ntg_init_presentation(ntg_, chat_id_, &output->payload, f); }, false, output);
          ReplyGroupPayload(std::move(result), output->payload); return;
        } else if (method == "addVideo") {
          auto endpoint = GroupString(args, "endpoint");
          std::vector<std::string> semantics; std::vector<std::vector<uint32_t>> sources; std::vector<ntg_ssrc_group_struct> groups;
          for (const auto& value : std::get<EncodableList>(args.at(EncodableValue("source_groups")))) {
            auto source = std::get<EncodableMap>(value); semantics.push_back(GroupString(source, "semantics")); sources.emplace_back();
            for (const auto& id : std::get<EncodableList>(source.at(EncodableValue("source_ids")))) {
              EncodableMap map{{EncodableValue("id"), id}}; sources.back().push_back(static_cast<uint32_t>(GroupInt(map, "id")));
            }
          }
          for (size_t i = 0; i < sources.size(); ++i) groups.push_back({semantics[i].data(), sources[i].data(), static_cast<int>(sources[i].size())});
          auto output = std::make_shared<navo::NtgOutput>();
          CallNtg("add video", [&](ntg_async_struct f) { return ntg_add_incoming_video(ntg_, chat_id_, endpoint.data(), groups.data(), static_cast<int>(groups.size()), &output->source, f); }, false, output);
          const auto source = output->source;
          RunOnPlatformThread([this, source, endpoint] { std::lock_guard<std::mutex> lock(texture_mutex_);
            group_endpoints_[source] = endpoint; if (!group_textures_.count(endpoint)) group_textures_[endpoint] = std::make_shared<CallVideoTexture>(textures_); }, false);
        } else if (method == "removeVideo") {
          auto endpoint = GroupString(args, "endpoint");
          CallNtg("remove video", [&](ntg_async_struct f) { return ntg_remove_incoming_video(ntg_, chat_id_, endpoint.data(), f); });
          RunOnPlatformThread([this, endpoint] { std::lock_guard<std::mutex> lock(texture_mutex_); group_textures_.erase(endpoint);
            for (auto it = group_endpoints_.begin(); it != group_endpoints_.end();) { if (it->second == endpoint) it = group_endpoints_.erase(it); else ++it; } }, false);
        } else if (method == "broadcastTime") {
          CallNtg("broadcast time", [&](ntg_async_struct f) { return ntg_send_broadcast_timestamp(ntg_, chat_id_, GroupInt(args, "timestamp"), f); });
        } else if (method == "broadcastPart") {
          auto it = args.find(EncodableValue("data")); std::vector<uint8_t> data;
          if (it != args.end() && std::holds_alternative<std::vector<uint8_t>>(it->second)) data = std::get<std::vector<uint8_t>>(it->second);
          CallNtg("broadcast part", [&](ntg_async_struct f) { return ntg_send_broadcast_part(ntg_, chat_id_, GroupInt(args,"segmentId"), static_cast<int32_t>(GroupInt(args,"partId")), static_cast<ntg_media_segment_status_enum>(GroupInt(args,"status")), GroupBool(args,"qualityUpdate"), data.data(), static_cast<int>(data.size()), f); });
        } else if (method == "setMuted") {
          bool muted = GroupBool(args, "muted"); want_unmuted_.store(!muted);
          if (!muted) { StopAudioIO(); SetCaptureVideo(video_enabled_); StartAudioIO(); }
          CallNtg("group mute", [&](ntg_async_struct f) { return muted ? ntg_mute(ntg_, chat_id_, f) : ntg_unmute(ntg_, chat_id_, f); }, true);
          std::lock_guard<std::mutex> lock(audio_mutex_); if (audio_io_) audio_io_->SetMuted(muted);
        } else if (method == "setVideoEnabled" || method == "pauseVideo") {
          ApplyVideoEnabled(method == "pauseVideo" ? !GroupBool(args, "paused") : GroupBool(args, "enabled"));
        } else if (method == "listCameraDevices") { ReplySuccess(std::move(result), EncodableValue(CameraDevices())); return;
        } else if (method == "selectCamera") { SelectCamera(args);
        } else if (method == "listScreenSources") { ReplySuccess(std::move(result), EncodableValue(ListScreenSources())); return;
        } else if (method == "getScreenSourcePreview") {
          const auto selected = GroupString(args, "sourceId");
          bool valid = false, display = false;
          for (const auto& value : ListScreenSources()) {
            const auto& source = std::get<EncodableMap>(value);
            if (GroupString(source, "id") == selected) { valid = true; display = GroupBool(source, "isDisplay"); break; }
          }
          if (!valid) { ReplySuccess(std::move(result), EncodableValue()); return; }
          std::smatch match;
          const std::regex id_pattern(R"("id"\s*:\s*(-?[0-9]+))");
          if (!std::regex_search(selected, match, id_pattern)) throw std::runtime_error("invalid sourceId");
          auto png = GroupScreenPreview(std::stoll(match[1].str()), display, static_cast<int>(GroupInt(args, "width")));
          ReplySuccess(std::move(result), png.empty() ? EncodableValue() : EncodableValue(png)); return;
        } else if (method == "startScreenShare") {
          desktop_metadata_ = GroupString(args, "sourceId");
          if (desktop_metadata_.empty()) throw std::runtime_error("missing sourceId");
          RunOnPlatformThread([this] { std::lock_guard<std::mutex> lock(texture_mutex_);
            group_textures_["local_screen"] = std::make_shared<CallVideoTexture>(textures_); }, false);
          screen_sharing_ = true;
          try { SetCaptureVideo(video_enabled_); } catch (...) {
            screen_sharing_ = false;
            RunOnPlatformThread([this] { std::lock_guard<std::mutex> lock(texture_mutex_); group_textures_.erase("local_screen"); }, false);
            throw;
          }
        } else if (method == "stopScreenShare") {
          screen_sharing_ = false;
          std::exception_ptr failure;
          try { CallNtg("stop presentation", [&](ntg_async_struct f) { return ntg_stop_presentation(ntg_, chat_id_, f); }); }
          catch (...) { failure = std::current_exception(); }
          try { SetCaptureVideo(video_enabled_); }
          catch (...) { if (!failure) failure = std::current_exception(); }
          RunOnPlatformThread([this] { std::lock_guard<std::mutex> lock(texture_mutex_); group_textures_.erase("local_screen"); }, false);
          if (failure) std::rethrow_exception(failure);
        } else if (method == "setSpeaker") { std::lock_guard<std::mutex> lock(audio_mutex_); if (audio_io_) audio_io_->SetSpeakerphone(GroupBool(args,"enabled"));
        } else { ReplyNotImplemented(std::move(result)); return; }
        ReplySuccess(std::move(result));
      } catch (const std::exception& e) { ReplyError(std::move(result), "group_media", e.what()); }
    }));
  }

  void Handle(const flutter::MethodCall<EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
    const auto method = call.method_name();
    if (group_mode_) { HandleGroup(call, std::move(result)); return; }
    if (HandleRingtone(call, *result)) return;
    if (method == "createVideoTexture") {
      std::string role = "remote";
      if (call.arguments()) {
        const auto* map = std::get_if<EncodableMap>(call.arguments());
        if (map) {
          auto it = map->find(EncodableValue("role"));
          if (it != map->end()) {
            if (const auto* v = std::get_if<std::string>(&it->second)) role = *v;
          }
        }
      }
      auto tex = std::make_shared<CallVideoTexture>(textures_);
      const int64_t id = tex->texture_id();
      {
        std::lock_guard<std::mutex> lock(texture_mutex_);
        if (role == "local") {
          local_texture_ = tex;
        } else {
          remote_texture_ = tex;
        }
      }
      result->Success(EncodableValue(id));
      return;
    }
    if (method == "disposeVideoTexture") {
      int64_t tid = -1;
      if (call.arguments()) {
        const auto* map = std::get_if<EncodableMap>(call.arguments());
        if (map) {
          auto it = map->find(EncodableValue("textureId"));
          if (it != map->end()) {
            if (const auto* v = std::get_if<int64_t>(&it->second)) tid = *v;
            if (const auto* v = std::get_if<int32_t>(&it->second)) tid = *v;
          }
        }
      }
      {
        std::lock_guard<std::mutex> lock(texture_mutex_);
        if (remote_texture_ && remote_texture_->texture_id() == tid) remote_texture_.reset();
        if (local_texture_ && local_texture_->texture_id() == tid) local_texture_.reset();
      }
      result->Success();
      return;
    }
    // Fast path on the platform thread — CallManager gates mediaAvailable on this.
    if (method == "getProtocol") {
      navo::NtgProtocol protocol;
      if (ntg_get_protocol(&protocol) != 0) {
        result->Error("call_media", "ntg_get_protocol failed");
        return;
      }
      EncodableList versions;
      for (int i = 0; i < protocol.libraryVersionsSize; ++i) {
        if (protocol.libraryVersions[i]) {
          versions.emplace_back(protocol.libraryVersions[i]);
        }
      }
      EncodableMap map;
      map[EncodableValue("min")] = EncodableValue(protocol.minLayer);
      map[EncodableValue("max")] = EncodableValue(protocol.maxLayer);
      map[EncodableValue("versions")] = EncodableValue(versions);
      result->Success(EncodableValue(map));
      return;
    }

    if (!HasWorkerCapacity(method == "stop")) {
      result->Error("call_media_busy", "Call media command queue is full");
      return;
    }
    EnqueueWork(std::packaged_task<void()>([this, method = call.method_name(),
                 args = call.arguments() ? *call.arguments() : EncodableValue(),
                 result = std::move(result)]() mutable {
      std::lock_guard<std::mutex> worker_lock(worker_mutex_);
      try {
        if (method == "start") {
          const auto& root = std::get<EncodableMap>(args);
          const auto& config = std::get<EncodableMap>(root.at(EncodableValue("config")));
          try {
            Start(config);
          } catch (...) {
            // Start may have partially initialized ntg_; tear down so callbacks
            // cannot keep firing after we report failure to Dart.
            try {
              Stop();
            } catch (...) {
            }
            throw;
          }
          ReplySuccess(std::move(result));
          return;
        }
        if (method == "stop") {
          Stop();
          ReplySuccess(std::move(result));
          return;
        }
        if (method == "listCameraDevices") { ReplySuccess(std::move(result), EncodableValue(CameraDevices())); return; }
        if (method == "selectCamera") { SelectCamera(std::get<EncodableMap>(args)); ReplySuccess(std::move(result)); return; }
        if (method == "getScreenSourcePreview") {
          const auto& preview_args = std::get<EncodableMap>(args);
          const auto selected = GroupString(preview_args, "sourceId");
          bool valid = false, display = false;
          for (const auto& value : ListScreenSources()) {
            const auto& source = std::get<EncodableMap>(value);
            if (GroupString(source, "id") == selected) { valid = true; display = GroupBool(source, "isDisplay"); break; }
          }
          if (!valid) { ReplySuccess(std::move(result), EncodableValue()); return; }
          std::smatch match;
          const std::regex id_pattern(R"("id"\s*:\s*(-?[0-9]+))");
          if (!std::regex_search(selected, match, id_pattern)) throw std::runtime_error("invalid sourceId");
          auto png = GroupScreenPreview(std::stoll(match[1].str()), display, static_cast<int>(GroupInt(preview_args, "width")));
          ReplySuccess(std::move(result), png.empty() ? EncodableValue() : EncodableValue(png)); return;
        }
        if (method == "setMuted") {
          const bool muted = std::get<bool>(args);
          if (!muted && !microphone_enabled_) { microphone_enabled_ = true; StopAudioIO(); SetCaptureVideo(video_enabled_); StartAudioIO(); }
          want_unmuted_ = !muted;
          {
            std::lock_guard<std::mutex> lock(audio_mutex_);
            if (audio_io_) audio_io_->SetMuted(muted);
          }
          if (ntg_ != 0) {
            if (muted) {
              CallNtg("ntg_mute", [&](ntg_async_struct f) {
                return ntg_mute(ntg_, chat_id_, f);
              }, true);
            } else {
              CallNtg("ntg_unmute", [&](ntg_async_struct f) {
                return ntg_unmute(ntg_, chat_id_, f);
              }, true);
            }
          }
          ReplySuccess(std::move(result));
          return;
        }
        if (method == "setSpeaker") {
          const bool on = std::get<bool>(args);
          {
            std::lock_guard<std::mutex> lock(audio_mutex_);
            if (audio_io_) audio_io_->SetSpeakerphone(on);
          }
          ReplySuccess(std::move(result));
          return;
        }
        if (method == "setVideoEnabled") {
          const auto& map = std::get<EncodableMap>(args);
          bool enabled = false;
          bool front = true;
          if (auto it = map.find(EncodableValue("enabled")); it != map.end()) {
            if (const auto* v = std::get_if<bool>(&it->second)) enabled = *v;
          }
          if (auto it = map.find(EncodableValue("front")); it != map.end()) {
            if (const auto* v = std::get_if<bool>(&it->second)) front = *v;
          }
          use_front_ = front;
          ApplyVideoEnabled(enabled);
          ReplySuccess(std::move(result));
          return;
        }
        if (method == "listScreenSources") {
          ReplySuccess(std::move(result), EncodableValue(ListScreenSources()));
          return;
        }
        if (method == "startScreenShare") {
          const auto& map = std::get<EncodableMap>(args);
          std::string source_id;
          if (auto it = map.find(EncodableValue("sourceId")); it != map.end()) {
            if (const auto* v = std::get_if<std::string>(&it->second)) source_id = *v;
          }
          StartScreenShare(source_id);
          ReplySuccess(std::move(result));
          return;
        }
        if (method == "stopScreenShare") {
          StopScreenShare();
          ReplySuccess(std::move(result));
          return;
        }
        if (method == "switchCamera") {
          if (screen_sharing_) {
            ReplySuccess(std::move(result));
            return;
          }
          use_front_ = !use_front_;
          if (camera_) camera_->SwitchCamera();
          ReplySuccess(std::move(result));
          return;
        }
        if (method == "receiveSignaling") {
          const auto& data = std::get<std::vector<uint8_t>>(args);
          if (ntg_ != 0) {
            auto copy = data;
            CallNtg("ntg_send_signaling_data", [&](ntg_async_struct f) {
              return ntg_send_signaling_data(ntg_, chat_id_, copy.data(),
                                            static_cast<int>(copy.size()), f);
            });
          }
          ReplySuccess(std::move(result));
          return;
        }
        ReplyNotImplemented(std::move(result));
      } catch (const std::exception& ex) {
        const char* what = ex.what();
        std::string msg = (what && *what) ? what : "unknown call_media error";
        fprintf(stderr, "CallMedia: %s failed: %s\n", method.c_str(), msg.c_str());
        ReplyError(std::move(result), "call_media", msg);
      } catch (...) {
        fprintf(stderr, "CallMedia: %s failed: non-std exception\n", method.c_str());
        ReplyError(std::move(result), "call_media", "unknown call_media error");
      }
    }));
  }

  bool group_mode_ = false;
  int64_t group_session_ = 0;
  std::unordered_map<uint32_t, std::string> group_endpoints_;
  std::unordered_map<std::string, std::shared_ptr<CallVideoTexture>> group_textures_;
  flutter::MethodChannel<EncodableValue> methods_;
  flutter::EventChannel<EncodableValue> events_;
  std::unique_ptr<flutter::EventSink<EncodableValue>> sink_;
  flutter::TextureRegistrar* textures_;
  HWND task_hwnd_ = nullptr;
  std::mutex worker_mutex_;
  std::mutex worker_queue_mutex_;
  std::condition_variable worker_queue_ready_;
  std::deque<std::packaged_task<void()>> worker_queue_;
  std::thread worker_thread_;
  bool worker_stopping_ = false;
  bool worker_retired_ = false;
  size_t worker_reservations_ = 0;
  std::mutex ntg_mu_;
  NtgSendQueue ntg_send_queue_;
  std::shared_ptr<std::atomic<bool>> mic_send_busy_;
  std::shared_ptr<std::atomic<bool>> cam_send_busy_;
  std::mutex mic_pending_mu_;
  std::optional<PendingMicFrame> mic_pending_;
  std::atomic<bool> want_unmuted_{true};
  int64_t direct_session_ = 0;
  bool microphone_enabled_ = true;
  std::atomic<uintptr_t> ntg_{0};
  int64_t chat_id_ = 0;
  bool video_enabled_ = false;
  std::atomic<bool> screen_sharing_{false};
  bool use_front_ = true;
  std::string desktop_metadata_;
  std::unique_ptr<DesktopCameraCapture> camera_;
  std::string camera_device_id_;
  std::mutex audio_mutex_;
  std::shared_ptr<DesktopAudioIO> audio_io_;
  std::mutex texture_mutex_;
  std::mutex remote_frame_mutex_;
  navo::DirectVideoDimensions direct_video_dimensions_;
  std::shared_ptr<CallVideoTexture> remote_texture_;
  std::shared_ptr<CallVideoTexture> local_texture_;
};

}  // namespace

void RegisterWindowsCallMedia(flutter::FlutterEngine* engine) {
  if (!engine) return;
  auto* registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(
              engine->GetRegistrarForPlugin("NavoCallMedia"));
  new CallMediaHost(registrar);
  new CallMediaHost(registrar, true);
}

#else

void RegisterWindowsCallMedia(flutter::FlutterEngine* engine) {
  if (!engine) return;
  auto* registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(
              engine->GetRegistrarForPlugin("NavoCallMedia"));
  auto channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      registrar->messenger(), "navo/call_media",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([](const auto& call, auto result) {
    if (HandleRingtone(call, *result)) return;
    if (call.method_name() == "getProtocol" || call.method_name() == "createVideoTexture") {
      result->Error("call_media",
                    "ntgcalls not installed; run scripts/fetch-ntgcalls-desktop.sh windows");
      return;
    }
    result->Error("call_media",
                  "ntgcalls not installed; run scripts/fetch-ntgcalls-desktop.sh windows");
  });
  channel.release();
}

#endif

