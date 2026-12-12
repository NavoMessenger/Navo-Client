#include <android/log.h>
#include <dlfcn.h>
#include <jni.h>

#include <string_view>

namespace {

using AndroidLogMessage = __android_log_message;
using LoggerFn = void (*)(const AndroidLogMessage*);
using SetLoggerFn = void (*)(LoggerFn);

LoggerFn g_logd_logger = nullptr;

bool shouldDrop(const char* tag, int priority) {
  if (tag == nullptr) return false;
  if (priority >= ANDROID_LOG_ERROR) return false;
  const std::string_view t(tag);
  return t == "Ads" || t == "Ads-cont" || t == "Ads-Lite" || t == "Ads-Native" ||
         t == "Ads-Banner" || t == "Ads-adreq" || t == "DynamiteModule";
}

void filteredLogger(const AndroidLogMessage* msg) {
  if (msg == nullptr) return;
  if (shouldDrop(msg->tag, msg->priority)) return;
  if (g_logd_logger != nullptr) {
    g_logd_logger(msg);
  }
}

void installAdsLogFilter() {
  void* log = dlopen("liblog.so", RTLD_NOW);
  if (log == nullptr) return;

  auto set_logger = reinterpret_cast<SetLoggerFn>(dlsym(log, "__android_log_set_logger"));
  g_logd_logger = reinterpret_cast<LoggerFn>(dlsym(log, "__android_log_logd_logger"));
  if (set_logger == nullptr || g_logd_logger == nullptr) return;

  set_logger(filteredLogger);
}

}  // namespace

extern "C" JNIEXPORT void JNICALL
Java_im_navo_app_NavoApplication_nativeInstallAdsLogFilter(JNIEnv*, jclass) {
  installAdsLogFilter();
}
