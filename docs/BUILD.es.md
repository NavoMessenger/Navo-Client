# Compilar Navo Messenger

[English](BUILD.md) · [简体中文](BUILD.zh-CN.md) · [Русский](BUILD.ru.md) · **Español** · [Português](BUILD.pt-BR.md) · [العربية](BUILD.ar.md) · [فارسی](BUILD.fa.md) · [Türkçe](BUILD.tr.md) · [Bahasa Indonesia](BUILD.id.md) · [日本語](BUILD.ja.md)

[← Navo Messenger](../README.es.md) · [GitHub Actions](#github-actions) · [Telegram API](https://my.telegram.org/apps) · [TDLib](https://core.telegram.org/tdlib)

## Compilación local

Ejecuta los comandos en la raíz del repositorio. Instala Git, Python 3 y las herramientas de tu plataforma. La primera compilación descarga las dependencias nativas. Los paquetes se guardan en `dist/`.

| Plataforma | Sistema y herramientas |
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

Elige una plataforma. El ejemplo de Android genera un APK. Para distribuirlo, introduce tus credenciales de Telegram API, el archivo de Firebase y los datos de firma. En Windows puedes usar python en lugar de python3.

```sh
python3 scripts/release/credentials.py init --platform android
python3 scripts/release/credentials.py run android -- --arch=arm64
```

Los valores de `.env` se pueden extraer de la aplicación. Guarda claves de firma y contraseñas en `.env.release`, que Git ignora. Las variables del entorno tienen prioridad.

| Plataforma | Firebase |
| --- | --- |
| Android | `android/app/google-services.json` |
| iOS | `ios/Runner/GoogleService-Info.plist` |
| macOS | `macos/Runner/GoogleService-Info.plist` |

## Paquetes por plataforma

### Android · APK / AAB

Usa el APK para instalar y el AAB para Google Play. Sin un almacén de claves de distribución, el APK local puede usar la clave de depuración.

```sh
python3 scripts/release/credentials.py run android -- --aab
```

| CLI | Resultado |
| --- | --- |
| `--arch=arm64` | arm64-v8a APK |
| `--arch=arm` | armeabi-v7a APK |
| `--aab` | arm64-v8a APK + armeabi-v7a APK + AAB |
| `--aab-only` | AAB (arm64-v8a + armeabi-v7a) |

### iOS · IPA

Usa Apple Distribution y un perfil de App Store con notificaciones push de producción. Conserva los dSYM del mismo archivo de compilación.

```sh
python3 scripts/release/credentials.py init --platform ios
python3 scripts/release/credentials.py run ios
```

### macOS · DMG / PKG

Elige un canal. El DMG para la web requiere Developer ID Application y notarización. El PKG requiere Apple Distribution, Mac Installer Distribution y un perfil de la tienda compatible. Instala ambas identidades en el llavero antes del último comando.

Los comandos directos de Dart requieren `lib/config/secrets.dart` y la configuración de Firebase. El asistente genera ambos. Para la tienda, usa el comando Dart con la ruta de tu perfil.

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

Opcional · APNs · `--apns-profile /path/to/DeveloperID.provisionprofile`

**PKG · Mac App Store · Keychain** · `im.navo.app` · APNs `production`

```sh
dart buildscripts/setup.dart macos --arch=arm64 --app-store-profile /path/to/MacAppStore.provisionprofile
```

### Windows · EXE / ZIP

El instalador incluye el entorno de ejecución de VC++. La versión ZIP portátil puede requerir instalarlo por separado. [VC++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)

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

Selecciona la rama release y la plataforma. Descarga los paquetes desde Artifacts al finalizar la ejecución.

| `platform` | Resultado |
| --- | --- |
| `android` | APK × 2 + AAB |
| `ios` | IPA + dSYM ZIP |
| `macos` | DMG + SHA-256 |
| `macos-store` | PKG |
| `apple-store` | IPA + dSYM ZIP + PKG |
| `windows` | EXE |
| `all` | Android + iOS + macOS DMG + Windows |

**`upload_to_app_store_connect`**

La subida está desactivada por defecto. Actívala para enviar el IPA o PKG a App Store Connect. Con `all` también se genera el PKG. Selecciona la compilación y envíala a revisión en App Store Connect.

- [App Store Connect](https://appstoreconnect.apple.com/) · IPA / PKG · [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
- `require_windows_signing=true` → Authenticode
- [Windows release packages](https://github.com/NavoMessenger/Navo-Client/actions/workflows/windows-store.yml) → `release` → `direct` (EXE) / `store` (MSIX) / `both`

## Credenciales

Codifica los archivos en Base64 en una sola línea. Crea los entornos y limita su uso a la rama release. Los dos últimos comandos escriben en GitHub. Sustituye OWNER/REPO por tu repositorio.

```sh
gh auth status
python3 scripts/release/credentials.py sync --platform android --repo OWNER/REPO
python3 scripts/release/credentials.py client-env --repo OWNER/REPO
```

Configura manualmente los secretos de Mac App Store y de subida. El asistente solo sincroniza los valores admitidos y conserva la clave `NAVO_NVIDIA_API_KEY` en tu equipo.

| GitHub Actions | Uso | Secrets |
| --- | --- | --- |
| Repository | Telegram | `TELEGRAM_API_ID`, `TELEGRAM_API_HASH` |
| Repository | Opcional · `.env` | `NAVO_CLIENT_ENV_B64` |
| Repository | Android · Firebase | `FIREBASE_ANDROID_GOOGLE_SERVICES_JSON_B64` |
| Repository | Android · JKS | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (Opcional) |
| `release-ios`, `release-macos` | GoogleService-Info.plist | `FIREBASE_CONFIG_B64` |
| `release-ios` | Apple Distribution · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `IOS_PROVISIONING_PROFILE_B64` |
| `release-macos` | Developer ID Application · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `MACOS_APNS_PROFILE_B64` (Opcional) |
| `release-macos` | notarytool · P8 | `APPLE_NOTARY_KEY_B64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER` |
| `release-macos` | Apple Distribution · P12 | `MACOS_STORE_APP_CERTIFICATE_B64`, `MACOS_STORE_APP_CERTIFICATE_PASSWORD`, `MACOS_STORE_PROFILE_B64` |
| `release-macos` | Mac Installer Distribution · P12 | `MACOS_STORE_INSTALLER_CERTIFICATE_B64`, `MACOS_STORE_INSTALLER_CERTIFICATE_PASSWORD` |
| `release-ios`, `release-macos` | App Store Connect · P8 | `APP_STORE_CONNECT_KEY_B64`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID` |
| `release-windows` | Opcional · Authenticode PFX | `WINDOWS_CERTIFICATE_B64`, `WINDOWS_CERTIFICATE_PASSWORD` |
| Repository | Opcional · Sentry | `SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL` (Opcional) |

[`credentials.py`](../scripts/release/credentials.py) · [`.env.example`](../.env.example) · [`release-packages.yml`](../.github/workflows/release-packages.yml) · [`windows-store.yml`](../.github/workflows/windows-store.yml)

**Settings → Secrets and variables → Actions → Variables** · Android · `ANDROID_RELEASE_CERT_SHA256` (SHA-256)

## Comprobación y solución de problemas

Ejecuta cada ejemplo por separado. La protección local cubre todos los paquetes de la misma plataforma durante la misma hora.

**UTC · `YYMMDDHH`** · 2026-12-11 09:37 UTC → `26121109`

El número de compilación cambia cada hora UTC. Para aumentarlo, espera a la siguiente hora. Usa `--overwrite` solo para reemplazar archivos locales.

Si falta una biblioteca, recompila sin `--skip-native`. Si falla la firma, comprueba el certificado, la clave privada, el equipo y el perfil. Estas pruebas verifican la CLI sin generar paquetes.

```sh
dart buildscripts/test/build_runtime_test.dart
dart buildscripts/test/dart_defines_test.dart
dart analyze buildscripts
```

| Uso | CLI |
| --- | --- |
| Android · TDLib + ntgcalls | `dart buildscripts/setup.dart android --out=native --arch=arm64` |
| TDLib · Android / iOS / macOS | `NAVO_REBUILD_TDLIB=1` |
| iOS · WebRTC | `--webrtc-from-source` |
| macOS · ntgcalls | `--skip-native --reuse-ntgcalls` |
| UTC | `--build-number=26121109` |

[Compilación nativa avanzada (EN)](BUILD.md#native-reference) · [TDLib](TDLIB_DIAGNOSTICS.md) · [GitHub](PUBLIC_BUILD.md)
