# Panduan membangun Navo Messenger

[English](BUILD.md) · [简体中文](BUILD.zh-CN.md) · [Русский](BUILD.ru.md) · [Español](BUILD.es.md) · [Português](BUILD.pt-BR.md) · [العربية](BUILD.ar.md) · [فارسی](BUILD.fa.md) · [Türkçe](BUILD.tr.md) · **Bahasa Indonesia** · [日本語](BUILD.ja.md)

[← Navo Messenger](../README.id.md) · [GitHub Actions](#github-actions) · [Telegram API](https://my.telegram.org/apps) · [TDLib](https://core.telegram.org/tdlib)

## Build lokal

Jalankan perintah dari direktori utama repositori. Pasang Git, Python 3, dan alat untuk platform tujuan. Build pertama mengunduh dependensi native. Paket disimpan di `dist/`.

| Platform | Sistem dan alat |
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

Pilih satu platform. Contoh Android menghasilkan satu APK. Untuk rilis, masukkan kredensial API Telegram, berkas Firebase, dan data penandatanganan saat diminta. Di Windows, gunakan python sebagai pengganti python3 bila perlu.

```sh
python3 scripts/release/credentials.py init --platform android
python3 scripts/release/credentials.py run android -- --arch=arm64
```

Nilai dalam `.env` dapat diekstrak dari aplikasi. Simpan kunci penandatanganan dan kata sandi di `.env.release` yang diabaikan Git. Variabel lingkungan diprioritaskan.

| Platform | Firebase |
| --- | --- |
| Android | `android/app/google-services.json` |
| iOS | `ios/Runner/GoogleService-Info.plist` |
| macOS | `macos/Runner/GoogleService-Info.plist` |

## Paket per platform

### Android · APK / AAB

Gunakan APK untuk pemasangan dan AAB untuk Google Play. Tanpa keystore rilis, APK lokal dapat ditandatangani dengan kunci debug.

```sh
python3 scripts/release/credentials.py run android -- --aab
```

| CLI | Hasil |
| --- | --- |
| `--arch=arm64` | arm64-v8a APK |
| `--arch=arm` | armeabi-v7a APK |
| `--aab` | arm64-v8a APK + armeabi-v7a APK + AAB |
| `--aab-only` | AAB (arm64-v8a + armeabi-v7a) |

### iOS · IPA

Gunakan Apple Distribution dan profil App Store dengan notifikasi push produksi. Simpan dSYM dari arsip yang sama.

```sh
python3 scripts/release/credentials.py init --platform ios
python3 scripts/release/credentials.py run ios
```

### macOS · DMG / PKG

Pilih jalur distribusi. DMG untuk situs web memerlukan Developer ID Application dan notarisasi Apple. PKG memerlukan Apple Distribution, Mac Installer Distribution, dan profil toko yang sesuai. Pasang kedua identitas di Keychain sebelum menjalankan perintah terakhir.

Perintah Dart langsung memerlukan `lib/config/secrets.dart` dan konfigurasi Firebase. Skrip kredensial membuat keduanya. Untuk toko, gunakan perintah Dart dengan jalur profil Anda.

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

Opsional · APNs · `--apns-profile /path/to/DeveloperID.provisionprofile`

**PKG · Mac App Store · Keychain** · `im.navo.app` · APNs `production`

```sh
dart buildscripts/setup.dart macos --arch=arm64 --app-store-profile /path/to/MacAppStore.provisionprofile
```

### Windows · EXE / ZIP

Pemasang menyertakan runtime VC++. Pengguna ZIP portabel mungkin harus memasangnya secara terpisah. [VC++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)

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

Pilih cabang release dan platform. Unduh hasil dari bagian Artifacts pada halaman eksekusi.

| `platform` | Hasil |
| --- | --- |
| `android` | APK × 2 + AAB |
| `ios` | IPA + dSYM ZIP |
| `macos` | DMG + SHA-256 |
| `macos-store` | PKG |
| `apple-store` | IPA + dSYM ZIP + PKG |
| `windows` | EXE |
| `all` | Android + iOS + macOS DMG + Windows |

**`upload_to_app_store_connect`**

Pengunggahan dinonaktifkan secara bawaan. Aktifkan untuk mengirim IPA atau PKG ke App Store Connect. Dengan `all`, PKG juga dibuat. Pilih build dan ajukan peninjauan secara manual di App Store Connect.

- [App Store Connect](https://appstoreconnect.apple.com/) · IPA / PKG · [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
- `require_windows_signing=true` → Authenticode
- [Windows release packages](https://github.com/NavoMessenger/Navo-Client/actions/workflows/windows-store.yml) → `release` → `direct` (EXE) / `store` (MSIX) / `both`

## Kredensial

Enkode setiap berkas dalam satu baris Base64. Buat lingkungan dan batasi akses ke cabang release. Dua perintah terakhir menulis ke GitHub. Ganti OWNER/REPO dengan repositori Anda.

```sh
gh auth status
python3 scripts/release/credentials.py sync --platform android --repo OWNER/REPO
python3 scripts/release/credentials.py client-env --repo OWNER/REPO
```

Atur rahasia Mac App Store dan pengunggahan secara manual. Skrip hanya menyinkronkan pengaturan yang diizinkan dan menyimpan kunci `NAVO_NVIDIA_API_KEY` secara lokal.

| GitHub Actions | Kegunaan | Secrets |
| --- | --- | --- |
| Repository | Telegram | `TELEGRAM_API_ID`, `TELEGRAM_API_HASH` |
| Repository | Opsional · `.env` | `NAVO_CLIENT_ENV_B64` |
| Repository | Android · Firebase | `FIREBASE_ANDROID_GOOGLE_SERVICES_JSON_B64` |
| Repository | Android · JKS | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` (Opsional) |
| `release-ios`, `release-macos` | GoogleService-Info.plist | `FIREBASE_CONFIG_B64` |
| `release-ios` | Apple Distribution · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `IOS_PROVISIONING_PROFILE_B64` |
| `release-macos` | Developer ID Application · P12 | `APPLE_CERTIFICATE_B64`, `APPLE_CERTIFICATE_PASSWORD`, `MACOS_APNS_PROFILE_B64` (Opsional) |
| `release-macos` | notarytool · P8 | `APPLE_NOTARY_KEY_B64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER` |
| `release-macos` | Apple Distribution · P12 | `MACOS_STORE_APP_CERTIFICATE_B64`, `MACOS_STORE_APP_CERTIFICATE_PASSWORD`, `MACOS_STORE_PROFILE_B64` |
| `release-macos` | Mac Installer Distribution · P12 | `MACOS_STORE_INSTALLER_CERTIFICATE_B64`, `MACOS_STORE_INSTALLER_CERTIFICATE_PASSWORD` |
| `release-ios`, `release-macos` | App Store Connect · P8 | `APP_STORE_CONNECT_KEY_B64`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID` |
| `release-windows` | Opsional · Authenticode PFX | `WINDOWS_CERTIFICATE_B64`, `WINDOWS_CERTIFICATE_PASSWORD` |
| Repository | Opsional · Sentry | `SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL` (Opsional) |

[`credentials.py`](../scripts/release/credentials.py) · [`.env.example`](../.env.example) · [`release-packages.yml`](../.github/workflows/release-packages.yml) · [`windows-store.yml`](../.github/workflows/windows-store.yml)

**Settings → Secrets and variables → Actions → Variables** · Android · `ANDROID_RELEASE_CERT_SHA256` (SHA-256)

## Pemeriksaan dan pemecahan masalah

Jalankan contoh secara terpisah. Perlindungan berkas lokal berlaku untuk semua paket pada platform dan jam yang sama.

**UTC · `YYMMDDHH`** · 2026-12-11 09:37 UTC → `26121109`

Nomor build berubah tiap jam UTC. Tunggu jam berikutnya untuk nomor lebih tinggi. Gunakan `--overwrite` hanya untuk mengganti hasil lokal.

Jika pustaka hilang, ulangi build tanpa `--skip-native`. Jika tanda tangan gagal, periksa sertifikat, kunci privat, tim, dan profil. Perintah berikut menguji CLI tanpa membuat paket.

```sh
dart buildscripts/test/build_runtime_test.dart
dart buildscripts/test/dart_defines_test.dart
dart analyze buildscripts
```

| Kegunaan | CLI |
| --- | --- |
| Android · TDLib + ntgcalls | `dart buildscripts/setup.dart android --out=native --arch=arm64` |
| TDLib · Android / iOS / macOS | `NAVO_REBUILD_TDLIB=1` |
| iOS · WebRTC | `--webrtc-from-source` |
| macOS · ntgcalls | `--skip-native --reuse-ntgcalls` |
| UTC | `--build-number=26121109` |

[Build native lanjutan (EN)](BUILD.md#native-reference) · [TDLib](TDLIB_DIAGNOSTICS.md) · [GitHub](PUBLIC_BUILD.md)
