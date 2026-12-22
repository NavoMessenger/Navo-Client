cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "navo_channels.cpp"
  "store_updates.cpp"
  "web_proxy_plugin.cpp"
  "navo_miniapp_window.cpp"
  "desktop_status_tray.cpp"
  "tray_icon_renderer.cpp"
  "desktop_voice_recorder.cpp"
  "desktop_camera_capture.cpp"
  "desktop_composer_camera.cpp"
  "desktop_audio_io.cpp"
  "DesktopAec.cpp"
  "DesktopWebRtcAec.cpp"
  "call_media_plugin.cpp"
  "group_screen_preview.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE winmm)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib" "mfplat.lib" "mfreadwrite.lib" "mfuuid.lib" "mf.lib" "ole32.lib" "shell32.lib" "windowscodecs.lib" "gdi32.lib" "gdiplus.lib")

# Optional WebRTC AEC3 (scripts/build-webrtc-apm-windows.ps1).
# Requires abseil headers + libs shipped next to webrtc-audio-processing-2.lib.
set(WEBRTC_APM_DIR "${CMAKE_CURRENT_SOURCE_DIR}/webrtc-apm")
if(EXISTS "${WEBRTC_APM_DIR}/lib/webrtc-audio-processing-2.lib" AND
   EXISTS "${WEBRTC_APM_DIR}/include/absl/base/config.h")
  target_compile_definitions(${BINARY_NAME} PRIVATE NAVO_HAS_WEBRTC_APM=1 WEBRTC_LIBRARY_IMPL WEBRTC_WIN)
  target_include_directories(${BINARY_NAME} PRIVATE
    "${WEBRTC_APM_DIR}/include/webrtc-audio-processing-2/webrtc"
    "${WEBRTC_APM_DIR}/include")
  set(_WEBRTC_APM_LIBS
    "${WEBRTC_APM_DIR}/lib/webrtc-audio-processing-2.lib"
    "${WEBRTC_APM_DIR}/lib/absl_base.lib"
    "${WEBRTC_APM_DIR}/lib/absl_flags.lib"
    "${WEBRTC_APM_DIR}/lib/absl_container.lib"
    "${WEBRTC_APM_DIR}/lib/absl_debugging.lib"
    "${WEBRTC_APM_DIR}/lib/absl_strings.lib"
    "${WEBRTC_APM_DIR}/lib/absl_crc.lib"
    "${WEBRTC_APM_DIR}/lib/absl_numeric.lib"
    "${WEBRTC_APM_DIR}/lib/absl_profiling.lib"
    "${WEBRTC_APM_DIR}/lib/absl_hash.lib"
    "${WEBRTC_APM_DIR}/lib/absl_synchronization.lib"
    "${WEBRTC_APM_DIR}/lib/absl_time.lib"
    "${WEBRTC_APM_DIR}/lib/absl_types.lib"
  )
  foreach(_apm_lib IN LISTS _WEBRTC_APM_LIBS)
    if(NOT EXISTS "${_apm_lib}")
      message(FATAL_ERROR
        "WebRTC APM incomplete: missing ${_apm_lib}. "
        "Re-run: powershell -File scripts/build-webrtc-apm-windows.ps1")
    endif()
  endforeach()
  target_link_libraries(${BINARY_NAME} PRIVATE ${_WEBRTC_APM_LIBS})
endif()
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Optional ntgcalls desktop media engine (scripts/fetch-ntgcalls-desktop.sh windows).
# Patched source build installs ntgcalls.{lib,dll} in lib/ and the root.
set(NTGCALLS_DIR "${CMAKE_CURRENT_SOURCE_DIR}/ntgcalls")
if(EXISTS "${NTGCALLS_DIR}/include/ntgcalls.h" OR EXISTS "${NTGCALLS_DIR}/ntgcalls.h")
  if(NOT EXISTS "${NTGCALLS_DIR}/navo-build.json")
    message(FATAL_ERROR "Unpatched ntgcalls: run scripts/build-ntgcalls-windows.ps1 from VS x64 Developer PowerShell")
  endif()
  target_include_directories(${BINARY_NAME} PRIVATE "${NTGCALLS_DIR}" "${NTGCALLS_DIR}/include")
  set(NTGCALLS_LIB "")
  foreach(_ntg_lib
      "${NTGCALLS_DIR}/lib/ntgcalls.lib"
      "${NTGCALLS_DIR}/lib/Release/ntgcalls.lib"
      "${NTGCALLS_DIR}/ntgcalls.lib")
    if(EXISTS "${_ntg_lib}")
      set(NTGCALLS_LIB "${_ntg_lib}")
      break()
    endif()
  endforeach()
  if(NTGCALLS_LIB)
    target_link_libraries(${BINARY_NAME} PRIVATE "${NTGCALLS_LIB}")
  else()
    message(FATAL_ERROR
      "ntgcalls headers found under ${NTGCALLS_DIR} but ntgcalls.lib is missing. "
      "Re-run: bash scripts/fetch-ntgcalls-desktop.sh windows")
  endif()
endif()

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Reuse the pinned WebView2 SDK already downloaded by webview_windows.
add_dependencies(${BINARY_NAME} webview_windows_DEPENDENCIES_DOWNLOAD)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_BINARY_DIR}/packages/Microsoft.Web.WebView2/build/native/include")
target_link_libraries(${BINARY_NAME} PRIVATE
  "${CMAKE_BINARY_DIR}/packages/Microsoft.Web.WebView2/build/native/x64/WebView2LoaderStatic.lib"
  winhttp shlwapi version)
