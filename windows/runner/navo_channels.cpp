#include "navo_channels.h"

#include "desktop_composer_camera.h"
#include "desktop_voice_recorder.h"

#include <windows.h>
#include <wincrypt.h>
#include <shellapi.h>
#include <shlobj.h>

#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <filesystem>
#include <fstream>
#include <memory>
#include <optional>
#include <string>
#include <vector>
#include <thread>
#include <mutex>
#include <condition_variable>
#include <deque>
#include <stdexcept>
#include <utility>

#pragma comment(lib, "Crypt32.lib")

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodChannel;
using flutter::MethodResult;

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return L"";
  const int size = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  std::wstring out(size - 1, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, out.data(), size);
  return out;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return "";
  const int size =
      WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, nullptr, 0, nullptr, nullptr);
  std::string out(size - 1, '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, out.data(), size, nullptr, nullptr);
  return out;
}

std::filesystem::path BackupDir() {
  wchar_t* appdata = nullptr;
  size_t len = 0;
  if (_wdupenv_s(&appdata, &len, L"LOCALAPPDATA") != 0 || !appdata) {
    return {};
  }
  const std::filesystem::path root = std::filesystem::path(appdata);
  free(appdata);
  const std::filesystem::path dir = root / L"im.navo.app" / L"sessionsbackup";
  const std::filesystem::path legacy = root / L"ad.neko.mithka" / L"sessionsbackup";
  std::error_code ec;
  if (!std::filesystem::exists(dir, ec) && std::filesystem::exists(legacy, ec)) {
    std::filesystem::create_directories(dir.parent_path(), ec);
    std::filesystem::copy(legacy, dir,
                          std::filesystem::copy_options::recursive |
                              std::filesystem::copy_options::skip_existing,
                          ec);
  }
  std::filesystem::create_directories(dir, ec);
  return dir;
}

std::optional<std::vector<uint8_t>> Protect(const std::vector<uint8_t>& plain) {
  DATA_BLOB in{};
  in.pbData = const_cast<BYTE*>(plain.data());
  in.cbData = static_cast<DWORD>(plain.size());
  DATA_BLOB out{};
  if (!CryptProtectData(&in, L"navo-session", nullptr, nullptr, nullptr, 0, &out)) {
    return std::nullopt;
  }
  std::vector<uint8_t> protected_bytes(out.pbData, out.pbData + out.cbData);
  LocalFree(out.pbData);
  return protected_bytes;
}

std::optional<std::vector<uint8_t>> Unprotect(const std::vector<uint8_t>& protected_bytes) {
  DATA_BLOB in{};
  in.pbData = const_cast<BYTE*>(protected_bytes.data());
  in.cbData = static_cast<DWORD>(protected_bytes.size());
  DATA_BLOB out{};
  if (!CryptUnprotectData(&in, nullptr, nullptr, nullptr, nullptr, 0, &out)) {
    return std::nullopt;
  }
  std::vector<uint8_t> plain(out.pbData, out.pbData + out.cbData);
  LocalFree(out.pbData);
  return plain;
}

void HandleAccountBackup(const flutter::MethodCall<EncodableValue>& call,
                         std::unique_ptr<MethodResult<EncodableValue>> result) {
  const auto& method = call.method_name();
  if (method == "isSupported") {
    result->Success(EncodableValue(true));
    return;
  }
  const auto dir = BackupDir();
  if (dir.empty()) {
    result->Error("account_backup_failed", "LOCALAPPDATA unavailable");
    return;
  }
  if (method == "saveSession") {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    if (!args) {
      result->Error("account_backup_failed", "Invalid arguments");
      return;
    }
    auto id_it = args->find(EncodableValue("id"));
    auto data_it = args->find(EncodableValue("data"));
    if (id_it == args->end() || data_it == args->end()) {
      result->Error("account_backup_failed", "Invalid arguments");
      return;
    }
    const auto* id_v = std::get_if<std::string>(&id_it->second);
    const auto* data_v = std::get_if<std::vector<uint8_t>>(&data_it->second);
    if (!id_v || !data_v || id_v->empty()) {
      result->Error("account_backup_failed", "Invalid arguments");
      return;
    }
    auto protected_bytes = Protect(*data_v);
    if (!protected_bytes) {
      result->Error("account_backup_failed", "DPAPI protect failed");
      return;
    }
    const auto path = dir / (Utf8ToWide(*id_v) + L".bin");
    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    out.write(reinterpret_cast<const char*>(protected_bytes->data()),
              static_cast<std::streamsize>(protected_bytes->size()));
    result->Success();
    return;
  }
  if (method == "getAllSessions") {
    EncodableList items;
    int undecryptable_count = 0;
    std::error_code ec;
    for (const auto& entry : std::filesystem::directory_iterator(dir, ec)) {
      if (!entry.is_regular_file()) continue;
      std::ifstream in(entry.path(), std::ios::binary);
      std::vector<uint8_t> buf((std::istreambuf_iterator<char>(in)),
                               std::istreambuf_iterator<char>());
      auto plain = Unprotect(buf);
      if (!plain) {
        undecryptable_count += 1;
        continue;
      }
      items.emplace_back(*plain);
    }
    EncodableMap payload;
    payload[EncodableValue("sessions")] = EncodableValue(items);
    payload[EncodableValue("undecryptableCount")] =
        EncodableValue(undecryptable_count);
    result->Success(EncodableValue(payload));
    return;
  }
  if (method == "deleteSession") {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    if (!args) {
      result->Error("account_backup_failed", "Invalid arguments");
      return;
    }
    auto id_it = args->find(EncodableValue("id"));
    if (id_it == args->end()) {
      result->Error("account_backup_failed", "Invalid arguments");
      return;
    }
    const auto* id_v = std::get_if<std::string>(&id_it->second);
    if (!id_v || id_v->empty()) {
      result->Error("account_backup_failed", "Invalid arguments");
      return;
    }
    std::error_code ec;
    std::filesystem::remove(dir / (Utf8ToWide(*id_v) + L".bin"), ec);
    result->Success();
    return;
  }
  if (method == "deleteAllSessions") {
    std::error_code ec;
    for (const auto& entry : std::filesystem::directory_iterator(dir, ec)) {
      std::filesystem::remove(entry.path(), ec);
    }
    result->Success();
    return;
  }
  result->NotImplemented();
}

std::optional<EncodableMap> ReadClipboardImage() {
  if (!OpenClipboard(nullptr)) return std::nullopt;
  HANDLE handle = GetClipboardData(CF_DIB);
  if (!handle) {
    CloseClipboard();
    return std::nullopt;
  }
  const auto* dib = static_cast<const BITMAPINFO*>(GlobalLock(handle));
  if (!dib) {
    CloseClipboard();
    return std::nullopt;
  }
  const size_t dib_size = GlobalSize(handle);
  if (dib_size < sizeof(BITMAPINFOHEADER) || dib_size > 128u * 1024u * 1024u) {
    GlobalUnlock(handle);
    CloseClipboard();
    throw std::length_error("Clipboard bitmap is too large or invalid");
  }
  // Include a palette / external bit masks in the BMP pixel offset. Validate
  // before reading header fields; clipboard payloads are externally supplied.
  const auto& header = dib->bmiHeader;
  const DWORD compression = header.biCompression;
  const WORD bits = header.biBitCount;
  const bool valid_bits = bits == 1 || bits == 4 || bits == 8 || bits == 16 || bits == 24 || bits == 32;
  size_t offset = header.biSize;
  if (header.biSize == sizeof(BITMAPINFOHEADER)) {
    if (compression == BI_BITFIELDS) offset += 3 * sizeof(DWORD);
    if (compression == 6) offset += 4 * sizeof(DWORD);
  }
  const uint64_t colors = header.biClrUsed ? header.biClrUsed : (bits <= 8 ? (1ull << bits) : 0);
  const uint64_t pixel_offset = offset + colors * sizeof(RGBQUAD);
  if (!valid_bits || header.biPlanes != 1 || header.biSize < sizeof(BITMAPINFOHEADER) ||
      header.biSize > dib_size || pixel_offset >= dib_size ||
      (compression != BI_RGB && compression != BI_BITFIELDS && compression != 6)) {
    GlobalUnlock(handle);
    CloseClipboard();
    throw std::runtime_error("Unsupported clipboard bitmap layout");
  }
  std::vector<uint8_t> bmp(sizeof(BITMAPFILEHEADER) + dib_size);
  BITMAPFILEHEADER file_header{};
  file_header.bfType = 0x4D42;
  file_header.bfSize = static_cast<DWORD>(bmp.size());
  file_header.bfOffBits = static_cast<DWORD>(sizeof(BITMAPFILEHEADER) + pixel_offset);
  memcpy(bmp.data(), &file_header, sizeof(file_header));
  memcpy(bmp.data() + sizeof(file_header), dib, dib_size);
  GlobalUnlock(handle);
  CloseClipboard();
  EncodableMap map;
  map[EncodableValue("mimeType")] = EncodableValue("image/bmp");
  map[EncodableValue("data")] = EncodableValue(std::move(bmp));
  return map;
}

EncodableList ReadClipboardFiles() {
  EncodableList paths;
  if (!OpenClipboard(nullptr)) return paths;
  HANDLE handle = GetClipboardData(CF_HDROP);
  if (!handle) {
    CloseClipboard();
    return paths;
  }
  const auto drop = static_cast<HDROP>(handle);
  const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; ++i) {
    const UINT len = DragQueryFileW(drop, i, nullptr, 0);
    if (len == 0) continue;
    std::wstring wpath(len, L'\0');
    DragQueryFileW(drop, i, wpath.data(), len + 1);
    paths.emplace_back(WideToUtf8(wpath));
  }
  CloseClipboard();
  return paths;
}

// One bounded worker per engine. Replies are marshalled through an owned
// message-only window and discarded before the engine/registrar is destroyed.
class ClipboardReadWorker : public flutter::Plugin {
 public:
  ClipboardReadWorker() {
    WNDCLASSW wc{};
    wc.lpfnWndProc = WindowProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"NavoClipboardReplies";
    RegisterClassW(&wc);
    window_ = CreateWindowExW(0, wc.lpszClassName, L"", 0, 0, 0, 0, 0,
                              HWND_MESSAGE, nullptr, wc.hInstance, this);
    if (window_) worker_ = std::thread([this] { Run(); });
  }
  ~ClipboardReadWorker() override {
    { std::lock_guard<std::mutex> lock(mutex_); stopped_ = true; requests_.clear(); }
    wake_.notify_all();
    if (worker_.joinable()) worker_.join();
    for (const auto& reply : replies_) { if (!reply.file.empty()) { std::error_code ec; std::filesystem::remove(reply.file, ec); } }
    replies_.clear();
    if (window_) DestroyWindow(window_);
  }
  void Read(bool image, std::unique_ptr<MethodResult<EncodableValue>> result) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!window_ || stopped_ || requests_.size() >= 2) {
      result->Error("clipboard_busy", "Clipboard reader is busy");
      return;
    }
    requests_.push_back({image, std::move(result)});
    wake_.notify_one();
  }
 private:
  struct Request { bool image; std::unique_ptr<MethodResult<EncodableValue>> result; };
  struct Reply { std::unique_ptr<MethodResult<EncodableValue>> result; EncodableValue value; std::string error; std::filesystem::path file; };
  static constexpr UINT kReply = WM_APP + 113;
  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    auto* self = reinterpret_cast<ClipboardReadWorker*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
      self = static_cast<ClipboardReadWorker*>(reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
      SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    if (message == kReply && self) { self->Drain(); return 0; }
    return DefWindowProcW(window, message, wparam, lparam);
  }
  void Drain() {
    std::deque<Reply> replies;
    { std::lock_guard<std::mutex> lock(mutex_); replies.swap(replies_); }
    for (auto& reply : replies) {
      if (reply.error.empty()) reply.result->Success(reply.value);
      else reply.result->Error("clipboard_read_failed", reply.error);
    }
  }
  void Run() {
    for (;;) {
      Request request;
      { std::unique_lock<std::mutex> lock(mutex_);
        wake_.wait(lock, [this] { return stopped_ || !requests_.empty(); });
        if (stopped_) return;
        request = std::move(requests_.front()); requests_.pop_front();
      }
      Reply reply{std::move(request.result), EncodableValue(), ""};
      std::filesystem::path temporary;
      try {
        if (!request.image) { reply.value = EncodableValue(ReadClipboardFiles()); }
        else if (auto image = ReadClipboardImage()) {
          const auto& bytes = std::get<std::vector<uint8_t>>(image->at(EncodableValue("data")));
          wchar_t directory[MAX_PATH + 1]{}, filename[MAX_PATH + 1]{};
          if (!GetTempPathW(MAX_PATH, directory) || !GetTempFileNameW(directory, L"nvc", 0, filename)) throw std::runtime_error("Unable to create clipboard file");
          temporary = filename;
          auto bitmap = temporary;
          bitmap.replace_extension(L".bmp");
          if (!MoveFileW(temporary.c_str(), bitmap.c_str())) throw std::runtime_error("Unable to name clipboard image");
          temporary = bitmap;
          reply.file = temporary;
          std::ofstream stream(temporary, std::ios::binary | std::ios::trunc);
          stream.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
          stream.close();
          if (!stream) throw std::runtime_error("Unable to write clipboard file");
          EncodableMap map;
          map[EncodableValue("path")] = EncodableValue(WideToUtf8(temporary.wstring()));
          map[EncodableValue("mimeType")] = EncodableValue("image/bmp");
          map[EncodableValue("owned")] = EncodableValue(true);
          reply.value = EncodableValue(std::move(map));
        }
      } catch (const std::exception& error) {
        if (!temporary.empty()) { std::error_code ec; std::filesystem::remove(temporary, ec); }
        reply.error = error.what();
      }
      { std::lock_guard<std::mutex> lock(mutex_);
        if (stopped_) { if (!temporary.empty()) { std::error_code ec; std::filesystem::remove(temporary, ec); } return; }
        replies_.push_back(std::move(reply));
      }
      PostMessageW(window_, kReply, 0, 0);
    }
  }
  HWND window_ = nullptr;
  std::mutex mutex_;
  std::condition_variable wake_;
  bool stopped_ = false;
  std::thread worker_;
  std::deque<Request> requests_;
  std::deque<Reply> replies_;
};

bool WriteClipboardImage(const std::vector<uint8_t>& bytes,
                         const std::string& mime_type) {
  if (bytes.empty()) return false;
  if (!OpenClipboard(nullptr)) return false;
  EmptyClipboard();

  // Prefer PNG format (supported by Chromium / modern Win32 apps).
  const UINT png_format = RegisterClipboardFormatW(L"PNG");
  if (png_format != 0 &&
      (mime_type.find("png") != std::string::npos || mime_type.empty() ||
       mime_type.find("jpeg") != std::string::npos ||
       mime_type.find("jpg") != std::string::npos ||
       mime_type.find("gif") != std::string::npos ||
       mime_type.find("bmp") != std::string::npos)) {
    HGLOBAL mem = GlobalAlloc(GMEM_MOVEABLE, bytes.size());
    if (mem) {
      void* locked = GlobalLock(mem);
      if (locked) {
        memcpy(locked, bytes.data(), bytes.size());
        GlobalUnlock(mem);
        if (!SetClipboardData(png_format, mem)) {
          GlobalFree(mem);
        }
      } else {
        GlobalFree(mem);
      }
    }
  }

  // Also publish CF_DIB when payload is already a BMP (from our reader).
  if (bytes.size() > sizeof(BITMAPFILEHEADER) && bytes[0] == 'B' &&
      bytes[1] == 'M') {
    const auto* file_header =
        reinterpret_cast<const BITMAPFILEHEADER*>(bytes.data());
    if (file_header->bfOffBits < bytes.size()) {
      const size_t dib_size = bytes.size() - sizeof(BITMAPFILEHEADER);
      HGLOBAL dib_mem = GlobalAlloc(GMEM_MOVEABLE, dib_size);
      if (dib_mem) {
        void* locked = GlobalLock(dib_mem);
        if (locked) {
          memcpy(locked, bytes.data() + sizeof(BITMAPFILEHEADER), dib_size);
          GlobalUnlock(dib_mem);
          if (!SetClipboardData(CF_DIB, dib_mem)) {
            GlobalFree(dib_mem);
          }
        } else {
          GlobalFree(dib_mem);
        }
      }
    }
  }

  CloseClipboard();
  return true;
}

bool WriteClipboardFiles(const std::vector<std::wstring>& paths) {
  if (paths.empty()) return false;
  size_t chars = 1;  // final double-null
  for (const auto& path : paths) {
    chars += path.size() + 1;
  }
  const SIZE_T bytes =
      sizeof(DROPFILES) + chars * sizeof(wchar_t);
  HGLOBAL mem = GlobalAlloc(GHND, bytes);
  if (!mem) return false;
  auto* drop = static_cast<DROPFILES*>(GlobalLock(mem));
  if (!drop) {
    GlobalFree(mem);
    return false;
  }
  drop->pFiles = sizeof(DROPFILES);
  drop->fWide = TRUE;
  auto* dest = reinterpret_cast<wchar_t*>(
      reinterpret_cast<uint8_t*>(drop) + sizeof(DROPFILES));
  for (const auto& path : paths) {
    memcpy(dest, path.c_str(), (path.size() + 1) * sizeof(wchar_t));
    dest += path.size() + 1;
  }
  *dest = L'\0';
  GlobalUnlock(mem);
  if (!OpenClipboard(nullptr)) {
    GlobalFree(mem);
    return false;
  }
  EmptyClipboard();
  if (!SetClipboardData(CF_HDROP, mem)) {
    GlobalFree(mem);
    CloseClipboard();
    return false;
  }
  CloseClipboard();
  return true;
}

void HandleClipboardWriteImage(const flutter::MethodCall<EncodableValue>& call,
                               std::unique_ptr<MethodResult<EncodableValue>> result) {
  const auto* args = std::get_if<EncodableMap>(call.arguments());
  if (!args) {
    result->Error("invalid_arguments", "writeImage requires a map");
    return;
  }
  auto data_it = args->find(EncodableValue("data"));
  if (data_it == args->end()) {
    result->Error("invalid_arguments", "writeImage requires data");
    return;
  }
  const auto* bytes = std::get_if<std::vector<uint8_t>>(&data_it->second);
  if (!bytes || bytes->empty()) {
    result->Error("invalid_arguments", "writeImage data is empty");
    return;
  }
  std::string mime = "image/png";
  auto mime_it = args->find(EncodableValue("mimeType"));
  if (mime_it != args->end()) {
    if (const auto* s = std::get_if<std::string>(&mime_it->second)) {
      mime = *s;
    }
  }
  if (!WriteClipboardImage(*bytes, mime)) {
    result->Error("clipboard_write_failed", "Unable to write image to clipboard");
    return;
  }
  result->Success();
}

void HandleClipboardWriteFiles(const flutter::MethodCall<EncodableValue>& call,
                               std::unique_ptr<MethodResult<EncodableValue>> result) {
  const auto* args = std::get_if<EncodableMap>(call.arguments());
  if (!args) {
    result->Error("invalid_arguments", "writeFiles requires a map");
    return;
  }
  auto paths_it = args->find(EncodableValue("paths"));
  if (paths_it == args->end()) {
    result->Error("invalid_arguments", "writeFiles requires paths");
    return;
  }
  const auto* list = std::get_if<EncodableList>(&paths_it->second);
  if (!list || list->empty()) {
    result->Error("invalid_arguments", "writeFiles paths is empty");
    return;
  }
  std::vector<std::wstring> wide_paths;
  for (const auto& item : *list) {
    const auto* path = std::get_if<std::string>(&item);
    if (!path || path->empty()) continue;
    const auto wide = Utf8ToWide(*path);
    if (GetFileAttributesW(wide.c_str()) == INVALID_FILE_ATTRIBUTES) continue;
    if (GetFileAttributesW(wide.c_str()) & FILE_ATTRIBUTE_DIRECTORY) continue;
    wide_paths.push_back(wide);
  }
  if (wide_paths.empty()) {
    result->Error("invalid_arguments", "writeFiles found no readable files");
    return;
  }
  if (!WriteClipboardFiles(wide_paths)) {
    result->Error("clipboard_write_failed", "Unable to write files to clipboard");
    return;
  }
  result->Success();
}

EncodableList ListFonts() {
  EncodableList fonts;
  LOGFONTW lf{};
  lf.lfCharSet = DEFAULT_CHARSET;
  HDC hdc = GetDC(nullptr);
  EnumFontFamiliesExW(
      hdc, &lf,
      [](const LOGFONTW* logfont, const TEXTMETRICW*, DWORD, LPARAM lparam) -> int {
        auto* out = reinterpret_cast<EncodableList*>(lparam);
        out->emplace_back(WideToUtf8(logfont->lfFaceName));
        return 1;
      },
      reinterpret_cast<LPARAM>(&fonts), 0);
  ReleaseDC(nullptr, hdc);
  return fonts;
}

HWND FindFlutterWindow() {
  return FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", nullptr);
}

WINDOWPLACEMENT g_window_placement = {sizeof(g_window_placement)};
LONG_PTR g_window_style = 0;
bool g_is_fullscreen = false;

void SetDesktopFullScreen(bool enabled) {
  HWND hwnd = FindFlutterWindow();
  if (!hwnd) return;
  if (enabled == g_is_fullscreen) return;

  if (enabled) {
    g_window_placement.length = sizeof(g_window_placement);
    GetWindowPlacement(hwnd, &g_window_placement);
    g_window_style = GetWindowLongPtr(hwnd, GWL_STYLE);

    MONITORINFO mi = {sizeof(mi)};
    GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi);
    SetWindowLongPtr(hwnd, GWL_STYLE,
                     g_window_style & ~(WS_CAPTION | WS_THICKFRAME));
    SetWindowPos(hwnd, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top,
                 mi.rcMonitor.right - mi.rcMonitor.left,
                 mi.rcMonitor.bottom - mi.rcMonitor.top,
                 SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    g_is_fullscreen = true;
  } else {
    SetWindowLongPtr(hwnd, GWL_STYLE, g_window_style);
    SetWindowPlacement(hwnd, &g_window_placement);
    SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED |
                     SWP_SHOWWINDOW);
    g_is_fullscreen = false;
  }
}

void ExitDesktopFullScreenIfNeededImpl() {
  if (!g_is_fullscreen) return;
  HWND hwnd = FindFlutterWindow();
  if (!hwnd) {
    g_is_fullscreen = false;
    return;
  }
  // Restore chrome/placement without SHOWWINDOW — caller is about to hide.
  SetWindowLongPtr(hwnd, GWL_STYLE, g_window_style);
  SetWindowPlacement(hwnd, &g_window_placement);
  SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED |
                   SWP_NOACTIVATE);
  g_is_fullscreen = false;
}

void HandleDesktopWindow(const flutter::MethodCall<EncodableValue>& call,
                         std::unique_ptr<MethodResult<EncodableValue>> result) {
  if (call.method_name() == "isFullScreen") {
    result->Success(EncodableValue(g_is_fullscreen));
    return;
  }
  if (call.method_name() == "setFullScreen") {
    bool enabled = false;
    if (const auto* value = std::get_if<bool>(call.arguments())) {
      enabled = *value;
    }
    SetDesktopFullScreen(enabled);
    result->Success();
    return;
  }
  if (call.method_name() == "activate") {
    // Bring the main window to front (e.g. tg:// links arriving while the
    // app is running in the background).
    if (HWND hwnd = FindFlutterWindow()) {
      if (IsIconic(hwnd)) {
        ShowWindow(hwnd, SW_RESTORE);
      }
      SetForegroundWindow(hwnd);
    }
    result->Success();
    return;
  }
  result->NotImplemented();
}

}  // namespace

void NavoExitDesktopFullScreenIfNeeded() {
  ExitDesktopFullScreenIfNeededImpl();
}

void RegisterNavoRefreshRate(flutter::FlutterEngine* engine, HWND window) {
  if (!engine || !window) return;
  auto channel = std::make_unique<MethodChannel<EncodableValue>>(
      engine->messenger(), "navo/refresh_rate",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([window](const auto& call, auto result) {
    if (call.method_name() != "snapshot" && call.method_name() != "setInteraction") {
      result->NotImplemented(); return;
    }
    EncodableMap values{{EncodableValue("source"), EncodableValue("windows_nominal_mode")}};
    const auto monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
    MONITORINFOEXW info{};
    info.cbSize = sizeof(info);
    if (IsWindow(window) && GetMonitorInfoW(monitor, &info)) {
      DEVMODEW mode{};
      mode.dmSize = sizeof(mode);
      if (EnumDisplaySettingsW(info.szDevice, ENUM_CURRENT_SETTINGS, &mode) &&
          mode.dmDisplayFrequency > 1) {
        values[EncodableValue("systemHz")] = EncodableValue(static_cast<double>(mode.dmDisplayFrequency));
      }
      // Opaque, process-lifetime identity; do not expose the device name.
      values[EncodableValue("displayToken")] = EncodableValue(
          static_cast<int64_t>(reinterpret_cast<intptr_t>(monitor)));
    }
    SYSTEM_POWER_STATUS power{};
    if (GetSystemPowerStatus(&power)) {
      values[EncodableValue("powerSave")] = EncodableValue(power.SystemStatusFlag == 1);
    }
    result->Success(EncodableValue(values));
  });
  // The messenger owns the handler until the engine is destroyed.
}

void RegisterStoreUpdates(flutter::BinaryMessenger* messenger);

void RegisterNavoChannels(flutter::FlutterEngine* engine, HWND main_window) {
  if (!engine) return;
  RegisterNavoRefreshRate(engine, main_window);
  const auto messenger = engine->messenger();
  const auto& codec = flutter::StandardMethodCodec::GetInstance();

  RegisterStoreUpdates(messenger);
  auto telegram_protocol = std::make_unique<MethodChannel<EncodableValue>>(
      messenger, "navo/telegram_protocol_handler", &codec);
  telegram_protocol->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "status") {
      // Windows 10+ intentionally owns default-association selection. Avoid
      // reading or modifying UserChoice from inside the application.
      result->Success(EncodableValue("systemManaged"));
      return;
    }
    if (call.method_name() == "requestDefault") {
      const auto opened = reinterpret_cast<INT_PTR>(ShellExecuteW(
          nullptr, L"open",
          L"ms-settings:defaultapps?registeredAppUser=Navo", nullptr, nullptr,
          SW_SHOWNORMAL));
      result->Success(EncodableValue(opened > 32));
      return;
    }
    result->NotImplemented();
  });
  telegram_protocol.release();

  auto download_storage = std::make_unique<MethodChannel<EncodableValue>>(
      messenger, "navo/download_storage", &codec);
  download_storage->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() != "availableBytes") {
      result->NotImplemented();
      return;
    }
    std::filesystem::path target = std::filesystem::temp_directory_path();
    if (const auto* args = std::get_if<EncodableMap>(call.arguments())) {
      const auto it = args->find(EncodableValue("path"));
      if (it != args->end()) {
        if (const auto* value = std::get_if<std::string>(&it->second);
            value && !value->empty()) {
          target = std::filesystem::path(
              std::u8string(value->begin(), value->end()));
        }
      }
    }
    while (!target.empty() && !std::filesystem::exists(target)) {
      target = target.parent_path();
    }
    ULARGE_INTEGER available{};
    if (target.empty() ||
        !GetDiskFreeSpaceExW(target.c_str(), &available, nullptr, nullptr)) {
      result->Error("storage_unavailable", "Unable to read free disk space");
      return;
    }
    result->Success(EncodableValue(static_cast<int64_t>(available.QuadPart)));
  });
  download_storage.release();

  auto* clipboard_registrar = flutter::PluginRegistrarManager::GetInstance()->GetRegistrar<flutter::PluginRegistrarWindows>(engine->GetRegistrarForPlugin("NavoClipboardReads"));
  auto clipboard_owner = std::make_unique<ClipboardReadWorker>();
  auto* clipboard_reader = clipboard_owner.get();
  clipboard_registrar->AddPlugin(std::move(clipboard_owner));
  auto clipboard = std::make_unique<MethodChannel<EncodableValue>>(
      messenger, "navo/clipboard", &codec);
  clipboard->SetMethodCallHandler(
      [clipboard_reader](const auto& call, auto result) {
        if (call.method_name() == "readImage" || call.method_name() == "readFiles") {
          clipboard_reader->Read(call.method_name() == "readImage", std::move(result));
          return;
        }
        if (call.method_name() == "writeImage") {
          HandleClipboardWriteImage(call, std::move(result));
          return;
        }
        if (call.method_name() == "writeFiles") {
          HandleClipboardWriteFiles(call, std::move(result));
          return;
        }
        result->NotImplemented();
      });
  // Keep channel alive for process lifetime.
  clipboard.release();

  auto fonts = std::make_unique<MethodChannel<EncodableValue>>(messenger, "navo/fonts", &codec);
  fonts->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "listFonts") {
      result->Success(EncodableValue(ListFonts()));
      return;
    }
    if (call.method_name() == "normalizeFontFamilies") {
      result->Success(call.arguments() ? *call.arguments() : EncodableValue(EncodableList{}));
      return;
    }
    result->NotImplemented();
  });
  fonts.release();

  auto app_info =
      std::make_unique<MethodChannel<EncodableValue>>(messenger, "navo/app_info", &codec);
  app_info->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() != "info") {
      result->NotImplemented();
      return;
    }
    EncodableMap map;
    map[EncodableValue("abis")] = EncodableValue(EncodableList{EncodableValue("x86_64")});
    map[EncodableValue("version")] = EncodableValue(FLUTTER_VERSION);
    map[EncodableValue("sdkInt")] = EncodableValue(0);
    result->Success(EncodableValue(map));
  });
  app_info.release();

  auto app_icon =
      std::make_unique<MethodChannel<EncodableValue>>(messenger, "navo/app_icon", &codec);
  app_icon->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "isSupported") {
      // WM_SETICON changes only a running window, not Explorer, Start or
      // pinned shortcuts. Do not advertise it as application icon switching.
      result->Success(EncodableValue(false));
      return;
    }
    if (call.method_name() == "currentIcon") {
      result->Success(EncodableValue("default"));
      return;
    }
    if (call.method_name() == "setIcon") {
      result->Error("unsupported_platform",
                    "Application icon switching is not supported on Windows");
      return;
    }
    result->NotImplemented();
  });
  app_icon.release();

  auto translation = std::make_unique<MethodChannel<EncodableValue>>(
      messenger, "navo/native_translation", &codec);
  translation->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "capabilities") {
      result->Success(EncodableValue(EncodableList{}));
      return;
    }
    if (call.method_name() == "translate") {
      result->Error("unsupported_platform",
                    "On-device translation is not available on Windows; use HTTP translation");
      return;
    }
    result->NotImplemented();
  });
  translation.release();

  auto backup = std::make_unique<MethodChannel<EncodableValue>>(
      messenger, "navo/account_backup", &codec);
  backup->SetMethodCallHandler(
      [](const auto& call, auto result) { HandleAccountBackup(call, std::move(result)); });
  backup.release();

  auto pip = std::make_unique<MethodChannel<EncodableValue>>(
      messenger, "navo/system_picture_in_picture", &codec);
  pip->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "isSupported") {
      result->Success(EncodableValue(false));
      return;
    }
    result->NotImplemented();
  });
  pip.release();

  auto window_channel = std::make_unique<MethodChannel<EncodableValue>>(
      messenger, "navo/window", &codec);
  window_channel->SetMethodCallHandler(
      [](const auto& call, auto result) { HandleDesktopWindow(call, std::move(result)); });
  window_channel.release();

  RegisterDesktopVoiceRecorder(engine);
  RegisterDesktopComposerCamera(engine);

  extern void RegisterDesktopStatusTray(flutter::FlutterEngine* engine);
  RegisterDesktopStatusTray(engine);

  // Call media is registered separately when ntgcalls is available.
  extern void RegisterWindowsCallMedia(flutter::FlutterEngine* engine);
  RegisterWindowsCallMedia(engine);
}
