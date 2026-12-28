# Сборка Navo Messenger

[English](BUILD.md) · [简体中文](BUILD.zh-CN.md) · **Русский** · [Español](BUILD.es.md) · [Português](BUILD.pt-BR.md) · [العربية](BUILD.ar.md) · [فارسی](BUILD.fa.md) · [Türkçe](BUILD.tr.md) · [Bahasa Indonesia](BUILD.id.md) · [日本語](BUILD.ja.md)

[← Navo Messenger](../README.ru.md) · [GitHub Actions](#github-actions) · [Telegram API](https://my.telegram.org/apps) · [TDLib](https://core.telegram.org/tdlib)

## Локальная сборка

Запускайте команды из корня репозитория. Установите Git, Python 3 и инструменты для целевой платформы. При первой сборке загружаются нативные зависимости. Готовые пакеты появятся в `dist/`.

| Платформа | Система и инструменты |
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

Выберите одну платформу. В примере для Android создаётся один APK. Для релиза укажите свои данные Telegram API, файл Firebase и данные подписи. В Windows при необходимости используйте python вместо python3.

```sh
python3 scripts/release/credentials.py init --platform android
python3 scripts/release/credentials.py run android -- --arch=arm64
```

Настройки из `.env` можно извлечь из приложения. Храните ключи и пароли в исключённом из Git файле `.env.release`. Переменные оболочки имеют приоритет.

| Платформа | Firebase |
| --- | --- |
| Android | `android/app/google-services.json` |
| iOS | `ios/Runner/GoogleService-Info.plist` |
| macOS | `macos/Runner/GoogleService-Info.plist` |

## Пакеты по платформам

### Android · APK / AAB

APK подходит для установки, AAB — для Google Play. Без хранилища ключей релиза локальный APK может получить отладочную подпись.

```sh
python3 scripts/release/credentials.py run android -- --aab
```

| CLI | Результат |
| --- | --- |
| `--arch=arm64` | arm64-v8a APK |
| `--arch=arm` | armeabi-v7a APK |
| `--aab` | arm64-v8a APK + armeabi-v7a APK + AAB |
| `--aab-only` | AAB (arm64-v8a + armeabi-v7a) |

### iOS · IPA

Используйте Apple Distribution и профиль App Store с поддержкой рабочих push-уведомлений. Сохраните dSYM из того же архива.

```sh
python3 scripts/release/credentials.py init --platform ios
python3 scripts/release/credentials.py run ios
```

### macOS · DMG / PKG

Выберите канал распространения. Для DMG нужны Developer ID Application и нотариальное заверение Apple. Для PKG нужны Apple Distribution, Mac Installer Distribution и соответствующий профиль магазина. Перед последней командой добавьте оба сертификата с закрытыми ключами в Связку ключей.

Для прямых команд Dart нужны `lib/config/secrets.dart` и конфигурация Firebase. Их создаёт скрипт учётных данных. Для магазина укажите путь к своему профилю в команде Dart.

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

Дополнительно · APNs · `--apns-profile /path/to/DeveloperID.provisionprofile`

**PKG · Mac App Store · Keychain** · `im.navo.app` · APNs `production`

```sh
dart buildscripts/setup.dart macos --arch=arm64 --app-store-profile /path/to/MacAppStore.provisionprofile
```

### Windows · EXE / ZIP

Установщик содержит библиотеки VC++. Для переносимого ZIP их иногда нужно установить отдельно. [VC++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)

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

Выберите ветку release и платформу. Скачайте результат в разделе Artifacts завершённого запуска.

| `platform` | Результат |
| --- | --- |
| `android` | APK × 2 + AAB |
| `ios` | IPA + dSYM ZIP |
| `macos` | DMG + SHA-256 |
| `macos-store` | PKG |
| `apple-store` | IPA + dSYM ZIP + PKG |
| `windows` | EXE |
| `all` | Android + iOS + macOS DMG + Windows |

**`upload_to_app_store_connect`**

Загрузка по умолчанию отключена. Включите её для отправки IPA или PKG в App Store Connect. При выборе `all` дополнительно создаётся PKG. Выберите сборку и отправьте её на проверку вручную в App Store Connect.

- [App Store Connect](https://appstoreconnect.apple.com/) · IPA / PKG · [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
- `require_windows_signing=true` → Authenticode
- [Windows release packages](https://github.com/NavoMessenger/Navo-Client/actions/workflows/windows-store.yml) → `release` → `direct` (EXE) / `store` (MSIX) / `both`

## Учётные данные

Кодируйте файлы в Base64 одной строкой. До синхронизации создайте окружения и разрешите доступ только ветке release. Последние две команды записывают данные в GitHub. Замените OWNER/REPO именем своего репозитория.

```sh
gh auth status
python3 scripts/release/credentials.py sync --platform android --repo OWNER/REPO
python3 scripts/release/credentials.py client-env --repo OWNER/REPO
```

Настройте секреты для Mac App Store и загрузки вручную. Скрипт передаёт только разрешённые параметры и оставляет ключ `NAVO_NVIDIA_API_KEY` на компьютере.

| GitHub Actions | Назначение | Secrets |
| --- | --- | --- |
| Repository | Telegram | `TELEGRAM_API_ID`, `TELEGRAM_API_HASH` |
| Repository | Дополнительно · `.env` | `NAVO_CLIENT_ENV_B64` |
| Repository | Android · Firebase | `FIREBASE_ANDROID_GOOGLE_SERVICES_JSON_B64` |
| Repository | Android · JKS | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (Дополнительно) |
| `release-ios`, `release-macos` | GoogleService-Info.plist | `FIREBASE_CONFIG_B64` |
| `release-ios` | Apple Distribution · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `IOS_PROVISIONING_PROFILE_B64` |
| `release-macos` | Developer ID Application · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `MACOS_APNS_PROFILE_B64` (Дополнительно) |
| `release-macos` | notarytool · P8 | `APPLE_NOTARY_KEY_B64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER` |
| `release-macos` | Apple Distribution · P12 | `MACOS_STORE_APP_CERTIFICATE_B64`, `MACOS_STORE_APP_CERTIFICATE_PASSWORD`, `MACOS_STORE_PROFILE_B64` |
| `release-macos` | Mac Installer Distribution · P12 | `MACOS_STORE_INSTALLER_CERTIFICATE_B64`, `MACOS_STORE_INSTALLER_CERTIFICATE_PASSWORD` |
| `release-ios`, `release-macos` | App Store Connect · P8 | `APP_STORE_CONNECT_KEY_B64`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID` |
| `release-windows` | Дополнительно · Authenticode PFX | `WINDOWS_CERTIFICATE_B64`, `WINDOWS_CERTIFICATE_PASSWORD` |
| Repository | Дополнительно · Sentry | `SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL` (Дополнительно) |

[`credentials.py`](../scripts/release/credentials.py) · [`.env.example`](../.env.example) · [`release-packages.yml`](../.github/workflows/release-packages.yml) · [`windows-store.yml`](../.github/workflows/windows-store.yml)

**Settings → Secrets and variables → Actions → Variables** · Android · `ANDROID_RELEASE_CERT_SHA256` (SHA-256)

## Проверки и устранение ошибок

Примеры независимы. Защита от перезаписи действует для всех пакетов одной платформы в течение часа.

**UTC · `YYMMDDHH`** · 2026-12-11 09:37 UTC → `26121109`

Номер сборки меняется каждый час по UTC. Для большего номера дождитесь следующего часа. Используйте `--overwrite` только для замены локальных файлов.

Если библиотеки отсутствуют, повторите сборку без `--skip-native`. При ошибке подписи сверьте сертификат, закрытый ключ, команду и профиль. Следующие команды проверяют инструменты без сборки приложения.

```sh
dart buildscripts/test/build_runtime_test.dart
dart buildscripts/test/dart_defines_test.dart
dart analyze buildscripts
```

| Назначение | CLI |
| --- | --- |
| Android · TDLib + ntgcalls | `dart buildscripts/setup.dart android --out=native --arch=arm64` |
| TDLib · Android / iOS / macOS | `NAVO_REBUILD_TDLIB=1` |
| iOS · WebRTC | `--webrtc-from-source` |
| macOS · ntgcalls | `--skip-native --reuse-ntgcalls` |
| UTC | `--build-number=26121109` |

[Нативные сборки (EN)](BUILD.md#native-reference) · [TDLib](TDLIB_DIAGNOSTICS.md) · [GitHub](PUBLIC_BUILD.md)
