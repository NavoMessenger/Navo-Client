#include <windows.h>
#include <appmodel.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.ApplicationModel.h>
#include <winrt/Windows.Services.Store.h>

#include <memory>
#include <string>

#pragma comment(lib, "windowsapp.lib")

void RegisterStoreUpdates(flutter::BinaryMessenger* messenger) {
  using namespace winrt::Windows::Foundation;
  using namespace winrt::Windows::Services::Store;
  using flutter::EncodableValue;
  using Query = IAsyncOperation<Collections::IVectorView<StorePackageUpdate>>;
  flutter::MethodChannel<EncodableValue> channel(
      messenger, "navo/update", &flutter::StandardMethodCodec::GetInstance());
  // The direct installer and MSIX may contain the same binary. Always use the
  // running process's package identity, and fail closed on unexpected errors.
  channel.SetMethodCallHandler([state = std::make_shared<Query>(nullptr)](
                                   const auto& call, auto result) {
    auto& query = *state;
    try {
      UINT32 length = 0;
      const LONG status = GetCurrentPackageFullName(&length, nullptr);
      if (status != ERROR_INSUFFICIENT_BUFFER && status != APPMODEL_ERROR_NO_PACKAGE) {
        result->Error("identity");
        return;
      }
      const bool store = status == ERROR_INSUFFICIENT_BUFFER;
      if (call.method_name() == "channel") {
        result->Success(EncodableValue(store ? "microsoft" : "windows"));
        return;
      }
      if (!store || call.method_name() != "check") {
        result->NotImplemented();
        return;
      }
      // Dart polls only during a check. Never wait on the platform thread or
      // deliver a late callback to an engine that may already have shut down.
      if (!query) {
        query = StoreContext::GetDefault().GetAppAndOptionalStorePackageUpdatesAsync();
      }
      if (query.Status() == AsyncStatus::Started) {
        result->Success(EncodableValue("pending"));
        return;
      }
      auto updates = query.GetResults();
      query = nullptr;
      if (updates.Size() == 0) {
        result->Success();
        return;
      }
      const auto version = updates.GetAt(0).Package().Id().Version();
      result->Success(EncodableValue(std::to_string(version.Major) + "." +
          std::to_string(version.Minor) + "." + std::to_string(version.Build) +
          "." + std::to_string(version.Revision)));
    } catch (const winrt::hresult_error&) {
      query = nullptr;
      result->Error("store");
    }
  });
}
