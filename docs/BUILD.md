# Building Navo from source

Developer guide for compiling Navo on Android, iOS, macOS, and Windows.
For the product overview and download links, see [README.md](../README.md).
To prepare a source snapshot for public CI, follow the
[public client build guide](PUBLIC_BUILD.md).

Navo is a cross-platform Telegram client built with **Flutter** on top of
**[TDLib](https://core.telegram.org/tdlib)** via FFI.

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

## Architecture

- **Flutter** UI (`lib/`), state via `provider` + `ChangeNotifier`
- **TDLib** via Dart FFI (`lib/tdlib/`); native `libtdjson` is **built from
  source** per platform (not committed)
- Adaptive light / dark theming; Cupertino / custom UI components

## Prerequisites

1. [Flutter](https://docs.flutter.dev/get-started/install) (see CI for the pinned
   version, currently `3.44.5`)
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
[`third_party/tdlib-patches/navo-session-backup.patch`](../third_party/tdlib-patches/navo-session-backup.patch)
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

# macOS desktop VoIP AEC3 (recommended):
#   brew install meson ninja   # build-time only; abseil NOT required
#   ./scripts/build-webrtc-apm-macos.sh
#   ruby macos/add_desktop_sources.rb
# → macos/Runner/webrtc-apm/ (APM + static absl_*.a; no Homebrew runtime).
# Without this, macOS falls back to DesktopAec suppressor.

# Windows
OPENSSL_ROOT_DIR=C:/vcpkg/installed/x64-windows scripts/build-tdjson-windows.sh
# → windows/runner/tdjson.dll

# Windows desktop VoIP AEC3 (recommended) — from a VS x64 Developer shell:
#   pip install meson ninja
#   # If ExecutionPolicy blocks: powershell -ExecutionPolicy Bypass -File ...
#   powershell -ExecutionPolicy Bypass -File .\scripts\build-webrtc-apm-windows.ps1
#   powershell -ExecutionPolicy Bypass -File .\scripts\build-webrtc-apm-windows.ps1 -BuildType debug
# → windows/runner/webrtc-apm/ (APM + abseil; enables AEC3=WebRTC).
# Without this, Windows falls back to DesktopAec suppressor (remote echo/crackle).
# Run from any PowerShell; script loads VsDevCmd for cl.exe if needed.
# CRT must match Flutter: Release APM ↔ flutter build/run --release.
#
# FVP video and animation playback uses the patched sources in packages/fvp.
# setup.dart validates them before the Windows build. Manual validation:
#   powershell -ExecutionPolicy Bypass -File .\scripts\fix-fvp-windows-symlinks.ps1

# Call media (ntgcalls) — required for 1:1 VoIP on Android/iOS/macOS/Windows
scripts/fetch-ntgcalls-desktop.sh macos    # patched arm64 source build
scripts/test-ntgcalls-macos.sh            # real dylib presentation lifecycle regression
scripts/build-webrtc-ios.sh                # iOS libwebrtc static lib (prebuilt default)
scripts/build-boost-ios.sh                 # iOS Boost 1.91 headers (header-only)
scripts/build-openh264-ios.sh              # iOS OpenH264 static lib (software H.264)
scripts/build-ffmpeg-ios.sh                # iOS FFmpeg static libs (streaming parts)
scripts/build-ntgcalls-ios.sh              # iOS ntgcalls (needs NAVO_WEBRTC_ROOT)
scripts/build-ntgcalls-android.sh          # patched JNI AAR: arm64-v8a, armeabi-v7a, x86_64
# Windows: run scripts/build-ntgcalls-windows.ps1 in VS 2022 x64 Developer PowerShell
```

`scripts/build-webrtc-ios.sh` prepares `.tdlib-build/webrtc-ios/`
(`include/` + `lib/libwebrtc.a`). By default it downloads the official
`pytgcalls/webrtc-build` prebuilt archive for the exact version ntgcalls pins
(`m149.7827.3.0`, ~184 MB, no source compile). Use
`./scripts/build-webrtc-ios.sh --from-source` to compile libwebrtc locally with
the upstream `run.py` workflow instead (several hours, tens of GB of disk).

The other iOS dependencies are built locally (upstream publishes no iOS
prebuilts for them): Boost is header-only (ntgcalls only uses `boost::json` /
`boost::system`), OpenH264 uses its built-in `OS=ios` Makefile target, and
FFmpeg is configured with the same component whitelist as pytgcalls' release
builds plus VideoToolbox hardware decode. `dart run setup.dart ios` prepares
all four before building ntgcalls.

Validate session-backup exports:

```bash
scripts/check-tdjson-session-symbols.sh android/app/src/main/jniLibs/arm64-v8a/libtdjson.so
scripts/check-tdjson-session-symbols.sh ios/tdjson/tdjson.xcframework
scripts/check-tdjson-session-symbols.sh macos/tdjson/tdjson.framework
scripts/check-tdjson-session-symbols.sh windows/runner/tdjson.dll
```

For reproducible macOS `RelWithDebInfo`, ASan, and TSan builds plus exact UUID /
dSYM retention, follow [TDLib native diagnostics and symbol retention](TDLIB_DIAGNOSTICS.md).
The diagnostic flow stays on the pinned TDLib commit and never uploads runtime
data or symbols automatically.

### Unified packaging entry (`buildscripts/`)

A Dart CLI mirrors the style of `buildscripts_demo/setup.dart` but orchestrates
this repo’s existing `scripts/*` TDLib builders and Flutter release builds.
Artifacts land in `dist/` with CI-aligned names.

Windows uses the Flutter version pinned in `windows/flutter_sdk.version`.
`setup.dart windows` prepares an isolated SDK automatically. For direct Flutter
commands from the repository root, use `./scripts/flutter-windows.ps1 build
windows --release` (or `./scripts/flutter-windows.ps1 test`). CMake rejects a
different SDK because Flutter 3.50 has an ANGLE multi-engine crash; switching
to Skia alone does not fix it.

On Android, iOS and macOS the first successful local TDLib build writes a
receipt under `.tdlib-build/receipts/`. Subsequent builds check the pinned
revision, patches, toolchain, OpenSSL, build options and output hashes before
reusing TDLib. Set `NAVO_REBUILD_TDLIB=1` to force recompilation. Android checks
each ABI separately and prepares host tools once for all missing ABIs.
The explicit `--skip-native` option still bypasses native compilation.

```bash
cd buildscripts && dart pub get

# Android — OpenSSL + tdjson, then split-per-abi APKs → dist/
dart run setup.dart android --arch arm64
dart run setup.dart android --out native          # TDLib only
dart run setup.dart android --skip-native         # reuse existing jniLibs
dart run setup.dart android --arch arm64 --aab    # APK + AAB

# iOS / macOS / Windows (run on the matching host OS)
# ntgcalls is ON by default for iOS/macOS/Windows (patched source build). Skip: --no-with-ntgcalls
# iOS one-shot: tdjson + libwebrtc (prebuilt) + Boost + OpenH264 + FFmpeg
# + ntgcalls (real voice/video calls) + IPA.
dart run setup.dart ios
# Compile libwebrtc from source instead of the prebuilt archive:
dart run setup.dart ios --webrtc-from-source
# Reuse existing native artifacts (tdjson + all call deps) and only package:
dart run setup.dart ios --skip-native
# macOS → arm64 dist/*.dmg (direct distribution, not App Store).
# Public website release (Developer ID + notarization + staple + verification):
#   dart run setup.dart macos --skip-native --notarize --notary-profile=navo-notary
# Local-only package without a certificate:
#   dart run setup.dart macos --skip-native --ad-hoc
# Packaging runs scripts/fix-macos-app-bundle.sh (mdk versioned dylibs +
# strip Homebrew rpaths + re-sign). setup.dart also ensures static WebRTC APM
# (vendored absl_*.a) via scripts/build-webrtc-apm-macos.sh + add_desktop_sources.rb
# before flutter build — required so Navo does not LC_LOAD_DYLIB Homebrew
# libabsl_*.dylib (launch crash when Cellar paths change).
# Older DMGs that still link /opt/homebrew/.../libabsl_*.dylib crash on Macs
# without Homebrew — rebuild after the static-abseil + bundle fix.
dart run setup.dart macos --skip-native --notarize --notary-profile=navo-notary
# Windows — Flutter Release → dist/*.zip + Inno Setup installer (*.exe).
# Requires Inno Setup 6 (ISCC.exe). Skip installer with --no-installer.
dart run setup.dart windows --arch amd64
dart run setup.dart windows --arch amd64 --skip-native   # reuse tdjson.dll
dart run setup.dart windows --arch amd64 --skip-native --no-installer

# Optional: generate secrets.dart (+ Android signing) from repo-root .env
dart run setup.dart android --gen-secrets --arch arm64
```

**Windows packaging prerequisites**

- Visual Studio (C++), CMake, OpenSSL, and (for the installer) [Inno Setup 6](https://jrsoftware.org/isinfo.php)
  so `ISCC.exe` is on PATH, or at
  `%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe` /
  `C:\Program Files (x86)\Inno Setup 6\ISCC.exe`
- Branding / script: [`windows/packaging/exe/`](../windows/packaging/exe/)
- Artifacts: `dist/navo-<version>+<stamp>-windows.zip` and
  `dist/navo-<version>+<stamp>-windows-setup.exe` (installs to `%LOCALAPPDATA%\Navo`)
- In GitHub Actions, run **Windows release packages** from `release` with
  `direct` to produce these same two files. Choose `store` for the Microsoft
  Store MSIX or `both` for both distribution channels. Download the direct
  artifacts from the run. Authenticode signing uses the certificate in
  `release-windows` when configured. Without it, Windows may show a
  SmartScreen warning. Enable `require_windows_signing` in **Release packages**
  to require a certificate.
- The Inno installer embeds Microsoft VC++ 2015–2022 x64 redistributable
  (`vc_redist.x64.exe`, auto-downloaded by `setup.dart` on first packaging) and
  installs it when `VCRUNTIME140` is missing — required by `tdjson` / OpenSSL DLLs.
  Portable `.zip` users still need [VC++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist) if not already installed.
- Call media (ntgcalls), default **on** for packaging that needs it:
  - **Android** — `scripts/build-ntgcalls-android.sh` builds patched JNI libraries
    and preserves the official 2.2.5 Java API in `android/app/libs/ntgcalls-2.2.5-navo.aar`.
    Requires NDK 28.2.13676358, CMake, Ninja and Python on macOS arm64 or Linux x86_64.
    The script downloads pinned Chromium clang 22 to compile upstream libc++;
    Android compiler runtime and sysroot come from the NDK. `setup.dart android`
    runs this step unless `--skip-native`; Gradle fails if the local AAR is missing.
  - **iOS** — `scripts/build-webrtc-ios.sh` (libwebrtc, prebuilt by default),
    `scripts/build-boost-ios.sh`, `scripts/build-openh264-ios.sh`,
    `scripts/build-ffmpeg-ios.sh`, then `scripts/build-ntgcalls-ios.sh`
    (default; all roots are set automatically). Failure is fatal — there is no
    silent stub fallback anymore.
  - **macOS** — `scripts/fetch-ntgcalls-desktop.sh macos` calls
    `scripts/build-ntgcalls-macos.sh`: pinned 2.2.5 source plus the outgoing-sink
    lifetime fix, using official prebuilt dependencies. Requires CMake, Ninja,
    Python 3 and Xcode on Apple Silicon. Build provenance is written to
    `macos/Runner/ntgcalls/navo-build.json`. Do not substitute the unpatched
    upstream dylib: restarting presentation can leave a freed video sink.
  - **Windows** — `scripts/build-ntgcalls-windows.ps1` in VS 2022 x64 Developer
    PowerShell, with CMake, Ninja, Git and Python on PATH. The desktop fetch wrapper
    delegates to this script; it never installs the unpatched upstream DLL.
    Builds the outgoing-sink fix and desktop screen-preview callback patch;
    provenance is recorded in `windows/runner/ntgcalls/navo-build.json`.
  - Skip on iOS/macOS/Windows with `--no-with-ntgcalls`

Flags of note: `--out native|app` (default `app`), `--skip-native`,
`--gen-secrets`, Android `--arch` / `--aab`,
iOS/macOS/Windows `--with-ntgcalls` (default on) / `--no-with-ntgcalls`,
Windows `--installer` / `--no-installer`.

**macOS website DMG one-time setup**

The website build is Apple Silicon (`arm64`) only. Install or create a
`Developer ID Application` certificate in Xcode → Settings → Accounts →
Manage Certificates, then store the notarization credentials in the macOS
Keychain (never in `.env` or the repository):

```bash
xcrun notarytool store-credentials "navo-notary" \
  --apple-id "APPLE_ID邮箱" \
  --team-id "4CBQ2935LX" \
  --password "Apple专用密码"
```

Local packaging command:

```bash
dart run setup.dart macos \
  --skip-native \
  --notarize \
  --notary-profile=navo-notary
```

The command requires every bundled native component to contain `arm64`, uses
`macos/Runner/DirectDistribution.entitlements`, signs nested code from the
inside out with Hardened Runtime and a secure timestamp, signs the DMG, waits
for Apple notarization, staples the ticket, and runs signature/Gatekeeper and
dependency checks. It writes
`dist/navo-<version>+<build>-macos-arm64.dmg` and a matching `.sha256` file.
The default DMG supports local notifications. To enable production APNs, add
`--apns-profile /path/to/Navo-Developer-ID.provisionprofile` to the command
above. Use a Developer ID distribution profile for `im.navo.app` with Push
Notifications enabled and the matching Developer ID Application identity in
the Mac's Keychain. The build validates the profile and embeds it before
signing. Xcode Archive/TestFlight uses `macos/Runner/Release.entitlements`.

When packaging (`--out app`), the CLI reads client settings in repo-root
`.env` as `--dart-define`. Shell values take precedence for those keys.
Build-only signing, Firebase file, Sentry, and Telegram upload credentials
are kept outside Dart defines. The packaging wrapper reads `.env.release`;
`NAVO_NVIDIA_API_KEY` is the explicit client define from that environment.

For the phone portrait video-player Native Ad, configure a dedicated AdMob
placement rather than the channel transcript placement:

```dotenv
ADMOB_ANDROID_VIDEO_NATIVE_UNIT_ID=ca-app-pub-.../...
ADMOB_IOS_VIDEO_NATIVE_UNIT_ID=ca-app-pub-.../...
```

These are intentionally separate from `ADMOB_ANDROID_NATIVE_UNIT_ID` and
`ADMOB_IOS_NATIVE_UNIT_ID`. If either value is absent from a release build,
that platform's video-player ad slot is disabled rather than reusing the
channel unit.

Then (for day-to-day development):

```bash
flutter pub get
flutter run            # pick Android / iOS / macOS / Windows
```

### Release signing (Android)

Release builds use the project upload key when `android/key.properties` (and the
referenced keystore) are present; otherwise a debug signature is used. Neither
the keystore nor `key.properties` is committed.

## Packaging credentials

Use the same environment variables for local packaging and GitHub Actions.
The setup script prompts for values and file paths, encodes binary inputs,
and writes them to the ignored `.env.release` with restricted permissions.
An existing shell variable takes precedence. Prior values in local `.env`
are imported when available. Enter keeps a configured value or skips a
missing value. The script accepts a single platform or `all`.

```sh
# Set up local credentials and sync them to an existing GitHub repository.
python3 scripts/release/credentials.py init --platform ios --repo OWNER/REPO

# Run local packaging with the saved environment.
python3 scripts/release/credentials.py run ios -- --skip-native

# Sync again after a rotation.
python3 scripts/release/credentials.py sync --platform ios --repo OWNER/REPO
```

Omit `--repo` from `init` to configure only this machine. The sync writes
configured values through GitHub CLI stdin. Set up the target GitHub
environments before syncing. Apple certificates use `IOS_CERTIFICATE_*` and
`MACOS_CERTIFICATE_*` locally and `APPLE_CERTIFICATE_*` in their matching
GitHub environments. Firebase files follow the same environment mapping.
Local Apple builds can use an existing Keychain identity when no P12 is set.

Run `python3 scripts/release/credentials.py client-env` to fill in missing
client settings from `.env.example` while preserving existing values. Add
`--repo OWNER/REPO` to sync configured client settings as the repository
Secret `NAVO_CLIENT_ENV_B64`. The command skips placeholders and only includes
recognized client settings. `NAVO_NVIDIA_API_KEY` stays in the local environment.
Use the existing `sync` command for build credentials.

- **NVIDIA** uses `NAVO_NVIDIA_API_KEY` to enable the built-in mode. The app
  sends this key only to the default NVIDIA endpoint. This is a client-side
  credential and can be extracted from a distributed binary. Use a key
  intended for distribution, or leave it unset and use individual API keys.
- **Sentry CLI** reads `SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`,
  and optional `SENTRY_URL` from the environment. No token is placed in
  `sentry.properties` or in the app. Set the first three together to upload
  native debug symbols during packaging, or run
  `python3 scripts/release/credentials.py sentry info` locally with Sentry CLI
  installed. The token authenticates symbol upload and does not enable a
  runtime crash SDK.

Use newly issued credentials in place of the old values from Git history.

## Hosted release builds

GitHub Actions uses the same `buildscripts/setup.dart` packaging commands as
local builds. The hosted jobs set up the SDKs and inject credentials from
GitHub Secrets. Locally, `scripts/release/credentials.py run` supplies the
corresponding settings.

| Platform | Release artifacts | Distribution |
| --- | --- | --- |
| Android | Signed arm64-v8a and armeabi-v7a APKs, plus one signed AAB for both ABIs | Download the APK that matches the device for direct installation. Upload the AAB to Google Play. |
| iOS | App Store Connect IPA | Upload to App Store Connect for TestFlight or App Store distribution. Installing an IPA on registered test devices requires a separate Ad Hoc export and provisioning profile. |
| macOS | Developer ID-signed, notarized arm64 DMG and SHA-256 | Distribute the DMG. Configure the local notarization credentials for the same release verification. |
| Windows | x64 Inno Setup EXE and portable ZIP | Distribute the EXE for installation or the ZIP for portable use. With an Authenticode certificate, the build signs both the application and installer. |

- **Optional Android publishing** requires enabling [Release APK](../.github/workflows/release.yml). Push to
  `master` for pre-release or `release` for production. The workflow retains ABI
  packages, certificate SHA-256 verification, GitHub Release and Telegram
  announcements. It builds patched TDLib and call media from source.
- **Android, iOS, macOS DMG and Windows** can use
  [Release packages](../.github/workflows/release-packages.yml).
  Put the workflow on the repository's default branch so it can be dispatched.
  In Actions, run it against the `release` branch, select a platform or `all`,
  and start the workflow. It assigns a single UTC `YYMMDDHH` build number to
  all selected platforms. Download the signed Android APKs, the IPA and its
  dSYM ZIP, the notarized arm64 DMG and its SHA-256 file, or the x64 installer
  and portable ZIP from the run's artifacts. Set `require_windows_signing`
  when Authenticode signing is mandatory. The run produces GitHub Actions
  artifacts.

For Android, configure repository secrets `TELEGRAM_API_ID`, `TELEGRAM_API_HASH`,
`FIREBASE_ANDROID_GOOGLE_SERVICES_JSON_B64`, `ANDROID_KEYSTORE_BASE64`,
`ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`
(optional when it matches the store password). The repository variable
`ANDROID_RELEASE_CERT_SHA256` must contain the approved APK signer certificate
fingerprint. The separate Release APK workflow also uses `TELEGRAM_BOT_TOKEN`
and `TELEGRAM_CI_CHANNEL` for announcements.

Create GitHub Actions environments `release-ios`, `release-macos`, and
`release-windows` and restrict their deployment branch to `release`.
The Telegram API ID and hash can be shared repository secrets. Add these
secrets to the matching environment.

| Environment | Secret names and inputs |
| --- | --- |
| `release-ios` | `APPLE_CERTIFICATE_B64` and `APPLE_CERTIFICATE_PASSWORD` for an Apple Distribution P12 containing its private key, `IOS_PROVISIONING_PROFILE_B64` for the matching App Store profile, and `FIREBASE_CONFIG_B64` for the iOS `GoogleService-Info.plist`. |
| `release-macos` | `APPLE_CERTIFICATE_B64` and `APPLE_CERTIFICATE_PASSWORD` for a Developer ID Application P12 containing its private key, `APPLE_NOTARY_KEY_B64`, `APPLE_NOTARY_KEY_ID`, and `APPLE_NOTARY_ISSUER` for an App Store Connect team API key, and `FIREBASE_CONFIG_B64` for the macOS `GoogleService-Info.plist`. Set `MACOS_APNS_PROFILE_B64` to enable production APNs for the DMG. |
| `release-windows` | `WINDOWS_CERTIFICATE_B64` and `WINDOWS_CERTIFICATE_PASSWORD` for an exportable Authenticode PFX containing its private key and certificate chain. SignTool verifies the timestamped signatures on both the app executable and installer. Hardware-backed or cloud-only identities require their signing provider. |

### Apple store builds and optional upload

Run **Release packages** from `release`. Choose `apple-store` for the iOS IPA
and Mac App Store PKG together, `ios` for iOS alone, or `macos-store` for the
Mac App Store package alone. Choose `macos` for the notarized website DMG.
`all` also includes the Mac App Store package when upload is enabled.

`upload_to_app_store_connect` defaults to `false`. Artifacts are available for
manual upload in Transporter. Turning it on also uploads the selected store
builds to App Store Connect after the artifacts are saved. In App Store Connect,
select the processed builds, submit them for review and choose when to release.

The Mac App Store lane uses `release-macos` and needs these additional secrets:

| Secret | Input |
| --- | --- |
| `MACOS_STORE_APP_CERTIFICATE_B64` and `MACOS_STORE_APP_CERTIFICATE_PASSWORD` | Apple Distribution P12 containing its private key. |
| `MACOS_STORE_INSTALLER_CERTIFICATE_B64` and `MACOS_STORE_INSTALLER_CERTIFICATE_PASSWORD` | Mac Installer Distribution P12 containing its private key. |
| `MACOS_STORE_PROFILE_B64` | Mac App Store provisioning profile for `im.navo.app`, with production Push Notifications and the matching Apple Distribution certificate. |

For optional upload, set `APP_STORE_CONNECT_KEY_B64` (the Base64-encoded team API
key `.p8`), `APP_STORE_CONNECT_KEY_ID` and `APP_STORE_CONNECT_ISSUER_ID` in
`release-ios` and `release-macos`, or as repository secrets for both jobs. The
API key needs permission to upload builds to the app in App Store Connect.

For a file-valued secret, Base64-encode the file on one line. For example, on
macOS with GitHub CLI authenticated to the release repository:

```bash
base64 -i /path/to/ios-distribution.p12 | tr -d '\r\n' |
  gh secret set APPLE_CERTIFICATE_B64 --env release-ios --repo OWNER/REPO
```

Each of the three environments optionally accepts `NAVO_CLIENT_ENV_B64`, a
Base64-encoded dotenv file containing only client configuration intended to be
compiled into the app, such as ad placement IDs and `REVIEW_RELAY` when needed.
Use the separate signing secrets for certificate passwords and private keys.

Xcode Cloud retains its existing archive configuration under
`ios/ci_scripts/ci_post_clone.sh`.

## License & credits

TDLib is © Telegram, used under its own license. This repository contains only
original, independently-written code; it ships no third-party app's proprietary
assets or trademarks.

### Widget SDK sources downloaded at build time

Widget SDK sources are optional build inputs, not parent-repository submodules:

- iOS/macOS use the official remote Swift package at revision
  `1cde0068daba8437f53eac0b61c395d29b8f89e3`. Xcode/Swift Package Manager downloads
  the package and nested QuickJS into its dependency cache before compiling.
- Android Gradle settings prepare `.dart_tool/telegram-widget-sdk` from the
  repository and commit in `native/widget/sdk.properties`, before reading the
  SDK's version catalog. QuickJS is restored from the SDK's own pinned submodule.
- `scripts/build-widget-web.sh` runs `scripts/prepare-widget-sdk.sh`, using the
  same manifest and cache path. Existing matching source/object caches are reused.

The first uncached build needs Git and network access. No `third_party/widget-sandbox`
checkout or parent gitlink is required. `flutter clean` removes the optional
`.dart_tool` source cache; the next Android/web build downloads it again. Git
failures in Gradle include their command and error output in the build failure.

### Packaging numbers, output protection and logs

`buildscripts/setup.dart` checks the app host, required tools and configuration
before native builds. macOS signing/notary checks and Windows installer tool
checks also run before native compilation. `--out=native` does not require app
signing or an app build number.

Local and GitHub Actions release builds use the UTC build hour as eight
digits in `YYMMDDHH` format. Local builds choose it before native compilation.
Each GitHub Actions release run calculates its number once and shares it with
its packaging jobs. For example, 2026-12-11 09:37 UTC produces `26121109`.

Each build in the same UTC hour uses the same number. Existing local artifacts
are protected by default. Use `--overwrite` to replace them or use
`--build-number` with a specific UTC hour to reproduce a build across machines.
For a new App Store submission that needs a higher build number, use a later
UTC hour.

Examples, from `buildscripts/`:

```sh
dart run setup.dart macos --skip-native
dart run setup.dart android --skip-native --arch=arm64 --build-number=26121109
dart run setup.dart macos --skip-native --overwrite
```

The command logger masks Dart configuration values and credential arguments;
explicit environment overrides log names only. This does not change which
`.env` values are injected into the client. Native tools manage their own output.
Flutter dependencies are prepared once and subsequent build commands use
`--no-pub`. VC++ runtime downloads use temporary files, bounded retries and
connection/header/idle timeouts. Only completed downloads with matching size
receipts are reused; old caches without receipts are refreshed once.

CLI regression checks (no platform packaging):

```sh
dart run test/build_runtime_test.dart
dart run test/dart_defines_test.dart
dart analyze setup.dart build_runtime.dart test/build_runtime_test.dart
```

Build CLI source organization: `buildscripts/setup.dart` keeps argument routing
and shared preflight; `build_support.dart` contains shared packaging operations;
`build_runtime.dart` contains independently testable numbering, log formatting
and download primitives. Platform flows live under `buildscripts/platforms/`.
The command line entry point and platform command names are unchanged.
