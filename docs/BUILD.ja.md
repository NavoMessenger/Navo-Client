# Navo Messenger ビルドガイド

[English](BUILD.md) · [简体中文](BUILD.zh-CN.md) · [Русский](BUILD.ru.md) · [Español](BUILD.es.md) · [Português](BUILD.pt-BR.md) · [العربية](BUILD.ar.md) · [فارسی](BUILD.fa.md) · [Türkçe](BUILD.tr.md) · [Bahasa Indonesia](BUILD.id.md) · **日本語**

[← Navo Messenger](../README.ja.md) · [GitHub Actions](#github-actions) · [Telegram API](https://my.telegram.org/apps) · [TDLib](https://core.telegram.org/tdlib)

## ローカルビルド

Git、Python 3、対象 OS のツールをインストールし、リポジトリのルートで以下のコマンドを実行します。初回はネイティブ依存関係をダウンロードします。出力先は `dist/` です。

| 対象 | 環境とツール |
| --- | --- |
| Android | Linux x86_64 / macOS arm64 · Flutter 3.47.4 · Rust · JDK 17 · Android SDK · NDK 28.2.13676358 · Bash · CMake · Ninja · gperf |
| iOS | macOS · Flutter 3.47.4 · Rust · Xcode · CocoaPods · Ruby · CMake · gperf · OpenSSL 3 |
| macOS | Apple Silicon · Flutter 3.47.4 · Rust · Xcode · CocoaPods · Ruby · CMake · gperf · OpenSSL 3 · Meson · Ninja |
| Windows | Windows x64 · [Flutter 3.47.9](../windows/flutter_sdk.version) · Visual Studio 2022 C++ · Git Bash · PowerShell · CMake · Ninja · OpenSSL · [Inno Setup 6](https://jrsoftware.org/isinfo.php) |

```sh
git clone https://github.com/NavoMessenger/Navo-Client.git
cd Navo-Client
flutter doctor -v
flutter pub get
dart pub get --directory buildscripts
python3 scripts/release/credentials.py client-env
```

対象 OS を一つ選びます。Android の例では APK を一つ生成します。配布用には自分の Telegram API 認証情報、Firebase 設定ファイル、署名情報を入力します。Windows では必要に応じて python3 を python に置き換えてください。

```sh
python3 scripts/release/credentials.py init --platform android
python3 scripts/release/credentials.py run android -- --arch=arm64
```

`.env` の設定はアプリから取り出せます。署名鍵やパスワードは Git の管理対象外の `.env.release` に保存します。シェルの環境変数が優先されます。

| 対象 | Firebase |
| --- | --- |
| Android | `android/app/google-services.json` |
| iOS | `ios/Runner/GoogleService-Info.plist` |
| macOS | `macos/Runner/GoogleService-Info.plist` |

## OS 別のパッケージ

### Android · APK / AAB

直接インストールには APK、Google Play には AAB を使います。配布用キーストアがない場合、ローカルの APK にはデバッグ鍵が使われることがあります。

```sh
python3 scripts/release/credentials.py run android -- --aab
```

| CLI | 生成物 |
| --- | --- |
| `--arch=arm64` | arm64-v8a APK |
| `--arch=arm` | armeabi-v7a APK |
| `--aab` | arm64-v8a APK + armeabi-v7a APK + AAB |
| `--aab-only` | AAB (arm64-v8a + armeabi-v7a) |

### iOS · IPA

Apple Distribution と本番用プッシュ通知を有効にした App Store プロファイルを使います。同じアーカイブの dSYM を保管してください。

```sh
python3 scripts/release/credentials.py init --platform ios
python3 scripts/release/credentials.py run ios
```

### macOS · DMG / PKG

配布先に合わせて選択します。ウェブ配布用 DMG には Developer ID Application と Apple の公証が必要です。ストア用 PKG には Apple Distribution、Mac Installer Distribution と対応するプロファイルが必要です。最後のコマンドを実行する前に両方の署名 ID をキーチェーンに登録します。

Dart を直接実行するには `lib/config/secrets.dart` と Firebase の設定が必要です。認証情報ツールで両方を生成できます。ストア向けには Dart コマンドに自分のプロファイルのパスを指定します。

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

任意 · APNs · `--apns-profile /path/to/DeveloperID.provisionprofile`

**PKG · Mac App Store · Keychain** · `im.navo.app` · APNs `production`

```sh
dart buildscripts/setup.dart macos --arch=arm64 --app-store-profile /path/to/MacAppStore.provisionprofile
```

### Windows · EXE / ZIP

インストーラには VC++ ランタイムが含まれます。ポータブル ZIP では別途インストールが必要な場合があります。 [VC++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)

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

release ブランチと対象 OS を選び、実行後に Artifacts からダウンロードします。

| `platform` | 生成物 |
| --- | --- |
| `android` | APK × 2 + AAB |
| `ios` | IPA + dSYM ZIP |
| `macos` | DMG + SHA-256 |
| `macos-store` | PKG |
| `apple-store` | IPA + dSYM ZIP + PKG |
| `windows` | EXE |
| `all` | Android + iOS + macOS DMG + Windows |

**`upload_to_app_store_connect`**

アップロードは初期設定でオフです。有効にすると選択した IPA または PKG が App Store Connect に送信されます。`all` の場合は PKG も生成します。審査には App Store Connect でビルドを選んで手動で提出します。

- [App Store Connect](https://appstoreconnect.apple.com/) · IPA / PKG · [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
- `require_windows_signing=true` → Authenticode
- [Windows release packages](https://github.com/NavoMessenger/Navo-Client/actions/workflows/windows-store.yml) → `release` → `direct` (EXE) / `store` (MSIX) / `both`

## 認証情報

ファイルは 1 行の Base64 に変換します。同期前に環境を作成し、release ブランチに限定します。最後の二つのコマンドは GitHub に書き込みます。OWNER/REPO を自分のリポジトリに置き換えてください。

```sh
gh auth status
python3 scripts/release/credentials.py sync --platform android --repo OWNER/REPO
python3 scripts/release/credentials.py client-env --repo OWNER/REPO
```

Mac App Store の署名とアップロード用の Secrets は個別に設定します。同期ツールは許可された項目だけを送信し、`NAVO_NVIDIA_API_KEY` キーはローカルに保持します。

| GitHub Actions | 用途 | Secrets |
| --- | --- | --- |
| Repository | Telegram | `TELEGRAM_API_ID`, `TELEGRAM_API_HASH` |
| Repository | 任意 · `.env` | `NAVO_CLIENT_ENV_B64` |
| Repository | Android · Firebase | `FIREBASE_ANDROID_GOOGLE_SERVICES_JSON_B64` |
| Repository | Android · JKS | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (任意) |
| `release-ios`, `release-macos` | GoogleService-Info.plist | `FIREBASE_CONFIG_B64` |
| `release-ios` | Apple Distribution · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `IOS_PROVISIONING_PROFILE_B64` |
| `release-macos` | Developer ID Application · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `MACOS_APNS_PROFILE_B64` (任意) |
| `release-macos` | notarytool · P8 | `APPLE_NOTARY_KEY_B64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER` |
| `release-macos` | Apple Distribution · P12 | `MACOS_STORE_APP_CERTIFICATE_B64`, `MACOS_STORE_APP_CERTIFICATE_PASSWORD`, `MACOS_STORE_PROFILE_B64` |
| `release-macos` | Mac Installer Distribution · P12 | `MACOS_STORE_INSTALLER_CERTIFICATE_B64`, `MACOS_STORE_INSTALLER_CERTIFICATE_PASSWORD` |
| `release-ios`, `release-macos` | App Store Connect · P8 | `APP_STORE_CONNECT_KEY_B64`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID` |
| `release-windows` | 任意 · Authenticode PFX | `WINDOWS_CERTIFICATE_B64`, `WINDOWS_CERTIFICATE_PASSWORD` |
| Repository | 任意 · Sentry | `SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL` (任意) |

[`credentials.py`](../scripts/release/credentials.py) · [`.env.example`](../.env.example) · [`release-packages.yml`](../.github/workflows/release-packages.yml) · [`windows-store.yml`](../.github/workflows/windows-store.yml)

**Settings → Secrets and variables → Actions → Variables** · Android · `ANDROID_RELEASE_CERT_SHA256` (SHA-256)

## 確認とトラブルシューティング

各例は個別に実行します。同じ時間帯に同じ OS 向けのパッケージを作成する場合は形式が違っても上書き防止が働きます。

**UTC · `YYMMDDHH`** · 2026-12-11 09:37 UTC → `26121109`

ビルド番号は UTC で毎時更新されます。より大きな番号が必要なら次の時間帯に実行します。既存のローカル出力を置き換える場合のみ `--overwrite` を使います。

ライブラリが見つからない場合は `--skip-native` を外して再ビルドします。署名エラーでは証明書、秘密鍵、チーム、プロファイルを照合します。以下のコマンドでパッケージを作成せずに CLI を検証できます。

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

[ネイティブビルドの詳細 (EN)](BUILD.md#native-reference) · [TDLib](TDLIB_DIAGNOSTICS.md) · [GitHub](PUBLIC_BUILD.md)
