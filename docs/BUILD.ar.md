# دليل بناء Navo Messenger

[English](BUILD.md) · [简体中文](BUILD.zh-CN.md) · [Русский](BUILD.ru.md) · [Español](BUILD.es.md) · [Português](BUILD.pt-BR.md) · **العربية** · [فارسی](BUILD.fa.md) · [Türkçe](BUILD.tr.md) · [Bahasa Indonesia](BUILD.id.md) · [日本語](BUILD.ja.md)

[← Navo Messenger](../README.ar.md) · [GitHub Actions](#github-actions) · [Telegram API](https://my.telegram.org/apps) · [TDLib](https://core.telegram.org/tdlib)

## البناء المحلي

نفّذ الأوامر من جذر المستودع بعد تثبيت Git وPython 3 وأدوات المنصة. تُنزَّل المكتبات الأصلية عند أول بناء وتُحفظ الحزم في `dist/`.

| المنصة | النظام والأدوات |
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

اختر منصة واحدة. ينشئ مثال Android ملف APK واحدًا. لإصدار نسخة للتوزيع، أدخل بيانات Telegram API وملف Firebase وبيانات التوقيع الخاصة بك عند الطلب. في Windows يمكنك استخدام python بدلًا من python3.

```sh
python3 scripts/release/credentials.py init --platform android
python3 scripts/release/credentials.py run android -- --arch=arm64
```

يمكن استخراج قيم `.env` من التطبيق. احفظ مفاتيح التوقيع وكلمات المرور في `.env.release` الذي يتجاهله Git. لمتغيرات البيئة الأولوية.

| المنصة | Firebase |
| --- | --- |
| Android | `android/app/google-services.json` |
| iOS | `ios/Runner/GoogleService-Info.plist` |
| macOS | `macos/Runner/GoogleService-Info.plist` |

## حزم المنصات

### Android · APK / AAB

استخدم APK للتثبيت وAAB للنشر على Google Play. قد يستخدم APK المحلي مفتاح التصحيح عند غياب مخزن مفاتيح الإصدار.

```sh
python3 scripts/release/credentials.py run android -- --aab
```

| CLI | الناتج |
| --- | --- |
| `--arch=arm64` | arm64-v8a APK |
| `--arch=arm` | armeabi-v7a APK |
| `--aab` | arm64-v8a APK + armeabi-v7a APK + AAB |
| `--aab-only` | AAB (arm64-v8a + armeabi-v7a) |

### iOS · IPA

استخدم شهادة Apple Distribution وملف تعريف App Store يدعم إشعارات الإنتاج. احتفظ بملفات dSYM من الأرشيف نفسه.

```sh
python3 scripts/release/credentials.py init --platform ios
python3 scripts/release/credentials.py run ios
```

### macOS · DMG / PKG

اختر قناة التوزيع. يتطلب DMG للموقع شهادة Developer ID Application وتوثيق Apple. يتطلب PKG شهادتي Apple Distribution وMac Installer Distribution وملف تعريف المتجر المطابق. ثبّت هويتي التوقيع في سلسلة المفاتيح قبل تنفيذ الأمر الأخير.

تتطلب أوامر Dart المباشرة ملف `lib/config/secrets.dart` وإعدادات Firebase. تُنشئ أداة بيانات الاعتماد كليهما. استخدم أمر Dart مع مسار ملف تعريف المتجر الخاص بك.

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

اختياري · APNs · `--apns-profile /path/to/DeveloperID.provisionprofile`

**PKG · Mac App Store · Keychain** · `im.navo.app` · APNs `production`

```sh
dart buildscripts/setup.dart macos --arch=arm64 --app-store-profile /path/to/MacAppStore.provisionprofile
```

### Windows · EXE / ZIP

يتضمن المثبّت مكتبات تشغيل VC++. قد تحتاج إلى تثبيتها بشكل منفصل مع حزمة ZIP المحمولة. [VC++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)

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

اختر فرع release والمنصة ثم نزّل النتائج من قسم Artifacts في صفحة التشغيل.

| `platform` | الناتج |
| --- | --- |
| `android` | APK × 2 + AAB |
| `ios` | IPA + dSYM ZIP |
| `macos` | DMG + SHA-256 |
| `macos-store` | PKG |
| `apple-store` | IPA + dSYM ZIP + PKG |
| `windows` | EXE |
| `all` | Android + iOS + macOS DMG + Windows |

**`upload_to_app_store_connect`**

الرفع معطّل افتراضيًا. فعّله لرفع IPA أو PKG إلى App Store Connect. مع `all` يُنشأ PKG أيضًا. اختر البناء وأرسله للمراجعة يدويًا في App Store Connect.

- [App Store Connect](https://appstoreconnect.apple.com/) · IPA / PKG · [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
- `require_windows_signing=true` → Authenticode
- [Windows release packages](https://github.com/NavoMessenger/Navo-Client/actions/workflows/windows-store.yml) → `release` → `direct` (EXE) / `store` (MSIX) / `both`

## بيانات الاعتماد

رمّز كل ملف بصيغة Base64 في سطر واحد. أنشئ البيئات واقصرها على فرع release قبل المزامنة. يكتب الأمران الأخيران في GitHub. استبدل OWNER/REPO باسم مستودعك.

```sh
gh auth status
python3 scripts/release/credentials.py sync --platform android --repo OWNER/REPO
python3 scripts/release/credentials.py client-env --repo OWNER/REPO
```

أضف أسرار متجر Mac والرفع يدويًا. يزامن البرنامج الإعدادات المسموح بها فقط ويبقي مفتاح `NAVO_NVIDIA_API_KEY` محليًا.

| GitHub Actions | الغرض | Secrets |
| --- | --- | --- |
| Repository | Telegram | `TELEGRAM_API_ID`, `TELEGRAM_API_HASH` |
| Repository | اختياري · `.env` | `NAVO_CLIENT_ENV_B64` |
| Repository | Android · Firebase | `FIREBASE_ANDROID_GOOGLE_SERVICES_JSON_B64` |
| Repository | Android · JKS | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (اختياري) |
| `release-ios`, `release-macos` | GoogleService-Info.plist | `FIREBASE_CONFIG_B64` |
| `release-ios` | Apple Distribution · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `IOS_PROVISIONING_PROFILE_B64` |
| `release-macos` | Developer ID Application · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `MACOS_APNS_PROFILE_B64` (اختياري) |
| `release-macos` | notarytool · P8 | `APPLE_NOTARY_KEY_B64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER` |
| `release-macos` | Apple Distribution · P12 | `MACOS_STORE_APP_CERTIFICATE_B64`, `MACOS_STORE_APP_CERTIFICATE_PASSWORD`, `MACOS_STORE_PROFILE_B64` |
| `release-macos` | Mac Installer Distribution · P12 | `MACOS_STORE_INSTALLER_CERTIFICATE_B64`, `MACOS_STORE_INSTALLER_CERTIFICATE_PASSWORD` |
| `release-ios`, `release-macos` | App Store Connect · P8 | `APP_STORE_CONNECT_KEY_B64`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID` |
| `release-windows` | اختياري · Authenticode PFX | `WINDOWS_CERTIFICATE_B64`, `WINDOWS_CERTIFICATE_PASSWORD` |
| Repository | اختياري · Sentry | `SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL` (اختياري) |

[`credentials.py`](../scripts/release/credentials.py) · [`.env.example`](../.env.example) · [`release-packages.yml`](../.github/workflows/release-packages.yml) · [`windows-store.yml`](../.github/workflows/windows-store.yml)

**Settings → Secrets and variables → Actions → Variables** · Android · `ANDROID_RELEASE_CERT_SHA256` (SHA-256)

## التحقق وحل المشكلات

الأمثلة مستقلة. تشمل الحماية من الكتابة فوق الملفات جميع حزم المنصة نفسها خلال الساعة نفسها.

**UTC · `YYMMDDHH`** · 2026-12-11 09:37 UTC → `26121109`

يتغير رقم البناء كل ساعة بتوقيت UTC. انتظر الساعة التالية للحصول على رقم أعلى. استخدم `--overwrite` فقط لاستبدال الملفات المحلية.

عند غياب مكتبة أعد البناء دون `--skip-native`. عند تعذر التوقيع راجع الشهادة والمفتاح الخاص والفريق وملف التعريف. تتحقق الأوامر التالية من أدوات البناء دون إنشاء حزم.

```sh
dart buildscripts/test/build_runtime_test.dart
dart buildscripts/test/dart_defines_test.dart
dart analyze buildscripts
```

| الغرض | CLI |
| --- | --- |
| Android · TDLib + ntgcalls | `dart buildscripts/setup.dart android --out=native --arch=arm64` |
| TDLib · Android / iOS / macOS | `NAVO_REBUILD_TDLIB=1` |
| iOS · WebRTC | `--webrtc-from-source` |
| macOS · ntgcalls | `--skip-native --reuse-ntgcalls` |
| UTC | `--build-number=26121109` |

[بناء المكتبات الأصلية (EN)](BUILD.md#native-reference) · [TDLib](TDLIB_DIAGNOSTICS.md) · [GitHub](PUBLIC_BUILD.md)
