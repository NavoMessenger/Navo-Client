# Build Navo Messenger

**English** · [简体中文](BUILD.zh-CN.md) · [Русский](BUILD.ru.md) · [Español](BUILD.es.md) · [Português](BUILD.pt-BR.md) · [العربية](BUILD.ar.md) · [فارسی](BUILD.fa.md) · [Türkçe](BUILD.tr.md) · [Bahasa Indonesia](BUILD.id.md) · [日本語](BUILD.ja.md)

[← Navo Messenger](../README.md) · [GitHub Actions](#github-actions) · [Telegram API](https://my.telegram.org/apps) · [TDLib](https://core.telegram.org/tdlib)

## Local builds

Run commands from the repository root. Install Git, Python 3 and the tools for your target. The first build downloads native dependencies. Packages go to `dist/`.

| Target | Host and tools |
| --- | --- |
| Android | Linux x86_64 / macOS arm64 · Flutter 3.44.5 · JDK 17 · Android SDK · NDK 28.2.13676358 · Bash · CMake · Ninja · gperf |
| iOS | macOS · Flutter 3.44.5 · Xcode · CocoaPods · Ruby · CMake · gperf · OpenSSL 3 |
| macOS | Apple Silicon · Flutter 3.44.5 · Xcode · CocoaPods · Ruby · CMake · gperf · OpenSSL 3 · Meson · Ninja |
| Windows | Windows x64 · [Flutter 3.47.9](../windows/flutter_sdk.version) · Visual Studio 2022 C++ · Git Bash · PowerShell · CMake · Ninja · OpenSSL · [Inno Setup 6](https://jrsoftware.org/isinfo.php) |

```sh
git clone https://github.com/NavoMessenger/Navo-Client.git
cd Navo-Client
flutter doctor -v
flutter pub get
dart pub get --directory buildscripts
python3 scripts/release/credentials.py client-env
```

Choose one platform. The Android example builds a single APK. For a release, supply your own Telegram API credentials, Firebase file and signing materials when prompted. Use `python` on Windows if needed.

```sh
python3 scripts/release/credentials.py init --platform android
python3 scripts/release/credentials.py run android -- --arch=arm64
```

Client settings in `.env` can be extracted from the app. Keep signing keys and passwords in the ignored `.env.release`. Shell variables take priority.

| Target | Firebase |
| --- | --- |
| Android | `android/app/google-services.json` |
| iOS | `ios/Runner/GoogleService-Info.plist` |
| macOS | `macos/Runner/GoogleService-Info.plist` |

## Platform packages

### Android · APK / AAB

Use the APK for installation and the AAB for Google Play. Without a release keystore, local APKs may use the debug key.

```sh
python3 scripts/release/credentials.py run android -- --aab
```

| CLI | Output |
| --- | --- |
| `--arch=arm64` | arm64-v8a APK |
| `--arch=arm` | armeabi-v7a APK |
| `--aab` | arm64-v8a APK + armeabi-v7a APK + AAB |
| `--aab-only` | AAB (arm64-v8a + armeabi-v7a) |

### iOS · IPA

Use Apple Distribution and an App Store profile with production push. Keep the dSYMs from the same archive.

```sh
python3 scripts/release/credentials.py init --platform ios
python3 scripts/release/credentials.py run ios
```

### macOS · DMG / PKG

Choose one channel. The website DMG uses Developer ID Application and notarization. The store PKG needs Apple Distribution, Mac Installer Distribution and a matching store profile. Install both store identities in Keychain before running the last command.

The direct Dart commands require an existing `lib/config/secrets.dart` and Firebase configuration. The credential wrapper creates both. For a store build, use the direct command with your own profile path.

**DMG · Developer ID Application** · `MACOS_CERTIFICATE_B64` + `MACOS_CERTIFICATE_PASSWORD` + `APPLE_NOTARY_KEY_B64` + `APPLE_NOTARY_KEY_ID` + `APPLE_NOTARY_ISSUER`

```sh
python3 scripts/release/credentials.py init --platform macos
python3 scripts/release/credentials.py run macos -- --arch=arm64
```

**DMG · Keychain · `navo-notary`**

```sh
xcrun notarytool store-credentials navo-notary
dart buildscripts/setup.dart macos --arch=arm64 --notarize --notary-profile=navo-notary
```

Optional · APNs · `--apns-profile /path/to/DeveloperID.provisionprofile`

**PKG · Mac App Store · Keychain** · `im.navo.app` · APNs `production`

```sh
dart buildscripts/setup.dart macos --arch=arm64 --app-store-profile /path/to/MacAppStore.provisionprofile
```

### Windows · EXE / ZIP

The installer includes the VC++ runtime. Portable ZIP users may need to install it separately. [VC++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)

```powershell
python scripts/release/credentials.py init --platform windows
python scripts/release/credentials.py run windows -- --arch=amd64
```

- ZIP · `--no-installer`
- EXE · `--no-portable`
- Authenticode · `--require-signing` + `NAVO_WINDOWS_SIGNING_THUMBPRINT`
- Flutter · `./scripts/flutter-windows.ps1 test`

## GitHub Actions

[Release packages](https://github.com/NavoMessenger/Navo-Client/actions/workflows/release-packages.yml) → **Run workflow** → `release` → **Platform to package**

Choose the `release` branch and a platform. In the run’s Artifacts section, click a package filename to download it directly without an outer ZIP. Debug symbols and checksums are separate downloads.

| `platform` | Output |
| --- | --- |
| `android` | APK × 2 + AAB |
| `ios` | IPA + dSYM ZIP |
| `macos` | DMG + SHA-256 |
| `macos-store` | PKG |
| `apple-store` | IPA + dSYM ZIP + PKG |
| `windows` | EXE |
| `all` | Android + iOS + macOS DMG + Windows |

**`publish_to_github_releases`**

Off by default. Select `all` on `release` to publish both APKs, the AAB, IPA, DMG, DMG checksum and Windows EXE to this repository and `NavoMessenger/Navo`. Debug symbols and the optional store PKG stay in Actions. The IPA uses App Store signing. Windows signing follows `require_windows_signing`.

Set repository secret `NAVO_RELEASES_TOKEN` to a fine-grained token limited to `NavoMessenger/Navo` with Contents read and write. This repository uses the workflow token. Both drafts are verified before publication. Tags use `v<version>-build.<UTC build number>`. Retry a failed publication by rerunning failed jobs in the same run. A new run cannot overwrite an existing release.

**Direct updates**

Set `NAVO_UPDATE_SIGNING_KEY` to the Ed25519 private key in PEM format in GitHub Actions. The publish job checks the key against `lib/update/update_key.dart` before staging. Keep that key stable across releases. Packaging alone needs no private key. Both repositories receive `update.json`, `update.json.sig` and `appcast.xml`. Direct clients use the latest public release in `NavoMessenger/Navo`.

- `update_priority` defaults to `normal` and supports snooze or skip. `important` allows snooze only. Reserve `required` for mandatory upgrades after confirming that both APKs, the Windows installer and the notarized macOS DMG work.
- `update_notes` accepts public text or a JSON object with keys `en`, `zhHans`, `zhHant`, `de`, `es`, `fr`, `ja` and `ko`. Leaving it blank summarizes changed components in the latest sync.
- Open Settings → About Navo → Software update for a manual check. Direct APK and EXE builds offer optional Wi-Fi downloads. Installation needs a user action. Direct macOS uses Sparkle. Store builds use their respective stores.
- Test upgrade, cancellation and rechecking on each distribution. Older builds with checks disabled need one manual upgrade.

**`upload_to_app_store_connect`**

Uploading is off by default. Enable it to send the selected IPA or PKG to App Store Connect. With `all`, this also builds the PKG. Choose builds and submit for review separately in App Store Connect.

- [App Store Connect](https://appstoreconnect.apple.com/) · IPA / PKG · [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
- `require_windows_signing=true` → Authenticode
- [Windows release packages](https://github.com/NavoMessenger/Navo-Client/actions/workflows/windows-store.yml) → `release` → `direct` (EXE) / `store` (MSIX) / `both`

## Credentials

Use one-line Base64 for files. Create the environments before syncing and restrict them to the release branch. The last two commands write to GitHub. Replace OWNER/REPO with your own repository.

```sh
gh auth status
python3 scripts/release/credentials.py sync --platform android --repo OWNER/REPO
python3 scripts/release/credentials.py client-env --repo OWNER/REPO
```

Set the Mac store and upload secrets manually. The helper syncs only recognized settings and keeps `NAVO_NVIDIA_API_KEY` local. Official builds require a separate repository secret named `NAVO_NVIDIA_API_KEY`. Use a dedicated, quota-limited deployment key because it can be extracted from the binary. Rebuild after changing it.

| GitHub Actions | Purpose | Secrets |
| --- | --- | --- |
| Repository | Telegram | `TELEGRAM_API_ID`, `TELEGRAM_API_HASH` |
| Repository | Optional · `.env` | `NAVO_CLIENT_ENV_B64` |
| Repository | Android · Firebase | `FIREBASE_ANDROID_GOOGLE_SERVICES_JSON_B64` |
| Repository | Android · JKS | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (Optional) |
| `release-ios`, `release-macos` | GoogleService-Info.plist | `FIREBASE_CONFIG_B64` |
| `release-ios` | Apple Distribution · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `IOS_PROVISIONING_PROFILE_B64` |
| `release-macos` | Developer ID Application · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `MACOS_APNS_PROFILE_B64` (Optional) |
| `release-macos` | notarytool · P8 | `APPLE_NOTARY_KEY_B64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER` |
| `release-macos` | Apple Distribution · P12 | `MACOS_STORE_APP_CERTIFICATE_B64`, `MACOS_STORE_APP_CERTIFICATE_PASSWORD`, `MACOS_STORE_PROFILE_B64` |
| `release-macos` | Mac Installer Distribution · P12 | `MACOS_STORE_INSTALLER_CERTIFICATE_B64`, `MACOS_STORE_INSTALLER_CERTIFICATE_PASSWORD` |
| `release-ios`, `release-macos` | App Store Connect · P8 | `APP_STORE_CONNECT_KEY_B64`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID` |
| `release-windows` | Optional · Authenticode PFX | `WINDOWS_CERTIFICATE_B64`, `WINDOWS_CERTIFICATE_PASSWORD` |
| Repository | Optional · Sentry | `SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL` (Optional) |

[`credentials.py`](../scripts/release/credentials.py) · [`.env.example`](../.env.example) · [`release-packages.yml`](../.github/workflows/release-packages.yml) · [`windows-store.yml`](../.github/workflows/windows-store.yml)

**Settings → Secrets and variables → Actions → Variables** · Android · `ANDROID_RELEASE_CERT_SHA256` (SHA-256)

## Checks and recovery

Use separate builds for each example. Local output protection applies to all packages for one platform in the same hour.

**UTC · `YYMMDDHH`** · 2026-12-11 09:37 UTC → `26121109`

Build numbers use the UTC hour. For a higher number, build in a later hour. Use `--overwrite` only to replace existing local artifacts.

If a library is missing, rebuild without `--skip-native`. For a signature mismatch, check the certificate, private key, team and profile together. Run the CLI checks below without packaging.

```sh
dart buildscripts/test/build_runtime_test.dart
dart buildscripts/test/dart_defines_test.dart
dart analyze buildscripts
```

| Purpose | CLI |
| --- | --- |
| Android · TDLib + ntgcalls | `dart buildscripts/setup.dart android --out=native --arch=arm64` |
| TDLib · Android / iOS / macOS | `NAVO_REBUILD_TDLIB=1` |
| iOS · WebRTC | `--webrtc-from-source` |
| macOS · ntgcalls | `--skip-native --reuse-ntgcalls` |
| UTC | `--build-number=26121109` |

[Advanced native builds (EN)](BUILD.md#native-reference) · [TDLib](TDLIB_DIAGNOSTICS.md) · [GitHub](PUBLIC_BUILD.md)


## Native reference

The packaging CLI builds the dependencies for the selected target. Use the
commands below to isolate a failed step. Start in the repository root and
run only the commands for the target host.

### Native libraries and symbols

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

### Caches and toolchains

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

### Platform dependencies

- Visual Studio (C++), CMake, OpenSSL, and (for the installer) [Inno Setup 6](https://jrsoftware.org/isinfo.php)
  so `ISCC.exe` is on PATH, or at
  `%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe` /
  `C:\Program Files (x86)\Inno Setup 6\ISCC.exe`
- Branding / script: [`windows/packaging/exe/`](../windows/packaging/exe/)
- Local builds produce `dist/navo-<version>+<stamp>-windows.zip` and
  `dist/navo-<version>+<stamp>-windows-setup.exe` (installs to `%LOCALAPPDATA%\Navo`)
- In GitHub Actions, run **Windows release packages** from `release` with
  `direct` for the installer EXE, `store` for the Microsoft Store MSIX, or
  `both` for separate EXE and MSIX downloads. CI skips the portable ZIP.
  Authenticode signing uses the certificate in
  `release-windows` when configured. Without it, Windows may show a
  SmartScreen warning. Enable `require_windows_signing` in **Release packages**
  to require a certificate.
- The Inno installer embeds Microsoft VC++ 2015–2022 x64 redistributable
  (`vc_redist.x64.exe`, auto-downloaded by `setup.dart` on first packaging) and
  installs it when `VCRUNTIME140` is missing — required by `tdjson` / OpenSSL DLLs.
  Portable `.zip` users still need [VC++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist) if not already installed.

#### Call media (ntgcalls)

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

### Client configuration and diagnostics

The wrapper writes local platform configuration before running the Dart CLI.
Running it can replace generated Firebase files, Android key properties and
`lib/config/secrets.dart`. Keep your original inputs outside the checkout.

The local wrapper reads `.env.release` and passes `NAVO_NVIDIA_API_KEY` as a client define when configured.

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

### Widget SDK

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

### Additional workflows

- [Release APK](../.github/workflows/release.yml) is a separate publishing workflow.
  When enabled, a push to `master` or `release` can publish a GitHub release and send
  a Telegram announcement using `TELEGRAM_BOT_TOKEN` and `TELEGRAM_CI_CHANNEL`.
- [Xcode Cloud](../ios/ci_scripts/ci_post_clone.sh) prepares native iOS dependencies
  after checkout.
