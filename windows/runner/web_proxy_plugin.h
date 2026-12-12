#ifndef NAVO_WEB_PROXY_PLUGIN_H_
#define NAVO_WEB_PROXY_PLUGIN_H_
#include <flutter/flutter_engine.h>
#include <windows.h>
void RegisterNavoWebProxy(flutter::FlutterEngine* engine, HWND window);
void StopNavoWebProxy();
#endif
