# Navo

A cross-platform (iOS, Android, macOS, Windows) Telegram client built with
**Flutter** on top of **[TDLib](https://core.telegram.org/tdlib)** via FFI.

> **Disclaimer**
>
> Navo is an **independent, unofficial** project. It is **not affiliated with,
> endorsed by, or connected to Telegram** in any way. "Telegram" is a trademark
> of its respective owner.
>
> The app talks to Telegram's network through TDLib using your own Telegram API
> credentials. Use it at your own risk and in accordance with Telegram's
> [Terms of Service](https://telegram.org/tos) and API
> [Terms](https://core.telegram.org/api/terms), plus Navo's
> [Privacy Policy](https://www.navo.im/privacy.html) and
> [Terms of Service](https://www.navo.im/terms.html).

- Website: <https://www.navo.im>
- Source: <https://github.com/NavoMessenger/Navo>


## Features

Navo connects to **real Telegram** (your account, your chats) through TDLib:
chat list, conversations with live state, reactions and stickers (including
animated `.tgs` / `.webm`), voice notes, polls and checklists, location sharing,
contacts, profiles, moments-style stories, settings, and a 1:1 call UI.

## Architecture

- **Flutter** UI (`lib/`), state via `provider` + `ChangeNotifier`
- **TDLib** via Dart FFI (`lib/tdlib/`); native `libtdjson` is **built from
  source** per platform (not committed)
- Adaptive light / dark theming; Cupertino / custom UI components

## Prerequisites

1. [Flutter](https://docs.flutter.dev/get-started/install) (see CI for the pinned
   version, currently `3.44.2`)
2. Telegram API credentials (`api_id` / `api_hash`) from
   <https://my.telegram.org>
3. Platform toolchains:
   - **Android:** Android SDK + NDK, `cmake`, `gperf`
   - **iOS / macOS:** Xcode, `cmake`, `gperf`, Homebrew `openssl@3`, CocoaPods
   - **Windows:** Visual Studio 2022 (C++), CMake, OpenSSL
     (`vcpkg install openssl:x64-windows` recommended)

## Setup

```bash
cp lib/config/secrets_example.dart lib/config/secrets.dart
# edit apiId / apiHash
```

`secrets.dart` is git-ignored. Until it is configured, the app shows a
configuration notice and never touches TDLib.

## Build native TDLib (tdjson)

All platforms compile a **pinned TDLib commit** with
[`third_party/tdlib-patches/navo-session-backup.patch`](third_party/tdlib-patches/navo-session-backup.patch)
applied. There is no prebuilt download step.

```bash
# Android — OpenSSL then tdjson (per ABI)
scripts/build-openssl-android.sh arm64-v8a
scripts/build-tdjson-android.sh arm64-v8a
# → android/app/src/main/jniLibs/<abi>/libtdjson.so

# iOS — OpenSSL (auto) + XCFramework
scripts/build-tdjson-ios.sh
# → ios/tdjson/tdjson.xcframework
# then: cd ios && pod install

# macOS
scripts/build-tdjson-macos.sh
ruby macos/add_tdjson.rb   # once: link + embed framework

# Windows
OPENSSL_ROOT_DIR=C:/vcpkg/installed/x64-windows scripts/build-tdjson-windows.sh
# → windows/runner/tdjson.dll

# Optional: desktop call media (ntgcalls)
scripts/fetch-ntgcalls-desktop.sh macos    # or windows / all
```

Validate session-backup exports:

```bash
scripts/check-tdjson-session-symbols.sh android/app/src/main/jniLibs/arm64-v8a/libtdjson.so
scripts/check-tdjson-session-symbols.sh ios/tdjson/tdjson.xcframework
scripts/check-tdjson-session-symbols.sh macos/tdjson/tdjson.framework
scripts/check-tdjson-session-symbols.sh windows/runner/tdjson.dll
```

Then:

```bash
flutter pub get
flutter run            # pick Android / iOS / macOS / Windows
```

### Release signing (Android)

Release builds use the project upload key when `android/key.properties` (and the
referenced keystore) are present; otherwise a debug signature is used. Neither
the keystore nor `key.properties` is committed.

## CI

GitHub Actions (`.github/workflows/`) builds Android APKs on `master` / `release`.
Runners generate `secrets.dart` from `TELEGRAM_API_ID` / `TELEGRAM_API_HASH` and
**compile** OpenSSL + tdjson from source (cached by TDLib commit + patch hash).

Xcode Cloud uses `ios/ci_scripts/ci_post_clone.sh`, which likewise builds
`tdjson.xcframework` from source before archiving.

## License & credits

TDLib is © Telegram, used under its own license. This repository contains only
original, independently-written code; it ships no third-party app's proprietary
assets or trademarks.
