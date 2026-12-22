# 构建 Navo Messenger

[English](BUILD.md) · **简体中文** · [Русский](BUILD.ru.md) · [Español](BUILD.es.md) · [Português](BUILD.pt-BR.md) · [العربية](BUILD.ar.md) · [فارسی](BUILD.fa.md) · [Türkçe](BUILD.tr.md) · [Bahasa Indonesia](BUILD.id.md) · [日本語](BUILD.ja.md)

[← Navo Messenger](../README.zh-CN.md) · [GitHub Actions](#github-actions) · [Telegram API](https://my.telegram.org/apps) · [TDLib](https://core.telegram.org/tdlib)

## 本地构建

在仓库根目录运行下列命令。先安装 Git、Python 3 和目标平台工具。首次构建会下载原生依赖，产物保存在 `dist/`。

| 目标 | 主机与工具 |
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

选择一个目标平台。下面以 Android 单个 APK 为例。正式打包时按提示提供自己的 Telegram API 凭据、Firebase 配置文件和签名材料。Windows 上可按需将 python3 换成 python。

```sh
python3 scripts/release/credentials.py init --platform android
python3 scripts/release/credentials.py run android -- --arch=arm64
```

写入 `.env` 的客户端配置可以从应用中提取。签名密钥和密码放在 Git 忽略的 `.env.release` 中。终端环境变量优先。

| 目标 | Firebase |
| --- | --- |
| Android | `android/app/google-services.json` |
| iOS | `ios/Runner/GoogleService-Info.plist` |
| macOS | `macos/Runner/GoogleService-Info.plist` |

## 各平台打包

### Android · APK / AAB

直接安装选 APK，提交 Google Play 选 AAB。本机缺少正式签名配置时，APK 可能使用调试密钥。

```sh
python3 scripts/release/credentials.py run android -- --aab
```

| CLI | 产物 |
| --- | --- |
| `--arch=arm64` | arm64-v8a APK |
| `--arch=arm` | armeabi-v7a APK |
| `--aab` | arm64-v8a APK + armeabi-v7a APK + AAB |
| `--aab-only` | AAB (arm64-v8a + armeabi-v7a) |

### iOS · IPA

使用 Apple Distribution 证书和启用生产推送的 App Store 描述文件。保留同一次归档生成的 dSYM。

```sh
python3 scripts/release/credentials.py init --platform ios
python3 scripts/release/credentials.py run ios
```

### macOS · DMG / PKG

按分发渠道选择命令。官网 DMG 需要 Developer ID Application 证书和公证。商店 PKG 需要 Apple Distribution、Mac Installer Distribution 及匹配的商店描述文件。执行最后一条命令前，先把两套商店签名身份导入钥匙串。

直接运行 Dart 命令前需准备好 `lib/config/secrets.dart` 和 Firebase 配置。可用凭据脚本生成这两个文件。打商店包时，使用下方 Dart 命令并替换描述文件路径。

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

可选 · APNs · `--apns-profile /path/to/DeveloperID.provisionprofile`

**PKG · Mac App Store · Keychain** · `im.navo.app` · APNs `production`

```sh
dart buildscripts/setup.dart macos --arch=arm64 --app-store-profile /path/to/MacAppStore.provisionprofile
```

### Windows · EXE / ZIP

安装程序自带 VC++ 运行库。使用便携 ZIP 时可能需要另行安装运行库。 [VC++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)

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

选择 `release` 分支和目标平台。运行完成后，在详情页的 Artifacts 区域点击安装包文件名即可下载原文件，无需解压外层 ZIP。调试符号和校验文件单独下载。

| `platform` | 产物 |
| --- | --- |
| `android` | APK × 2 + AAB |
| `ios` | IPA + dSYM ZIP |
| `macos` | DMG + SHA-256 |
| `macos-store` | PKG |
| `apple-store` | IPA + dSYM ZIP + PKG |
| `windows` | EXE |
| `all` | Android + iOS + macOS DMG + Windows |

**`publish_to_github_releases`**

默认关闭。选择 `release` 分支和 `all` 后开启，将两个 APK、AAB、IPA、DMG、DMG 校验文件和 Windows EXE 同时发布到本仓库与 `NavoMessenger/Navo`。调试符号和可选的商店 PKG 仅保留在 Actions。IPA 使用 App Store 签名，Windows 签名沿用 `require_windows_signing` 设置。

在本仓库的 Actions Secrets 中添加 `NAVO_RELEASES_TOKEN`，使用仅授权 `NavoMessenger/Navo` 的细粒度令牌，赋予 Contents 读写权限。本仓库使用工作流自带令牌。两个草稿均校验通过后再公开，标签为 `v<版本>-build.<UTC 构建号>`。发布中断时，在原运行中重新执行失败的任务即可。新运行不会覆盖同名版本。

**直装版更新**

发布时使用 Actions Secret `NAVO_UPDATE_SIGNING_KEY` 中的 Ed25519 PEM 私钥签署更新清单和 DMG。公钥固定在 `lib/update/update_key.dart`，现有用户依赖它，请勿单独替换密钥。发布任务在创建草稿前核对密钥。两个仓库都会收到 `update.json`、`update.json.sig`、`appcast.xml`，客户端读取公开仓库 `NavoMessenger/Navo` 的最新正式版本。仅打包无需私钥。

- `update_priority` 默认 `normal`，可以稍后提醒或跳过版本。`important` 只能稍后提醒。`required` 要求先更新，发布前须确认两种 APK、Windows 安装程序、macOS 签名和公证均可用。
- `update_notes` 可填写公开文本或按语言填写 JSON，例如 `{"zhHans":"修复消息显示","en":"Fixed message display"}`。还支持 `zhHant`、`de`、`es`、`fr`、`ja`、`ko`。留空时从最新一次同步涉及的组件生成摘要。
- 客户端的“设置 → 关于 Navo → 软件更新”支持手动检查。Android APK 和 Windows EXE 可选择仅在 Wi-Fi 下自动下载，安装需用户确认。macOS 直装版交给 Sparkle。Google Play、App Store 和 Microsoft Store 版只使用相应商店。
- 在发布下一版本之前，先安装带有更新功能的版本。用测试账号在各渠道验证更新、取消和重新检查。历史上关闭了更新检查的版本仍需手动升级一次。

**`upload_to_app_store_connect`**

默认只打包。打开上传开关后，工作流会将所选的 IPA 或 PKG 上传至 App Store Connect。选 `all` 并开启上传时还会生成 PKG。上传完成后，在 App Store Connect 里选包并手动送审。

- [App Store Connect](https://appstoreconnect.apple.com/) · IPA / PKG · [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
- `require_windows_signing=true` → Authenticode
- [Windows release packages](https://github.com/NavoMessenger/Navo-Client/actions/workflows/windows-store.yml) → `release` → `direct` (EXE) / `store` (MSIX) / `both`

## 凭据配置

文件用单行 Base64 编码。同步前先创建下表中的环境，并限定 release 分支使用。最后两条命令会写入 GitHub，请把 OWNER/REPO 换成自己的仓库。

```sh
gh auth status
python3 scripts/release/credentials.py sync --platform android --repo OWNER/REPO
python3 scripts/release/credentials.py client-env --repo OWNER/REPO
```

Mac 商店签名和自动上传所需的 Secrets 要单独设置。同步脚本仅上传白名单内的配置，`NAVO_NVIDIA_API_KEY`保留在本机。 官方构建要求单独设置同名仓库 Secret。该值会编入安装包，可被提取。请使用专用、限额的部署密钥，修改后重新打包。

| GitHub Actions | 用途 | Secrets |
| --- | --- | --- |
| Repository | Telegram | `TELEGRAM_API_ID`, `TELEGRAM_API_HASH` |
| Repository | 可选 · `.env` | `NAVO_CLIENT_ENV_B64` |
| Repository | Android · Firebase | `FIREBASE_ANDROID_GOOGLE_SERVICES_JSON_B64` |
| Repository | Android · JKS | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (可选) |
| `release-ios`, `release-macos` | GoogleService-Info.plist | `FIREBASE_CONFIG_B64` |
| `release-ios` | Apple Distribution · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `IOS_PROVISIONING_PROFILE_B64` |
| `release-macos` | Developer ID Application · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `MACOS_APNS_PROFILE_B64` (可选) |
| `release-macos` | notarytool · P8 | `APPLE_NOTARY_KEY_B64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER` |
| `release-macos` | Apple Distribution · P12 | `MACOS_STORE_APP_CERTIFICATE_B64`, `MACOS_STORE_APP_CERTIFICATE_PASSWORD`, `MACOS_STORE_PROFILE_B64` |
| `release-macos` | Mac Installer Distribution · P12 | `MACOS_STORE_INSTALLER_CERTIFICATE_B64`, `MACOS_STORE_INSTALLER_CERTIFICATE_PASSWORD` |
| `release-ios`, `release-macos` | App Store Connect · P8 | `APP_STORE_CONNECT_KEY_B64`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID` |
| `release-windows` | 可选 · Authenticode PFX | `WINDOWS_CERTIFICATE_B64`, `WINDOWS_CERTIFICATE_PASSWORD` |
| Repository | 可选 · Sentry | `SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL` (可选) |

[`credentials.py`](../scripts/release/credentials.py) · [`.env.example`](../.env.example) · [`release-packages.yml`](../.github/workflows/release-packages.yml) · [`windows-store.yml`](../.github/workflows/windows-store.yml)

**Settings → Secrets and variables → Actions → Variables** · Android · `ANDROID_RELEASE_CERT_SHA256` (SHA-256)

## 检查与排错

各示例可独立使用。同一平台在同一小时内生成的不同类型安装包也会触发本地文件保护。

**UTC · `YYMMDDHH`** · 2026-12-11 09:37 UTC → `26121109`

构建号按 UTC 小时生成。需要更高的构建号时，在下一个 UTC 小时重新打包。仅在确认要替换本地产物时使用 `--overwrite`。

缺少原生库时，去掉 `--skip-native` 重建。签名不匹配时，核对证书、私钥、团队和描述文件。下列命令可单独检查构建工具。

```sh
dart buildscripts/test/build_runtime_test.dart
dart buildscripts/test/dart_defines_test.dart
dart analyze buildscripts
```

| 用途 | CLI |
| --- | --- |
| Android · TDLib + ntgcalls | `dart buildscripts/setup.dart android --out=native --arch=arm64` |
| TDLib · Android / iOS / macOS | `NAVO_REBUILD_TDLIB=1` |
| iOS · WebRTC | `--webrtc-from-source` |
| macOS · ntgcalls | `--skip-native --reuse-ntgcalls` |
| UTC | `--build-number=26121109` |

[原生构建进阶 (EN)](BUILD.md#native-reference) · [TDLib](TDLIB_DIAGNOSTICS.md) · [GitHub](PUBLIC_BUILD.md)
