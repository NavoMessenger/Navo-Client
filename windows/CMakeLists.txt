# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(navo LANGUAGES CXX)

# VS 2026 ships CMake 4.x, which rejects subprojects that still declare
# cmake_minimum_required(< 3.5) — notably firebase_cpp_sdk_windows (VERSION 3.1).
set(CMAKE_POLICY_VERSION_MINIMUM 3.5 CACHE STRING "" FORCE)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "navo")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# VS 2026 / MSVC 14.51 treats deprecated <experimental/coroutine> + /await as a
# hard error (STL1011). Several Flutter plugins still use that path
# (permission_handler_windows, etc.). Suppress until they migrate to C++20.
if(MSVC)
  add_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)
endif()

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  # Source files may contain UTF-8 comments/punctuation; without /utf-8, MSVC
  # on code page 936 raises C4819 which /WX turns into a hard error.
  target_compile_options(${TARGET} PRIVATE /utf-8)
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})
include("${CMAKE_CURRENT_SOURCE_DIR}/cmake/verify_flutter_toolchain.cmake")

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")
add_executable(navo_workspace "runner/navo_workspace.cpp")
target_compile_features(navo_workspace PRIVATE cxx_std_17)
target_compile_definitions(navo_workspace PRIVATE _WIN32_WINNT=0x0A00)
target_link_libraries(navo_workspace PRIVATE advapi32 userenv ole32)
add_dependencies(${BINARY_NAME} navo_workspace)


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
# Always install next to the built exe. Do not keep CMake's default
# "C:/Program Files/<project>" — that fails without admin and breaks Flutter's
# in-place Windows bundle layout. FORCE so a stale cache cannot stick.
set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} navo_workspace RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Bundle locally-built TDLib tdjson (+ OpenSSL companions) next to the exe.
# Built by scripts/build-tdjson-windows.sh into windows/runner/.
set(TDJSON_DLL "${CMAKE_CURRENT_SOURCE_DIR}/runner/tdjson.dll")
include("${CMAKE_CURRENT_SOURCE_DIR}/cmake/verify_tdlib.cmake")
if(EXISTS "${TDJSON_DLL}")
  install(FILES "${TDJSON_DLL}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
  file(GLOB TDJSON_COMPANION_DLLS
    "${CMAKE_CURRENT_SOURCE_DIR}/runner/libcrypto*.dll"
    "${CMAKE_CURRENT_SOURCE_DIR}/runner/libssl*.dll"
    "${CMAKE_CURRENT_SOURCE_DIR}/runner/zlib*.dll"
    "${CMAKE_CURRENT_SOURCE_DIR}/runner/libz.dll")
  if(TDJSON_COMPANION_DLLS)
    install(FILES ${TDJSON_COMPANION_DLLS} DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
      COMPONENT Runtime)
  endif()
endif()

# Optional ntgcalls shared library for desktop calls (downloaded/built into
# windows/runner/ntgcalls/). Prebuilt zip may place DLL under lib/Release/.
set(NTGCALLS_DLL "")
foreach(_ntg_dll
    "${CMAKE_CURRENT_SOURCE_DIR}/runner/ntgcalls/ntgcalls.dll"
    "${CMAKE_CURRENT_SOURCE_DIR}/runner/ntgcalls/lib/ntgcalls.dll"
    "${CMAKE_CURRENT_SOURCE_DIR}/runner/ntgcalls/lib/Release/ntgcalls.dll")
  if(EXISTS "${_ntg_dll}")
    set(NTGCALLS_DLL "${_ntg_dll}")
    break()
  endif()
endforeach()
if(NTGCALLS_DLL)
  file(READ "${CMAKE_CURRENT_SOURCE_DIR}/runner/ntgcalls/navo-build.json" _ntg_manifest)
  string(JSON _ntg_patches GET "${_ntg_manifest}" patches)
  if(NOT _ntg_patches MATCHES "0007-windows-desktop-capture-abi.patch")
    message(FATAL_ERROR "Unsafe ntgcalls desktop capture ABI: rebuild with scripts/build-ntgcalls-windows.ps1")
  endif()
  if(NOT _ntg_patches MATCHES "0008-windows-screen-and-window-capturers.patch")
    message(FATAL_ERROR "ntgcalls Windows screen/window capture support missing: rebuild with scripts/build-ntgcalls-windows.ps1")
  endif()
  string(JSON _ntg_expected_hash GET "${_ntg_manifest}" librarySha256)
  file(SHA256 "${NTGCALLS_DLL}" _ntg_actual_hash)
  if(NOT _ntg_actual_hash STREQUAL _ntg_expected_hash)
    message(FATAL_ERROR "ntgcalls DLL does not match its build manifest; rebuild with scripts/build-ntgcalls-windows.ps1")
  endif()
  install(FILES "${NTGCALLS_DLL}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
