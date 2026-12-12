/*
 * Copyright (c) 2023 WangBin <wbsecg1 at gmail.com>
 */
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
#include "fvp_plugin.h"
#include <flutter/standard_method_codec.h>
#include <tlhelp32.h>

#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "d3d11.lib")

using namespace std;

#define MS_ENSURE(f, ...) MS_CHECK(f, return __VA_ARGS__;)
#define MS_WARN(f) MS_CHECK(f)
#define MS_CHECK(f, ...)  do { \
        while (FAILED(GetLastError())) {} \
        HRESULT __ms_hr__ = (f); \
        if (FAILED(__ms_hr__)) { \
            std::clog << #f "  ERROR@" << __LINE__ << __FUNCTION__ << ": (" << std::hex << __ms_hr__ << std::dec << ") " << std::error_code(__ms_hr__, std::system_category()).message() << std::endl << std::flush; \
            __VA_ARGS__ \
        } \
    } while (false)


namespace fvp {

namespace {
int ProcessThreadCount() {
  const DWORD process_id = GetCurrentProcessId();
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return -1;
  THREADENTRY32 entry{};
  entry.dwSize = sizeof(entry);
  int count = 0;
  if (Thread32First(snapshot, &entry)) {
    do {
      if (entry.th32OwnerProcessID == process_id) ++count;
    } while (Thread32Next(snapshot, &entry));
  }
  CloseHandle(snapshot);
  return count;
}
}  // namespace

class TexturePlayer final: public Player
{
public:
    TexturePlayer(int64_t handle, const ComPtr<ID3D11Texture2D>& d3d11tex, flutter::TextureRegistrar* texRegistrar)
        : Player(reinterpret_cast<mdkPlayerAPI*>(handle))
        , rt(d3d11tex)
    {
        ComPtr<ID3D11Device> dev;
        rt->GetDevice(&dev);
        dev->GetImmediateContext(&ctx);

        D3D11_TEXTURE2D_DESC desc;
        rt->GetDesc(&desc);
        desc.MiscFlags |= D3D11_RESOURCE_MISC_SHARED;
        MS_ENSURE(dev->CreateTexture2D(&desc, nullptr, &tex));

        ComPtr<IDXGIResource> res;
        MS_ENSURE(tex.As(&res));
        HANDLE shared_handle = nullptr;
        MS_ENSURE(res->GetSharedHandle(&shared_handle));
        flt_surface_desc->struct_size = sizeof(FlutterDesktopGpuSurfaceDescriptor);
        flt_surface_desc->handle = shared_handle;// tex.Get();
        //flt_surface_desc->handle = tex.Get(); // eglbind error
        flt_surface_desc->width = flt_surface_desc->visible_width = desc.Width;
        flt_surface_desc->height = flt_surface_desc->visible_height = desc.Height;
        flt_surface_desc->release_context = nullptr;
        flt_surface_desc->release_callback = [](void* release_context) {};
        //flt_surface_desc->format = kFlutterDesktopPixelFormatBGRA8888;
        flt_tex = make_unique<flutter::TextureVariant>(flutter::GpuSurfaceTexture(
            kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle
            //kFlutterDesktopGpuSurfaceTypeD3d11Texture2D
            , [pflt_surface_desc = flt_surface_desc.get()](size_t width, size_t height) {
                //printf("ObtainDescriptorCallback %llux%llu. shared_handle_ %p\n", width, height, shared_handle_); fflush(nullptr);
                // The shared texture is updated only by the successful MDK
                // render callback below. Flutter pulls the last completed
                // front texture without triggering a new GPU copy/Flush when
                // controls or other widgets rebuild.
                return pflt_surface_desc;
            }));
        textureId = texRegistrar->RegisterTexture(flt_tex.get());


        D3D11RenderAPI ra{};
        ra.rtv = rt.Get();
        setRenderAPI(&ra);
        setVideoSurfaceSize(desc.Width, desc.Height);
        setRenderCallback([this, texRegistrar](void*) {
            scoped_lock lock(mtx);
            const auto timestamp = renderVideo();
            if (timestamp < 0)
                return;
            // Publish the frame before notifying Flutter. The shared texture
            // remains untouched during buffering, so the engine keeps
            // compositing the previous completed frame.
            ctx->CopyResource(tex.Get(), rt.Get());
            ctx->Flush();
            texRegistrar->MarkTextureFrameAvailable(textureId);
            });

    }

    // Stop callbacks while holding the same lock used by the render callback.
    // Flutter may deliver the final texture release while MDK is still
    // rendering on its worker thread; destroying the Player without this
    // barrier leaves that callback holding a dangling `this` pointer.
    void stopRendering() {
        // Detach first so no new callback can queue behind mtx. Taking mtx
        // before unregistering can deadlock if MDK is dispatching a callback
        // that is already waiting for this same mutex.
        setRenderCallback(nullptr);
        scoped_lock lock(mtx);
        setVideoSurfaceSize(-1, -1);
    }

    ~TexturePlayer() override {
        stopRendering();
    }

    // Construction can fail while allocating a shared D3D texture. Never
    // publish an indeterminate ID (or install a partially initialized player).
    int64_t textureId = -1;

private:
    unique_ptr<flutter::TextureVariant> flt_tex;
    unique_ptr<FlutterDesktopGpuSurfaceDescriptor> flt_surface_desc = make_unique<FlutterDesktopGpuSurfaceDescriptor>();
    ComPtr<ID3D11Texture2D> tex;
    ComPtr<ID3D11Texture2D> rt;
    ComPtr<ID3D11DeviceContext> ctx;
    mutex mtx;
};

template<typename T>
auto View_GetGraphicsAdapter(T* v) -> decltype(v->GetGraphicsAdapter())
{
    return v->GetGraphicsAdapter();
}

template<typename T>
IDXGIAdapter* View_GetGraphicsAdapter(T v) {
    return nullptr;
}

// static
void FvpPlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows *registrar) {
  IDXGIAdapter *adapter = View_GetGraphicsAdapter(registrar->GetView());
  if (!adapter)
    clog << "FlutterView::GetGraphicsAdapter() is not available, texture may be invisible" << endl;
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          registrar->messenger(), "fvp",
          &flutter::StandardMethodCodec::GetInstance());
  auto plugin = std::make_unique<FvpPlugin>(registrar->texture_registrar(), adapter);

  channel->SetMethodCallHandler(
      [plugin_pointer = plugin.get()](const auto &call, auto result) {
        plugin_pointer->HandleMethodCall(call, std::move(result));
      });

  registrar->AddPlugin(std::move(plugin));
}

FvpPlugin::FvpPlugin(flutter::TextureRegistrar* tr, IDXGIAdapter* adapter)
    : texture_registrar_(tr)
    , adapter_(adapter)
{}

FvpPlugin::~FvpPlugin() {
    std::unordered_map<int64_t, std::shared_ptr<Player>> pending;
    {
        std::scoped_lock lock(players_mutex_);
        pending.swap(players_);
    }
    // Unregister is asynchronous even in the deprecated one-argument API.
    // Both Flutter's descriptor callback and its shared D3D handle belong to
    // TexturePlayer; keep them alive until the raster thread has detached.
    for (auto& [texture_id, player] : pending) {
        std::static_pointer_cast<TexturePlayer>(player)->stopRendering();
        texture_registrar_->UnregisterTexture(
            texture_id, [retained = std::move(player)]() mutable {
                retained.reset();
            });
    }
}

void FvpPlugin::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue> &method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (method_call.method_name() == "CreateRT") {
      auto args = std::get<flutter::EncodableMap>(*method_call.arguments());
      const auto width = (UINT)args[flutter::EncodableValue("width")].LongValue();
      const auto height = (UINT)args[flutter::EncodableValue("height")].LongValue();

      MS_WARN(D3D11CreateDevice(adapter_.Get(), adapter_ ? D3D_DRIVER_TYPE_UNKNOWN : D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0, D3D11_SDK_VERSION, &dev_, nullptr, &ctx_));
      if (!dev_) {
          result->Error("device", "create device failed");
          return;
      }
      ComPtr<ID3D10Multithread> mt;
      if (SUCCEEDED(dev_.As(&mt)))
          mt->SetMultithreadProtected(TRUE);
      D3D11_TEXTURE2D_DESC desc{
        .Width = width,
        .Height = height,
        .MipLevels = 1,
        .ArraySize = 1,
        .Format = DXGI_FORMAT_B8G8R8A8_UNORM, // rgba eglbind error
        .SampleDesc = {
            .Count = 1,
        },
        .Usage = D3D11_USAGE_DEFAULT,
        .BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE,
        .MiscFlags = D3D11_RESOURCE_MISC_SHARED,// | D3D11_RESOURCE_MISC_SHARED_NTHANDLE
      };

      ComPtr<ID3D11Texture2D> tex;
      MS_WARN(dev_->CreateTexture2D(&desc, nullptr, &tex));
      if (!tex) {
          result->Success();
          return;
      }

      const auto handle = args[flutter::EncodableValue("player")].LongValue();
      auto player = make_shared<TexturePlayer>(handle, tex, texture_registrar_);
      const auto texture_id = player->textureId;
      if (texture_id < 0) {
          result->Error("texture", "create shared video texture failed");
          return;
      }
      {
        std::scoped_lock lock(players_mutex_);
        players_[texture_id] = player;
      }
      result->Success(flutter::EncodableValue(texture_id));
  } else if (method_call.method_name() == "ReleaseRT") {
    auto args = std::get<flutter::EncodableMap>(*method_call.arguments());
    const auto texId = args[flutter::EncodableValue("texture")].LongValue();
    std::shared_ptr<Player> player;
    {
        std::scoped_lock lock(players_mutex_);
        const auto it = players_.find(texId);
        if (it != players_.cend()) {
            player = std::move(it->second);
            players_.erase(it);
        }
    }
    // The map contains only TexturePlayer instances. Use a static cast here:
    // this plugin is built with RTTI disabled (/GR-).
    if (auto texture_player = std::static_pointer_cast<TexturePlayer>(player)) {
        // Detach MDK's render callback before Flutter unregisters the texture.
        // This makes the ordering explicit even if the shared_ptr is retained
        // briefly by another teardown path.
        texture_player->stopRendering();
    }
    if (!player) {
        result->Success();
        return;
    }
    // The one-argument overload merely schedules raster-thread removal. An
    // immediate reset freed flt_tex, the descriptor and the DXGI shared handle
    // while Flutter could still be obtaining/compositing them. It also let
    // Dart delete the MDK player and destroy the child engine too early.
    auto reply = std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>(
        std::move(result));
    texture_registrar_->UnregisterTexture(
        texId, [retained = std::move(player), reply]() mutable {
            retained.reset();
            reply->Success();
        });
  } else if (method_call.method_name() == "MixWithOthers") {
    result->Success();
  } else if (method_call.method_name() == "DebugProcessThreadCount") {
    const int count = ProcessThreadCount();
    if (count < 0) {
      result->Success();
    } else {
      result->Success(flutter::EncodableValue(count));
    }
  } else {
    result->NotImplemented();
  }
}

}  // namespace fvp
