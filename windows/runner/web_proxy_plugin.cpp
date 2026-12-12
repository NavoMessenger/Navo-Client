#include "web_proxy_plugin.h"
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <WebView2.h>
#include <WebView2EnvironmentOptions.h>
#include <wrl.h>
#include <winhttp.h>
#include <algorithm>
#include <cwctype>
#include <filesystem>
#include <memory>
#include <map>
#include <string>

namespace {
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
std::wstring Wide(const std::string& value) {
  const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), static_cast<int>(value.size()), nullptr, 0);
  if (count <= 0) return {};
  std::wstring out(count, 0);
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), static_cast<int>(value.size()), out.data(), count);
  return out;
}
std::string Utf8(const std::wstring& value) {
  const int count = WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), nullptr, 0, nullptr, nullptr);
  if (count <= 0) return {};
  std::string out(count, 0);
  WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), out.data(), count, nullptr, nullptr);
  return out;
}
std::string Text(const Map& map, const char* key) {
  const auto it = map.find(Value(key));
  if (it == map.end()) return {};
  const auto* value = std::get_if<std::string>(&it->second);
  return value ? *value : std::string();
}
int Number(const Map& map, const char* key) {
  const auto it = map.find(Value(key));
  if (it == map.end()) return 0;
  if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
  if (const auto* v = std::get_if<int64_t>(&it->second)) return static_cast<int>(*v);
  return 0;
}

class Carrier : public std::enable_shared_from_this<Carrier> {
 public:
  std::unique_ptr<flutter::MethodChannel<Value>> channel;
  ComPtr<ICoreWebView2Environment> environment;
  ComPtr<ICoreWebView2Controller> controller;
  ComPtr<ICoreWebView2> view;
  HWND window = nullptr;
  std::map<std::string, std::shared_ptr<Carrier>> probes;
  bool is_probe = false;
  void Dispose() {
    for (auto& probe : probes) probe.second->Dispose();
    probes.clear(); Stop(); channel->SetMethodCallHandler(nullptr);
  }
  int generation = 0;
  std::wstring origin, initial, folder;
  void Stop() {
    ++generation;
    if (controller) controller->Close();
    view.Reset(); controller.Reset(); environment.Reset();
    if (!folder.empty()) {
      // Chromium may retain handles until its process exits. Use a private
      // directory every time; a later process launch reaps only our prefix.
      std::error_code error;
      std::filesystem::remove_all(folder, error);
      folder.clear();
    }
  }
  void Fail(int g) {
    if (g != generation) return;
    Stop();
    channel->InvokeMethod("event", std::make_unique<Value>(Map{
      {Value("generation"),Value(g)}, {Value("kind"),Value("failed")}}));
  }
  bool Allowed(const wchar_t* uri) const {
    if (!uri) return false;
    URL_COMPONENTS parts{}; parts.dwStructSize = sizeof(parts);
    parts.dwHostNameLength = static_cast<DWORD>(-1);
    parts.dwUserNameLength = static_cast<DWORD>(-1);
    parts.dwPasswordLength = static_cast<DWORD>(-1);
    if (!WinHttpCrackUrl(uri, 0, 0, &parts) || parts.nScheme != INTERNET_SCHEME_HTTPS || parts.nPort != 443 || parts.dwUserNameLength || parts.dwPasswordLength) return false;
    std::wstring host(parts.lpszHostName, parts.dwHostNameLength);
    std::transform(host.begin(), host.end(), host.begin(), [](wchar_t c) { return static_cast<wchar_t>(towlower(c)); });
    return L"https://" + host == origin;
  }
  bool AllowedDocument(const wchar_t* uri) const {
    if (!Allowed(uri)) return false;
    const std::wstring value(uri);
    return value == initial || value == initial.substr(0,initial.find(L'#')) ||
      value == initial.substr(0,initial.find_first_of(L"?#"));
  }
  void Start(const Map& args) {
    Stop(); generation = Number(args,"generation");
    const int g = generation;
    origin = Wide(Text(args,"origin")); initial = Wide(Text(args,"url"));
    const auto script = Wide(Text(args,"script"));
    if (!Allowed(initial.c_str()) || script.empty()) { Fail(g); return; }
    wchar_t temporary[MAX_PATH]{};
    if (!GetTempPathW(MAX_PATH,temporary)) { Fail(g); return; }
    GUID guid{}; if (FAILED(CoCreateGuid(&guid))) { Fail(g); return; }
    wchar_t id[40]{}; StringFromGUID2(guid,id,40);
    folder = std::wstring(temporary) + L"navo-web-proxy-" + std::to_wstring(GetCurrentProcessId()) + L"-" + id;
    auto options = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
    options->put_AdditionalBrowserArguments(L"--force-webrtc-ip-handling-policy=disable_non_proxied_udp");
    auto self = shared_from_this();
    const HRESULT hr = CreateCoreWebView2EnvironmentWithOptions(nullptr,folder.c_str(),options.Get(),
      Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>([self,g,script](HRESULT error, ICoreWebView2Environment* env)->HRESULT {
        if (g != self->generation) return S_OK;
        if (FAILED(error) || !env) { self->Fail(g); return S_OK; }
        self->environment = env;
        const HRESULT created = env->CreateCoreWebView2Controller(self->window,
          Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>([self,g,script](HRESULT err, ICoreWebView2Controller* control)->HRESULT {
            if (g != self->generation) { if (control) control->Close(); return S_OK; }
            if (FAILED(err) || !control) { self->Fail(g); return S_OK; }
            self->controller = control;
            control->put_IsVisible(FALSE);
            RECT bounds{0,0,1,1}; control->put_Bounds(bounds);
            if (FAILED(control->get_CoreWebView2(&self->view)) || !self->view) { self->Fail(g); return S_OK; }
            self->Configure(g,script); return S_OK;
          }).Get());
        if (FAILED(created)) self->Fail(g);
        return S_OK;
      }).Get());
    if (FAILED(hr)) Fail(g);
  }
  void Configure(int g, const std::wstring& script) {
    ComPtr<ICoreWebView2Settings> settings;
    view->get_Settings(&settings);
    if (!settings) { Fail(g); return; }
    settings->put_IsScriptEnabled(TRUE);
    settings->put_AreDevToolsEnabled(FALSE);
    settings->put_AreDefaultContextMenusEnabled(FALSE);
    settings->put_AreDefaultScriptDialogsEnabled(FALSE);
    settings->put_IsStatusBarEnabled(FALSE);
    settings->put_IsWebMessageEnabled(TRUE);
    std::weak_ptr<Carrier> weak = shared_from_this();
    EventRegistrationToken token{};
    view->add_NavigationStarting(Callback<ICoreWebView2NavigationStartingEventHandler>([weak,g](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args)->HRESULT {
      auto self = weak.lock(); LPWSTR uri = nullptr; args->get_Uri(&uri);
      BOOL redirect = FALSE; args->get_IsRedirected(&redirect);
      const bool valid = self && self->generation == g && !redirect && self->Allowed(uri) && uri && self->initial == uri;
      if (!valid) args->put_Cancel(TRUE);
      CoTaskMemFree(uri); if (!valid && self && self->generation == g) self->Fail(g); return S_OK;
    }).Get(),&token);
    view->add_WebMessageReceived(Callback<ICoreWebView2WebMessageReceivedEventHandler>([weak,g](ICoreWebView2*, ICoreWebView2WebMessageReceivedEventArgs* args)->HRESULT {
      auto self = weak.lock(); if (!self || self->generation != g) return S_OK;
      LPWSTR source = nullptr; args->get_Source(&source);
      const bool valid = self->AllowedDocument(source); CoTaskMemFree(source);
      if (!valid) return S_OK;
      LPWSTR message = nullptr;
      if (SUCCEEDED(args->TryGetWebMessageAsString(&message)) && message) {
        const std::wstring raw(message); CoTaskMemFree(message);
        if (raw.size() > 1400000) { self->Fail(g); return S_OK; }
        self->channel->InvokeMethod("event", std::make_unique<Value>(Map{
          {Value("generation"),Value(g)}, {Value("kind"),Value("message")}, {Value("message"),Value(Utf8(raw))}}));
      }
      return S_OK;
    }).Get(),&token);
    view->add_PermissionRequested(Callback<ICoreWebView2PermissionRequestedEventHandler>([](ICoreWebView2*, ICoreWebView2PermissionRequestedEventArgs* args)->HRESULT {
      args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY); return S_OK;
    }).Get(),&token);
    view->add_NewWindowRequested(Callback<ICoreWebView2NewWindowRequestedEventHandler>([](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args)->HRESULT {
      args->put_Handled(TRUE); return S_OK;
    }).Get(),&token);
    view->add_ProcessFailed(Callback<ICoreWebView2ProcessFailedEventHandler>([weak,g](ICoreWebView2*, ICoreWebView2ProcessFailedEventArgs*)->HRESULT {
      if (auto self = weak.lock()) self->Fail(g); return S_OK;
    }).Get(),&token);
    ComPtr<ICoreWebView2_4> downloads;
    if (SUCCEEDED(view.As(&downloads))) {
      downloads->add_DownloadStarting(Callback<ICoreWebView2DownloadStartingEventHandler>([](ICoreWebView2*, ICoreWebView2DownloadStartingEventArgs* args)->HRESULT {
        args->put_Cancel(TRUE); return S_OK;
      }).Get(),&token);
    } else { Fail(g); return; }
    view->AddWebResourceRequestedFilter(L"*",COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);
    view->add_WebResourceRequested(Callback<ICoreWebView2WebResourceRequestedEventHandler>([weak,g](ICoreWebView2*, ICoreWebView2WebResourceRequestedEventArgs* args)->HRESULT {
      auto self = weak.lock(); if (!self || self->generation != g) return S_OK;
      ComPtr<ICoreWebView2WebResourceRequest> request; args->get_Request(&request);
      LPWSTR uri = nullptr; if (request) request->get_Uri(&uri);
      std::wstring networkUri = uri ? uri : L"";
      if (networkUri.rfind(L"wss://",0) == 0) networkUri.replace(0,6,L"https://");
      const bool valid = self->Allowed(networkUri.c_str()); CoTaskMemFree(uri);
      if (!valid) {
        ComPtr<ICoreWebView2WebResourceResponse> response;
        self->environment->CreateWebResourceResponse(nullptr,403,L"Blocked",L"",&response);
        args->put_Response(response.Get());
      }
      return S_OK;
    }).Get(),&token);
    view->AddScriptToExecuteOnDocumentCreated(script.c_str(),
      Callback<ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler>([weak,g](HRESULT hr, LPCWSTR)->HRESULT {
        auto self = weak.lock(); if (!self || self->generation != g) return S_OK;
        if (FAILED(hr) || FAILED(self->view->Navigate(self->initial.c_str()))) self->Fail(g);
        return S_OK;
      }).Get());
  }
};
std::shared_ptr<Carrier> owner;
std::shared_ptr<Carrier> MakeCarrier(flutter::FlutterEngine* engine, HWND window, const std::string& channel_name);
void ReapOldProfiles() {
  wchar_t temporary[MAX_PATH]{};
  if (!GetTempPathW(MAX_PATH, temporary)) return;
  std::error_code error;
  const std::wstring prefix = L"navo-web-proxy-";
  for (const auto& entry : std::filesystem::directory_iterator(temporary, error)) {
    const auto name = entry.path().filename().wstring();
    if (name.rfind(prefix, 0) != 0) continue;
    const auto start = name.c_str() + prefix.size();
    wchar_t* end = nullptr;
    const DWORD pid = static_cast<DWORD>(wcstoul(start, &end, 10));
    if (!pid || !end || *end != L'-') continue;
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (process) { CloseHandle(process); continue; }
    // Access-denied processes may still be alive; only reap absent owners.
    if (GetLastError() == ERROR_INVALID_PARAMETER) std::filesystem::remove_all(entry.path(), error);
  }
}
}
namespace {
std::shared_ptr<Carrier> MakeCarrier(flutter::FlutterEngine* engine, HWND window, const std::string& channel_name) {
  auto self = std::make_shared<Carrier>(); self->window = window;
  self->is_probe = channel_name != "navo/web_proxy";
  self->channel = std::make_unique<flutter::MethodChannel<Value>>(engine->messenger(),channel_name,&flutter::StandardMethodCodec::GetInstance());
  self->channel->SetMethodCallHandler([self,engine](const flutter::MethodCall<Value>& call, std::unique_ptr<flutter::MethodResult<Value>> result) {
    if (call.method_name() == "stop") { self->Stop(); result->Success(); return; }
    const auto* args = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
    if (!args) { result->Error("arguments","Invalid WEB arguments"); return; }
    if (call.method_name() == "createProbe") {
      const auto id = Text(*args,"id");
      if (self->is_probe || id.empty() || id.size() > 20 ||
          id.find_first_not_of("0123456789") != std::string::npos ||
          self->probes.size() >= 2 || self->probes.count(id)) {
        result->Error("web_proxy_probe_busy","WEB probe unavailable"); return;
      }
      self->probes[id] = MakeCarrier(engine,self->window,"navo/web_proxy/probe/" + id);
      result->Success();
    } else if (call.method_name() == "disposeProbe") {
      const auto it = self->probes.find(Text(*args,"id"));
      if (!self->is_probe && it != self->probes.end()) { it->second->Dispose(); self->probes.erase(it); }
      result->Success();
    } else if (call.method_name() == "start") { self->Start(*args); result->Success(); }
    else if (call.method_name() == "send") {
      const auto text = Text(*args,"message");
      if (Number(*args,"generation") == self->generation && self->view && text.size() <= 1400000) {
        const auto script = L"window.__navoWebProxyReceive(" + Wide(text) + L");";
        const int g = self->generation;
        std::weak_ptr<Carrier> weak = self;
        self->view->ExecuteScript(script.c_str(),Callback<ICoreWebView2ExecuteScriptCompletedHandler>([weak,g](HRESULT hr,LPCWSTR)->HRESULT {
          if (FAILED(hr)) { if (auto value = weak.lock()) value->Fail(g); } return S_OK;
        }).Get());
      }
      result->Success();
    } else result->NotImplemented();
  });
  return self;
}
}
void RegisterNavoWebProxy(flutter::FlutterEngine* engine, HWND window) {
  ReapOldProfiles();
  owner = MakeCarrier(engine,window,"navo/web_proxy");
}
void StopNavoWebProxy() {
  if (owner) { owner->Dispose(); owner.reset(); }
}
