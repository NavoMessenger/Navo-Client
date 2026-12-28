# راهنمای ساخت Navo Messenger

[English](BUILD.md) · [简体中文](BUILD.zh-CN.md) · [Русский](BUILD.ru.md) · [Español](BUILD.es.md) · [Português](BUILD.pt-BR.md) · [العربية](BUILD.ar.md) · **فارسی** · [Türkçe](BUILD.tr.md) · [Bahasa Indonesia](BUILD.id.md) · [日本語](BUILD.ja.md)

[← Navo Messenger](../README.fa.md) · [GitHub Actions](#github-actions) · [Telegram API](https://my.telegram.org/apps) · [TDLib](https://core.telegram.org/tdlib)

## ساخت محلی

دستورها را از ریشهٔ مخزن اجرا کنید. ابتدا Git و Python 3 و ابزارهای پلتفرم را نصب کنید. در اولین ساخت، وابستگی‌های بومی دانلود و بسته‌ها در `dist/` ذخیره می‌شوند.

| پلتفرم | سیستم و ابزارها |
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

یک پلتفرم را انتخاب کنید. نمونهٔ اندروید یک APK می‌سازد. برای انتشار، مشخصات Telegram API، فایل Firebase و اطلاعات امضای خود را وارد کنید. در ویندوز در صورت نیاز به‌جای python3 از python استفاده کنید.

```sh
python3 scripts/release/credentials.py init --platform android
python3 scripts/release/credentials.py run android -- --arch=arm64
```

مقادیر `.env` از برنامه قابل استخراج‌اند. کلیدهای امضا و گذرواژه‌ها را در `.env.release` نگه دارید که Git نادیده می‌گیرد. متغیرهای محیطی اولویت دارند.

| پلتفرم | Firebase |
| --- | --- |
| Android | `android/app/google-services.json` |
| iOS | `ios/Runner/GoogleService-Info.plist` |
| macOS | `macos/Runner/GoogleService-Info.plist` |

## بسته‌های هر پلتفرم

### Android · APK / AAB

برای نصب از APK و برای Google Play از AAB استفاده کنید. اگر مخزن کلید انتشار موجود نباشد، APK محلی ممکن است با کلید اشکال‌زدایی امضا شود.

```sh
python3 scripts/release/credentials.py run android -- --aab
```

| CLI | خروجی |
| --- | --- |
| `--arch=arm64` | arm64-v8a APK |
| `--arch=arm` | armeabi-v7a APK |
| `--aab` | arm64-v8a APK + armeabi-v7a APK + AAB |
| `--aab-only` | AAB (arm64-v8a + armeabi-v7a) |

### iOS · IPA

از گواهی Apple Distribution و پروفایل App Store با اعلان‌های محیط تولید استفاده کنید. فایل‌های dSYM را از همان آرشیو نگه دارید.

```sh
python3 scripts/release/credentials.py init --platform ios
python3 scripts/release/credentials.py run ios
```

### macOS · DMG / PKG

روش توزیع را انتخاب کنید. DMG وب‌سایت به Developer ID Application و تأیید اپل نیاز دارد. برای PKG گواهی‌های Apple Distribution و Mac Installer Distribution و پروفایل متناظر فروشگاه لازم است. پیش از دستور آخر هر دو هویت امضا را در Keychain نصب کنید.

برای اجرای مستقیم Dart به `lib/config/secrets.dart` و تنظیمات Firebase نیاز دارید. ابزار اطلاعات دسترسی هر دو را می‌سازد. برای فروشگاه مسیر پروفایل خود را در دستور Dart وارد کنید.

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

اختیاری · APNs · `--apns-profile /path/to/DeveloperID.provisionprofile`

**PKG · Mac App Store · Keychain** · `im.navo.app` · APNs `production`

```sh
dart buildscripts/setup.dart macos --arch=arm64 --app-store-profile /path/to/MacAppStore.provisionprofile
```

### Windows · EXE / ZIP

نصاب شامل کتابخانه‌های اجرای VC++ است. برای نسخهٔ قابل حمل ZIP ممکن است نصب جداگانه لازم باشد. [VC++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)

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

شاخهٔ release و پلتفرم را انتخاب کنید. خروجی را از قسمت Artifacts در صفحهٔ اجرا دانلود کنید.

| `platform` | خروجی |
| --- | --- |
| `android` | APK × 2 + AAB |
| `ios` | IPA + dSYM ZIP |
| `macos` | DMG + SHA-256 |
| `macos-store` | PKG |
| `apple-store` | IPA + dSYM ZIP + PKG |
| `windows` | EXE |
| `all` | Android + iOS + macOS DMG + Windows |

**`upload_to_app_store_connect`**

بارگذاری به‌صورت پیش‌فرض خاموش است. آن را برای ارسال IPA یا PKG به App Store Connect روشن کنید. با انتخاب `all`، بستهٔ PKG هم ساخته می‌شود. ساخت را در App Store Connect انتخاب و دستی برای بررسی ارسال کنید.

- [App Store Connect](https://appstoreconnect.apple.com/) · IPA / PKG · [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
- `require_windows_signing=true` → Authenticode
- [Windows release packages](https://github.com/NavoMessenger/Navo-Client/actions/workflows/windows-store.yml) → `release` → `direct` (EXE) / `store` (MSIX) / `both`

## اطلاعات دسترسی

هر فایل را در یک خط با Base64 رمزگذاری کنید. محیط‌ها را بسازید و دسترسی را به شاخهٔ release محدود کنید. دو دستور آخر در GitHub داده می‌نویسند. OWNER/REPO را با مخزن خود جایگزین کنید.

```sh
gh auth status
python3 scripts/release/credentials.py sync --platform android --repo OWNER/REPO
python3 scripts/release/credentials.py client-env --repo OWNER/REPO
```

مقادیر محرمانهٔ فروشگاه مک و بارگذاری را دستی تنظیم کنید. ابزار فقط تنظیمات مجاز را همگام می‌کند و کلید `NAVO_NVIDIA_API_KEY` روی دستگاه می‌ماند.

| GitHub Actions | کاربرد | Secrets |
| --- | --- | --- |
| Repository | Telegram | `TELEGRAM_API_ID`, `TELEGRAM_API_HASH` |
| Repository | اختیاری · `.env` | `NAVO_CLIENT_ENV_B64` |
| Repository | Android · Firebase | `FIREBASE_ANDROID_GOOGLE_SERVICES_JSON_B64` |
| Repository | Android · JKS | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (اختیاری) |
| `release-ios`, `release-macos` | GoogleService-Info.plist | `FIREBASE_CONFIG_B64` |
| `release-ios` | Apple Distribution · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `IOS_PROVISIONING_PROFILE_B64` |
| `release-macos` | Developer ID Application · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `MACOS_APNS_PROFILE_B64` (اختیاری) |
| `release-macos` | notarytool · P8 | `APPLE_NOTARY_KEY_B64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER` |
| `release-macos` | Apple Distribution · P12 | `MACOS_STORE_APP_CERTIFICATE_B64`, `MACOS_STORE_APP_CERTIFICATE_PASSWORD`, `MACOS_STORE_PROFILE_B64` |
| `release-macos` | Mac Installer Distribution · P12 | `MACOS_STORE_INSTALLER_CERTIFICATE_B64`, `MACOS_STORE_INSTALLER_CERTIFICATE_PASSWORD` |
| `release-ios`, `release-macos` | App Store Connect · P8 | `APP_STORE_CONNECT_KEY_B64`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID` |
| `release-windows` | اختیاری · Authenticode PFX | `WINDOWS_CERTIFICATE_B64`, `WINDOWS_CERTIFICATE_PASSWORD` |
| Repository | اختیاری · Sentry | `SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL` (اختیاری) |

[`credentials.py`](../scripts/release/credentials.py) · [`.env.example`](../.env.example) · [`release-packages.yml`](../.github/workflows/release-packages.yml) · [`windows-store.yml`](../.github/workflows/windows-store.yml)

**Settings → Secrets and variables → Actions → Variables** · Android · `ANDROID_RELEASE_CERT_SHA256` (SHA-256)

## بررسی و رفع خطا

نمونه‌ها مستقل‌اند. محافظت از بازنویسی همهٔ بسته‌های یک پلتفرم را در همان ساعت پوشش می‌دهد.

**UTC · `YYMMDDHH`** · 2026-12-11 09:37 UTC → `26121109`

شمارهٔ ساخت هر ساعت به وقت UTC تغییر می‌کند. برای شمارهٔ بزرگ‌تر تا ساعت بعد صبر کنید. از `--overwrite` فقط برای جایگزینی خروجی محلی استفاده کنید.

اگر کتابخانه‌ای پیدا نشد، بدون `--skip-native` دوباره بسازید. برای خطای امضا گواهی، کلید خصوصی، تیم و پروفایل را بررسی کنید. دستورهای زیر ابزار ساخت را بدون تولید بسته آزمایش می‌کنند.

```sh
dart buildscripts/test/build_runtime_test.dart
dart buildscripts/test/dart_defines_test.dart
dart analyze buildscripts
```

| کاربرد | CLI |
| --- | --- |
| Android · TDLib + ntgcalls | `dart buildscripts/setup.dart android --out=native --arch=arm64` |
| TDLib · Android / iOS / macOS | `NAVO_REBUILD_TDLIB=1` |
| iOS · WebRTC | `--webrtc-from-source` |
| macOS · ntgcalls | `--skip-native --reuse-ntgcalls` |
| UTC | `--build-number=26121109` |

[ساخت کتابخانه‌های بومی (EN)](BUILD.md#native-reference) · [TDLib](TDLIB_DIAGNOSTICS.md) · [GitHub](PUBLIC_BUILD.md)
