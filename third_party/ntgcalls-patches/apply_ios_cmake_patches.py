#!/usr/bin/env python3
"""Apply Navo iOS CMake patches to an ntgcalls source tree (idempotent)."""
from __future__ import annotations

import pathlib
import sys


def patch_platform_utils(text: str) -> str:
    old = """elseif (UNIX AND APPLE)
    set(OS_NAME MACOS)
endif ()"""
    new = """elseif (APPLE)
    if (CMAKE_SYSTEM_NAME STREQUAL "iOS")
        set(OS_NAME IOS)
    else ()
        set(OS_NAME MACOS)
    endif ()
endif ()"""
    if "OS_NAME IOS" not in text:
        if old not in text:
            raise SystemExit("PlatformUtils.cmake: expected APPLE/MACOS block not found")
        text = text.replace(old, new, 1)
    old2 = """    elseif (MACOS)
        include(${cmake_dir}/macOS.cmake)
    else()"""
    new2 = """    elseif (MACOS)
        include(${cmake_dir}/macOS.cmake)
    elseif (IOS)
        include(${cmake_dir}/macOS.cmake)
    else()"""
    if "elseif (IOS)" not in text:
        if old2 not in text:
            raise SystemExit("PlatformUtils.cmake: setup_platform_flags MACOS block not found")
        text = text.replace(old2, new2, 1)
    # iOS 与 macOS 一样用 Apple libtool 打包静态库（bundle_static_library）。
    old3 = """    elseif (MACOS)
        find_program(lib_tool libtool)"""
    new3 = """    elseif (MACOS OR IOS)
        find_program(lib_tool libtool)"""
    if "elseif (MACOS OR IOS)\n        find_program(lib_tool libtool)" not in text:
        if old3 not in text:
            raise SystemExit(
                "PlatformUtils.cmake: bundle_static_library MACOS branch not found",
            )
        text = text.replace(old3, new3, 1)
    return text


def patch_find_webrtc(text: str) -> str:
    if "elseif (IOS)" not in text:
        needle = """    elseif (ANDROID)
        set(PLATFORM android)
        set(ARCHIVE_FORMAT .tar.gz)
        set(ARCH ${ANDROID_ABI})
    elseif (LINUX)"""
        insert = """    elseif (ANDROID)
        set(PLATFORM android)
        set(ARCHIVE_FORMAT .tar.gz)
        set(ARCH ${ANDROID_ABI})
    elseif (IOS)
        # Upstream does not publish iOS webrtc archives. Prefer a vendored tree:
        #   NAVO_WEBRTC_ROOT/{include,lib/libwebrtc.a}
        if (DEFINED ENV{NAVO_WEBRTC_ROOT} AND EXISTS "$ENV{NAVO_WEBRTC_ROOT}/lib")
            set(WEBRTC_SRC "$ENV{NAVO_WEBRTC_ROOT}")
            set(WEBRTC_INCLUDE ${WEBRTC_SRC}/include)
            set(WEBRTC_LIB_DIR ${WEBRTC_SRC}/lib)
            set(WEBRTC_LIB ${WEBRTC_LIB_DIR}/${CMAKE_STATIC_LIBRARY_PREFIX}webrtc${CMAKE_STATIC_LIBRARY_SUFFIX})
            set(SKIP_WEBRTC_DOWNLOAD TRUE)
        else ()
            set(FAILED_CHECK TRUE)
        endif ()
    elseif (LINUX)"""
        if needle not in text:
            raise SystemExit("FindWebRTC.cmake: ANDROID/LINUX block not found")
        text = text.replace(needle, insert, 1)

    old = """    if (FAILED_CHECK)
        message(FATAL_ERROR "${CMAKE_SYSTEM_NAME} with ${CMAKE_HOST_SYSTEM_PROCESSOR} is not supported yet")
    endif ()
    set(FILE_NAME webrtc.${PLATFORM})"""
    new = """    if (NOT SKIP_WEBRTC_DOWNLOAD)
    if (FAILED_CHECK)
        message(FATAL_ERROR "${CMAKE_SYSTEM_NAME} with ${CMAKE_HOST_SYSTEM_PROCESSOR} is not supported yet")
    endif ()
    set(FILE_NAME webrtc.${PLATFORM})"""
    if "if (NOT SKIP_WEBRTC_DOWNLOAD)" not in text:
        if old not in text:
            raise SystemExit("FindWebRTC.cmake: FAILED_CHECK block not found")
        text = text.replace(old, new, 1)

    old_dl = """    DownloadProject(
        URL ${WEBRTC_GIT}/releases/download/m${WEBRTC_REVISION}/${FILE_NAME}
        DOWNLOAD_DIR ${WEBRTC_DIR}/download
        SOURCE_DIR ${WEBRTC_SRC}
    )

    add_library(WebRTC::webrtc STATIC IMPORTED)"""
    new_dl = """    DownloadProject(
        URL ${WEBRTC_GIT}/releases/download/m${WEBRTC_REVISION}/${FILE_NAME}
        DOWNLOAD_DIR ${WEBRTC_DIR}/download
        SOURCE_DIR ${WEBRTC_SRC}
    )
    endif ()

    add_library(WebRTC::webrtc STATIC IMPORTED)"""
    if "endif ()\n\n    add_library(WebRTC::webrtc" not in text:
        if old_dl not in text:
            raise SystemExit("FindWebRTC.cmake: DownloadProject block not found")
        text = text.replace(old_dl, new_dl, 1)

    # iOS 与 macOS 共用 sdk/objc 头（视频编解码等）。
    if "if (MACOS OR IOS)" not in text:
        old_objc = """    if (MACOS)
        list(APPEND _DIRS
            ${WEBRTC_INCLUDE}/sdk/objc
            ${WEBRTC_INCLUDE}/sdk/objc/base
            ${WEBRTC_INCLUDE}/sdk/objc/components/video_codec
        )
    endif()"""
        new_objc = """    if (MACOS OR IOS)
        list(APPEND _DIRS
            ${WEBRTC_INCLUDE}/sdk/objc
            ${WEBRTC_INCLUDE}/sdk/objc/base
            ${WEBRTC_INCLUDE}/sdk/objc/components/video_codec
        )
    endif()"""
        if old_objc not in text:
            raise SystemExit(
                "FindWebRTC.cmake: MACOS sdk/objc include block not found",
            )
        text = text.replace(old_objc, new_objc, 1)

    # vendored WebRTC 树（官方 webrtc.ios.tar.gz）自带 VERSIONS 文件，iOS
    # 需要其中的 libc++/buildtools commit 来编译 Chromium libc++ ABI。
    if "if (NOT SKIP_WEBRTC_DOWNLOAD OR EXISTS" not in text:
        guarded = """    if (NOT SKIP_WEBRTC_DOWNLOAD)
    file(READ ${WEBRTC_SRC}/VERSIONS WEBRTC_DATA)"""
        raw = """    file(READ ${WEBRTC_SRC}/VERSIONS WEBRTC_DATA)"""
        new_versions = """    if (NOT SKIP_WEBRTC_DOWNLOAD OR EXISTS ${WEBRTC_SRC}/VERSIONS)
    file(READ ${WEBRTC_SRC}/VERSIONS WEBRTC_DATA)"""
        if guarded in text:
            text = text.replace(guarded, new_versions, 1)
        elif raw in text:
            text = text.replace(raw, new_versions, 1)
        else:
            raise SystemExit("FindWebRTC.cmake: VERSIONS read block not found")
        closing = r"""    string(REGEX MATCH "WEBRTC_SRC_BUILDTOOLS_COMMIT=([^ \n]+)" matched "${WEBRTC_DATA}")
    set(BUILDTOOLS_COMMIT ${CMAKE_MATCH_1})
    endif ()
"""
        if closing not in text:
            raw_closing = r"""    string(REGEX MATCH "WEBRTC_SRC_BUILDTOOLS_COMMIT=([^ \n]+)" matched "${WEBRTC_DATA}")
    set(BUILDTOOLS_COMMIT ${CMAKE_MATCH_1})
"""
            if raw_closing not in text:
                raise SystemExit(
                    "FindWebRTC.cmake: BUILDTOOLS_COMMIT block not found",
                )
            text = text.replace(raw_closing, closing, 1)
    # Older patch versions removed the closing endif of the Android block.
    # Match its exact tail so control blocks elsewhere are left intact.
    unclosed_android = (
        '            file(WRITE ${WEBRTC_LD_FLAGS} "${LD_FLAGS}")\n'
        "        endif ()\n"
        "endif ()"
    )
    suffix = "\n" if text.endswith("\n") else ""
    if text.endswith(unclosed_android + suffix):
        text = text.removesuffix(unclosed_android + suffix) + (
            unclosed_android.removesuffix("endif ()") + "    endif ()\nendif ()" + suffix
        )
    return text


def patch_find_boost(text: str) -> str:
    if "NAVO_BOOST_ROOT" not in text:
        old = """elseif (ANDROID)
    set(PLATFORM android)
    set(ARCHIVE_FORMAT .tar.gz)
    set(ARCH ${ANDROID_ABI})
else ()
    message(STATUS "Boost is not supported on ${CMAKE_SYSTEM_NAME} with ${CMAKE_HOST_SYSTEM_PROCESSOR}")
    return()
endif ()"""
        new = """elseif (ANDROID)
    set(PLATFORM android)
    set(ARCHIVE_FORMAT .tar.gz)
    set(ARCH ${ANDROID_ABI})
elseif (IOS)
    # Boost 1.91: ntgcalls only uses boost::json / boost::system, both
    # header-only. NAVO_BOOST_ROOT must contain include/boost/... (see
    # scripts/build-boost-ios.sh).
    if (DEFINED ENV{NAVO_BOOST_ROOT} AND EXISTS "$ENV{NAVO_BOOST_ROOT}/include/boost/json.hpp")
        set(BOOST_SRC "$ENV{NAVO_BOOST_ROOT}")
        set(BOOST_LIB_DIR "${BOOST_SRC}/lib")
    else ()
        message(STATUS "Boost is not supported on iOS without NAVO_BOOST_ROOT")
        return()
    endif ()"""
        new += """
else ()
    message(STATUS "Boost is not supported on ${CMAKE_SYSTEM_NAME} with ${CMAKE_HOST_SYSTEM_PROCESSOR}")
    return()
endif ()"""
        if old not in text:
            raise SystemExit("FindBoost.cmake: platform selection block not found")
        text = text.replace(old, new, 1)

    if 'INTERFACE_COMPILE_DEFINITIONS "BOOST_ALL_NO_LIB"' not in text:
        old = """add_compile_definitions(BOOST_ALL_NO_LIB)
GetProperty("version.boost" BOOST_VERSION)
message(STATUS "boost v${BOOST_VERSION}")

set(FILE_NAME boost.${PLATFORM})
if (NOT ANDROID)
    set(FILE_NAME ${FILE_NAME}-${ARCH})
endif ()
set(FILE_NAME ${FILE_NAME}${ARCHIVE_FORMAT})

DownloadProject(
    URL ${BOOST_GIT}/releases/download/v${BOOST_VERSION}/${FILE_NAME}
    DOWNLOAD_DIR ${BOOST_DIR}/download
    SOURCE_DIR ${BOOST_SRC}
)"""
        new = """add_compile_definitions(BOOST_ALL_NO_LIB)
GetProperty("version.boost" BOOST_VERSION)
message(STATUS "boost v${BOOST_VERSION}")

if (NOT IOS)
set(FILE_NAME boost.${PLATFORM})
if (NOT ANDROID)
    set(FILE_NAME ${FILE_NAME}-${ARCH})
endif ()
set(FILE_NAME ${FILE_NAME}${ARCHIVE_FORMAT})

DownloadProject(
    URL ${BOOST_GIT}/releases/download/v${BOOST_VERSION}/${FILE_NAME}
    DOWNLOAD_DIR ${BOOST_DIR}/download
    SOURCE_DIR ${BOOST_SRC}
)
endif ()

if (IOS)
    message(STATUS "boost v${BOOST_VERSION} (header-only)")
    if (NOT TARGET Boost::json)
        add_library(Boost::json INTERFACE IMPORTED)
        set_target_properties(Boost::json PROPERTIES
            INTERFACE_INCLUDE_DIRECTORIES "${BOOST_SRC}/include"
            INTERFACE_COMPILE_DEFINITIONS "BOOST_ALL_NO_LIB"
        )
    endif ()
    return()
endif ()"""
        if old not in text:
            raise SystemExit("FindBoost.cmake: version/download block not found")
        text = text.replace(old, new, 1)
    return text


def patch_find_openh264(text: str) -> str:
    if "NAVO_OPENH264_ROOT" not in text:
        old = """    elseif (WINDOWS_x86_64)
        set(PLATFORM windows)
        set(ARCHIVE_FORMAT .zip)
        set(ARCH x86_64)
    else ()
        message(STATUS "OpenH264 is not supported on ${CMAKE_SYSTEM_NAME} with ${CMAKE_HOST_SYSTEM_PROCESSOR}")
        return()
    endif ()"""
        new = """    elseif (WINDOWS_x86_64)
        set(PLATFORM windows)
        set(ARCHIVE_FORMAT .zip)
        set(ARCH x86_64)
    elseif (IOS)
        # No upstream iOS prebuilt; use the local build from
        # scripts/build-openh264-ios.sh (NAVO_OPENH264_ROOT).
        if (DEFINED ENV{NAVO_OPENH264_ROOT} AND EXISTS "$ENV{NAVO_OPENH264_ROOT}/lib")
            set(OPENH264_SRC "$ENV{NAVO_OPENH264_ROOT}")
        else ()
            message(STATUS "OpenH264 is not supported on iOS without NAVO_OPENH264_ROOT")
            return()
        endif ()
    else ()
        message(STATUS "OpenH264 is not supported on ${CMAKE_SYSTEM_NAME} with ${CMAKE_HOST_SYSTEM_PROCESSOR}")
        return()
    endif ()"""
        if old not in text:
            raise SystemExit("FindOpenH264.cmake: platform selection block not found")
        text = text.replace(old, new, 1)

    if "if (NOT IOS)\n    GetProperty(\"version.openh264\"" not in text:
        old = """    GetProperty("version.openh264" OPENH264_VERSION)
    message(STATUS "openh264 v${OPENH264_VERSION}")

    set(FILE_NAME openh264.${PLATFORM}-${ARCH}${ARCHIVE_FORMAT})

    DownloadProject(
        URL ${OPENH264_GIT}/releases/download/v${OPENH264_VERSION}/${FILE_NAME}
        DOWNLOAD_DIR ${OPENH264_DIR}/download
        SOURCE_DIR ${OPENH264_SRC}
    )"""
        new = """    if (NOT IOS)
    GetProperty("version.openh264" OPENH264_VERSION)
    message(STATUS "openh264 v${OPENH264_VERSION}")

    set(FILE_NAME openh264.${PLATFORM}-${ARCH}${ARCHIVE_FORMAT})

    DownloadProject(
        URL ${OPENH264_GIT}/releases/download/v${OPENH264_VERSION}/${FILE_NAME}
        DOWNLOAD_DIR ${OPENH264_DIR}/download
        SOURCE_DIR ${OPENH264_SRC}
    )
    endif ()"""
        if old not in text:
            raise SystemExit("FindOpenH264.cmake: version/download block not found")
        text = text.replace(old, new, 1)
    return text


def patch_find_ffmpeg(text: str) -> str:
    if "NAVO_FFMPEG_ROOT" not in text:
        old = """elseif (ANDROID)
    set(PLATFORM android)
    set(ARCHIVE_FORMAT .tar.gz)
    set(ARCH ${ANDROID_ABI})
else ()
    message(STATUS "FFmpeg is not supported on ${CMAKE_SYSTEM_NAME} with ${CMAKE_HOST_SYSTEM_PROCESSOR}")
    return()
endif ()"""
        new = """elseif (ANDROID)
    set(PLATFORM android)
    set(ARCHIVE_FORMAT .tar.gz)
    set(ARCH ${ANDROID_ABI})
elseif (IOS)
    # No upstream iOS prebuilt; use the local build from
    # scripts/build-ffmpeg-ios.sh (NAVO_FFMPEG_ROOT).
    if (DEFINED ENV{NAVO_FFMPEG_ROOT} AND EXISTS "$ENV{NAVO_FFMPEG_ROOT}/lib")
        set(FFMPEG_SRC "$ENV{NAVO_FFMPEG_ROOT}")
        set(FFMPEG_LIB_DIR "${FFMPEG_SRC}/lib")
    else ()
        message(STATUS "FFmpeg is not supported on iOS without NAVO_FFMPEG_ROOT")
        return()
    endif ()
else ()
    message(STATUS "FFmpeg is not supported on ${CMAKE_SYSTEM_NAME} with ${CMAKE_HOST_SYSTEM_PROCESSOR}")
    return()
endif ()"""
        if old not in text:
            raise SystemExit("FindFFmpeg.cmake: platform selection block not found")
        text = text.replace(old, new, 1)

    if "if (NOT IOS)\n    GetProperty(\"version.ffmpeg\"" not in text:
        old = """GetProperty("version.ffmpeg" FFMPEG_VERSION)
message(STATUS "ffmpeg v${FFMPEG_VERSION}")

set(FILE_NAME ffmpeg.${PLATFORM})
if (NOT ANDROID)
    set(FILE_NAME ${FILE_NAME}-${ARCH})
endif ()
set(FILE_NAME ${FILE_NAME}${ARCHIVE_FORMAT})
DownloadProject(
    URL ${FFMPEG_GIT}/releases/download/v${FFMPEG_VERSION}/${FILE_NAME}
    DOWNLOAD_DIR ${FFMPEG_DIR}/download
    SOURCE_DIR ${FFMPEG_SRC}
)"""
        new = """if (NOT IOS)
GetProperty("version.ffmpeg" FFMPEG_VERSION)
message(STATUS "ffmpeg v${FFMPEG_VERSION}")

set(FILE_NAME ffmpeg.${PLATFORM})
if (NOT ANDROID)
    set(FILE_NAME ${FILE_NAME}-${ARCH})
endif ()
set(FILE_NAME ${FILE_NAME}${ARCHIVE_FORMAT})
DownloadProject(
    URL ${FFMPEG_GIT}/releases/download/v${FFMPEG_VERSION}/${FILE_NAME}
    DOWNLOAD_DIR ${FFMPEG_DIR}/download
    SOURCE_DIR ${FFMPEG_SRC}
)
endif ()"""
        if old not in text:
            raise SystemExit("FindFFmpeg.cmake: version/download block not found")
        text = text.replace(old, new, 1)
    return text


def patch_find_libcxx(text: str) -> str:
    # The official libwebrtc archive is built with Chromium's libc++
    # (_LIBCPP_ABI_NAMESPACE=Cr). Apple's system libc++ ignores that macro and
    # always uses std::__1, so ntgcalls must compile with the Chromium libc++
    # headers on iOS too or every webrtc:: symbol referencing std::string will
    # be ABI-mismatched at link time.
    if "LINUX OR MACOS OR ANDROID OR IOS" not in text:
        old = "if((LINUX OR MACOS OR ANDROID) AND USE_LIBCXX)"
        new = "if((LINUX OR MACOS OR ANDROID OR IOS) AND USE_LIBCXX)"
        if old not in text:
            raise SystemExit("FindLibCXX.cmake: platform condition not found")
        text = text.replace(old, new, 1)

    if "set(LIBCXX_INCLUDE_DIR ${LIBCXX_INCLUDE}/include)" not in text:
        needle = """    GitClone(
        URL https://chromium.googlesource.com/external/github.com/llvm/llvm-project/libcxxabi.git
        COMMIT ${LIBCXX_ABI_COMMIT}
        DIRECTORY ${LIBCXXABI_INCLUDE}
    )
    add_compile_options("""
        repl = """    GitClone(
        URL https://chromium.googlesource.com/external/github.com/llvm/llvm-project/libcxxabi.git
        COMMIT ${LIBCXX_ABI_COMMIT}
        DIRECTORY ${LIBCXXABI_INCLUDE}
    )
    set(LIBCXX_INCLUDE_DIR ${LIBCXX_INCLUDE}/include)
    set(LIBCXXABI_INCLUDE_DIR ${LIBCXXABI_INCLUDE}/include)
    add_compile_options("""
        if needle not in text:
            raise SystemExit("FindLibCXX.cmake: libcxxabi clone block not found")
        text = text.replace(needle, repl, 1)
    return text


def patch_root_cmake(text: str) -> str:
    old = """if (MACOS)
    enable_language(OBJCXX)
endif ()"""
    new = """if (MACOS OR IOS)
    enable_language(OBJCXX)
endif ()"""
    if "if (MACOS OR IOS)\n    enable_language(OBJCXX)" not in text:
        if old not in text:
            raise SystemExit("CMakeLists.txt: OBJCXX enable block not found")
        text = text.replace(old, new, 1)
    return text


def patch_wrtc_cmake(text: str) -> str:
    old = """if (MACOS)
    file(GLOB_RECURSE MODULE_SRC *.mm)
    target_sources(wrtc PRIVATE ${MODULE_SRC})
endif ()"""
    new = """if (MACOS OR IOS)
    file(GLOB_RECURSE MODULE_SRC *.mm)
    target_sources(wrtc PRIVATE ${MODULE_SRC})
endif ()"""
    if "if (MACOS OR IOS)\n    file(GLOB_RECURSE MODULE_SRC *.mm)" not in text:
        if old not in text:
            raise SystemExit("wrtc/CMakeLists.txt: .mm source block not found")
        text = text.replace(old, new, 1)
    return text


def patch_macos_cmake(text: str) -> str:
    if "if (IOS)\n        target_link_libraries" in text:
        return text
    old = """if (import_libraries)
    target_link_libraries(${target_name} PUBLIC
        "-framework AVFoundation"
        "-framework AudioToolbox"
        "-framework CoreAudio"
        "-framework QuartzCore"
        "-framework CoreMedia"
        "-framework VideoToolbox"
        "-framework AppKit"
        "-framework Metal"
        "-framework MetalKit"
        "-framework OpenGL"
        "-framework IOSurface"
        "-framework ScreenCaptureKit"
        "iconv"
        "z"
        "bz2"
    )
endif ()"""
    new = """if (import_libraries)
    if (IOS)
        target_link_libraries(${target_name} PUBLIC
            "-framework AVFoundation"
            "-framework AudioToolbox"
            "-framework CoreAudio"
            "-framework CoreVideo"
            "-framework QuartzCore"
            "-framework CoreMedia"
            "-framework VideoToolbox"
            "-framework UIKit"
            "-framework Metal"
            "-framework MetalKit"
            "-framework OpenGLES"
            "-framework IOSurface"
            "iconv"
            "z"
            "bz2"
        )
    else ()
        target_link_libraries(${target_name} PUBLIC
            "-framework AVFoundation"
            "-framework AudioToolbox"
            "-framework CoreAudio"
            "-framework QuartzCore"
            "-framework CoreMedia"
            "-framework VideoToolbox"
            "-framework AppKit"
            "-framework Metal"
            "-framework MetalKit"
            "-framework OpenGL"
            "-framework IOSurface"
            "-framework ScreenCaptureKit"
            "iconv"
            "z"
            "bz2"
        )
    endif ()
endif ()"""
    if old not in text:
        raise SystemExit("macOS.cmake: import_libraries framework block not found")
    text = text.replace(old, new, 1)
    return text


APPLE_GUARD_OLD = "#if !defined(IS_ANDROID) && !defined(IS_MACOS)"
APPLE_GUARD_NEW = "#if !defined(IS_ANDROID) && !defined(IS_MACOS) && !defined(IS_IOS)"


def patch_source_files(root: pathlib.Path) -> None:
    # Boost.JSON 1.91 is "header-only" via a single TU that includes
    # <boost/json/src.hpp> (the BOOST_JSON_HEADER_ONLY macro does not exist in
    # this release). ntgcalls' JSON wrapper TU is the single definition site.
    p = root / "wrtc/src/utils/json.cpp"
    t = p.read_text()
    if "#include <boost/json/src.hpp>" not in t:
        t = t.replace(
            '#include <wrtc/utils/json.hpp>',
            '#include <boost/json/src.hpp>\n#include <wrtc/utils/json.hpp>',
            1,
        )
        p.write_text(t)

    # Desktop/camera capture modules need WebRTC desktop-capture / video-capture
    # symbols that the iOS libwebrtc build does not include. Navo bridges
    # camera via its own AVCapture code (DesktopCameraCapture) instead.
    for name in (
        "ntgcalls/src/devices/desktop_capturer_module.cpp",
        "ntgcalls/src/devices/camera_capturer_module.cpp",
        "ntgcalls/src/devices/media_device.cpp",
    ):
        p = root / name
        t = p.read_text()
        old_guard = APPLE_GUARD_OLD + "\n"
        if old_guard in t:
            p.write_text(t.replace(old_guard, APPLE_GUARD_NEW + "\n"))

    # media_device.cpp includes the desktop/camera module headers
    # unconditionally; on iOS those headers pull in WebRTC desktop-capture
    # headers (ApplicationServices) that are not part of the iOS build.
    p = root / "ntgcalls/src/devices/media_device.cpp"
    t = p.read_text()
    old = """#include <ntgcalls/devices/desktop_capturer_module.hpp>
#include <ntgcalls/exceptions.hpp>
#include <ntgcalls/devices/camera_capturer_module.hpp>"""
    new = """#if !defined(IS_ANDROID) && !defined(IS_MACOS) && !defined(IS_IOS)
#include <ntgcalls/devices/desktop_capturer_module.hpp>
#include <ntgcalls/devices/camera_capturer_module.hpp>
#endif
#include <ntgcalls/exceptions.hpp>"""
    if old in t:
        t = t.replace(old, new, 1)
        p.write_text(t)

    # iOS uses the same sysctl/getrusage hardware path as macOS.
    p = root / "ntgcalls/src/utils/hardware_info.cpp"
    t = p.read_text()
    if "#elif defined(IS_MACOS) || defined(IS_IOS)" not in t:
        t = t.replace("#elif IS_MACOS", "#elif defined(IS_MACOS) || defined(IS_IOS)")
        t = t.replace(
            """#elif defined(IS_MACOS) || defined(IS_IOS)
#include <sys/resource.h>""",
            """#elif defined(IS_MACOS) || defined(IS_IOS)
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <sys/types.h>
#include <ctime>""",
            1,
        )
        p.write_text(t)

    p = root / "ntgcalls/include/ntgcalls/utils/hardware_info.hpp"
    t = p.read_text()
    if "#elif defined(IS_MACOS) || defined(IS_IOS)" not in t:
        t = t.replace(
            "#elif IS_MACOS\n#include <sys/sysctl.h>",
            "#elif defined(IS_MACOS) || defined(IS_IOS)\n#include <sys/sysctl.h>",
            1,
        )
        t = t.replace(
            "#pragma once\n#include <cstdint>",
            "#pragma once\n#include <cstdint>\n#include <ctime>",
            1,
        )
        p.write_text(t)

    # VideoToolbox hardware frames (CVPixelBuffer) are available on iOS too.
    p = root / "wrtc/src/interfaces/mtproto/video_streaming_part_internal.cpp"
    t = p.read_text()
    if "#if defined(IS_MACOS) || defined(IS_IOS)" not in t:
        t = t.replace("#ifdef IS_MACOS", "#if defined(IS_MACOS) || defined(IS_IOS)")
        p.write_text(t)


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit(f"usage: {sys.argv[0]} <ntgcalls-src>")
    root = pathlib.Path(sys.argv[1])
    pu = root / "cmake" / "PlatformUtils.cmake"
    fw = root / "cmake" / "FindWebRTC.cmake"
    fb = root / "cmake" / "FindBoost.cmake"
    fo = root / "cmake" / "FindOpenH264.cmake"
    ff = root / "cmake" / "FindFFmpeg.cmake"
    lc = root / "cmake" / "FindLibCXX.cmake"
    mc = root / "cmake" / "macOS.cmake"
    rc = root / "CMakeLists.txt"
    wc = root / "wrtc" / "CMakeLists.txt"
    pu.write_text(patch_platform_utils(pu.read_text()))
    fw.write_text(patch_find_webrtc(fw.read_text()))
    fb.write_text(patch_find_boost(fb.read_text()))
    fo.write_text(patch_find_openh264(fo.read_text()))
    ff.write_text(patch_find_ffmpeg(ff.read_text()))
    lc.write_text(patch_find_libcxx(lc.read_text()))
    mc.write_text(patch_macos_cmake(mc.read_text()))
    rc.write_text(patch_root_cmake(rc.read_text()))
    wc.write_text(patch_wrtc_cmake(wc.read_text()))
    patch_source_files(root)
    print(
        "OK: patched CMake + iOS source guards in "
        f"{pu.parent.parent}",
    )


if __name__ == "__main__":
    main()
