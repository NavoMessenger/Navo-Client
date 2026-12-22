# ntgcalls patches (Navo)

## macOS presentation lifetime fix

`scripts/build-ntgcalls-macos.sh` builds the pinned upstream 2.2.5 commit
`1f4e4baadc77ce74753c037741c21ca95b1ca737` in a separate macOS checkout.
`fetch-ntgcalls-desktop.sh macos` uses this build so fetching dependencies cannot
silently restore the faulty upstream dylib.

- `0003-unregister-outgoing-sinks.patch` retains outgoing audio/video tracks and
  unregisters their raw sink pointers before closing the connection. The source
  survives `stopPresentation()` in StreamManager, so omitting `RemoveSink()`
  leaves a pointer to the destroyed presentation adapter in VideoBroadcaster.
  Removal synchronizes with frame delivery before adapters/channels are freed.
- `0004-macos-system-clang.patch` permits explicit use of Xcode's compiler while
  retaining upstream's Chromium libc++ headers and `std::__Cr` ABI. The default
  upstream compiler behavior is unchanged unless `NAVO_USE_SYSTEM_CLANG=ON`.

`scripts/test-ntgcalls-macos.sh [dylib-directory]` uses synthetic RTC transport
parameters and actual camera/screen frame delivery. It repeats 90 presentation
lifecycles across three calls, including late frames after stop. This covers the
native crash regression; it does not establish Telegram network interoperability,
ScreenCaptureKit permissions, or remote playback acceptance. Android and iOS now also build this lifetime patch; Windows has a matching
source build script. Each platform still requires independent device validation.

## iOS

The common `0003` lifetime patch and platform adaptations are applied by `scripts/build-ntgcalls-ios.sh` onto a clean `pytgcalls/ntgcalls@v2.2.5`
checkout under `.tdlib-build/ntgcalls-src` via
`apply_ios_cmake_patches.py` (idempotent).

| File | Purpose |
|------|---------|
| `apply_ios_cmake_patches.py` | Map iOS → `OS_NAME=IOS`; allow `NAVO_WEBRTC_ROOT` |
| `0001-ios-platform-utils.patch` | Reference diff (optional; script uses Python) |
| `0002-ios-find-webrtc.patch` | Reference diff (optional; script uses Python) |

The build script passes `-DCMAKE_TOOLCHAIN_FILE="$SRC_DIR/cmake/Toolchain.cmake"`.
That toolchain loads `PlatformUtils.cmake`, which defines the `GetProperty`
helper used by every `Find*.cmake` — without it, CMake fails early with
`Unknown CMake command "GetProperty"` instead of reaching the WebRTC check.
The build directory is wiped before each configure so stale caches cannot
hide toolchain/environment changes.

`apply_ios_cmake_patches.py` also:
- makes `bundle_static_library()` use the macOS/Apple `libtool` branch on iOS
  (`elseif (MACOS OR IOS)`);
- makes `FindBoost.cmake` create a header-only `Boost::json` INTERFACE target
  (Boost 1.91 `boost::json`/`boost::system` need no compiled library);
- makes `FindOpenH264.cmake` / `FindFFmpeg.cmake` consume local iOS builds via
  `NAVO_OPENH264_ROOT` / `NAVO_FFMPEG_ROOT`;
- makes `FindLibCXX.cmake` run on iOS with Chromium's libc++ headers. The
  official libwebrtc archive is built with `_LIBCPP_ABI_NAMESPACE=Cr`, while
  Apple's system libc++ ignores that macro and always uses `std::__1` — without
  the Chromium headers every `webrtc::` symbol taking `std::string` would be
  ABI-mismatched (`__1` references vs `__Cr` definitions) and the final app
  link would fail;
- enables `OBJCXX`, compiles the Darwin `.mm` source on iOS, maps
  `IS_IOS` onto the macOS hardware-info/VideoToolbox paths, excludes the
  desktop/camera capture modules (the iOS libwebrtc build has no
  desktop-capture symbols; Navo captures camera through its own AVCapture
  bridge), and uses an iOS framework list (UIKit/CoreVideo/OpenGLES instead of
  AppKit/ScreenCaptureKit/OpenGL).

`libntgcalls.a` is a merged archive (ntgcalls + wrtc + libwebrtc + FFmpeg +
OpenH264). `ios/add_call_media_sources.rb` therefore links it with
`-force_load` (plain `-l` does a single-pass archive scan and leaves WebRTC
cross-references undefined), and adds the Apple frameworks + `-liconv -lz
-lbz2` required by the WebRTC/FFmpeg bundle.

## Status

`pytgcalls/webrtc-build` publishes an official `webrtc.ios.tar.gz` prebuilt for
the exact version ntgcalls pins (`m149.7827.3.0`). Run
`scripts/build-webrtc-ios.sh` first — it installs the vendored tree at
`.tdlib-build/webrtc-ios/` (`include/` + `lib/libwebrtc.a`), which is what the
patched `FindWebRTC.cmake` consumes as `NAVO_WEBRTC_ROOT`.

The full iOS dependency chain is now built locally:

| Script | Output | Purpose |
|--------|--------|---------|
| `scripts/build-webrtc-ios.sh` | `.tdlib-build/webrtc-ios/` | libwebrtc static lib (official prebuilt archive; `--from-source` to compile) |
| `scripts/build-boost-ios.sh` | `.tdlib-build/boost-ios/` | Boost 1.91 headers (header-only) |
| `scripts/build-openh264-ios.sh` | `.tdlib-build/openh264-ios/` | OpenH264 static lib (software H.264 encoder/decoder) |
| `scripts/build-ffmpeg-ios.sh` | `.tdlib-build/ffmpeg-ios/` | FFmpeg static libs + VideoToolbox hwaccel |
| `scripts/build-ntgcalls-ios.sh` | `ios/Runner/ntgcalls/` | bundled `libntgcalls.a` + headers (WebRTC/FFmpeg/OpenH264 archived in) |

`build-ntgcalls-ios.sh` now fails fast (non-zero exit) when any dependency root
is missing or the build fails — no silent `NAVO_HAS_NTGCALLS=0` stub. Use
`dart run setup.dart ios` for the one-shot flow, or
`--no-with-ntgcalls` / `--skip-native` for stub-only packaging.

## Android

Patch `0009` adds explicit JNI teardown after stop and releases broadcast
callback references. Rebuild the AAR to avoid relying on Java finalization.

`scripts/build-ntgcalls-android.sh` rebuilds arm64-v8a, armeabi-v7a and x86_64
JNI libraries from the pinned commit with `0003`, `0009` and `0011`. It preserves classes/resources
from the official Maven AAR, replaces the three native libraries, and removes
the unsupported upstream x86 library. Gradle consumes this local AAR.

`apply_android_build_patches.py` adapts upstream host detection and toolchain
selection to an installed NDK on macOS arm64/Linux x86_64. Pinned Chromium clang
22 compiles upstream Chromium libc++ headers; NDK 28.2 supplies the Android
sysroot and compiler runtime for linking. The Oboe submodule is initialized.
`ntgcalls-navo-build.json` records the source, patches and per-ABI library hashes.

Patch `0011` adds Navo's Android JNI entry points for opening and stopping a
group presentation. The stock 2.2.5 Java API exposes only the connect step.
Rebuild the three-ABI AAR with `scripts/build-ntgcalls-android.sh` before using
`--skip-native` with these controls. The build verifies both presentation
exports and the existing explicit release entry point after stripping.

## Windows

Patch `0010` exports result deallocators from the DLL that allocated the
buffers. Rebuild the DLL, import library and headers together before using
`--skip-native` with this bridge.

Run `scripts/build-ntgcalls-windows.ps1` in a VS 2022 x64 Developer PowerShell.
It applies `0003` and `0005-desktop-screen-preview.patch`. The latter forwards
screen capture frames through the existing public capture callback, allowing
Navo to display its local screen texture alongside the camera. It does not
change camera callbacks or playback subscriptions.

The Flutter bridge now supplies screen/window PNG thumbnails, a local screen
texture, and boolean mute/unmute results consistent with macOS/iOS. Native waits
have an eight-second deadline and keep late callback state alive. Windows
compilation and device interoperability have not been verified on the Mac host.
