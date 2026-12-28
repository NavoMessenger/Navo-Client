# Como compilar o Navo Messenger

[English](BUILD.md) · [简体中文](BUILD.zh-CN.md) · [Русский](BUILD.ru.md) · [Español](BUILD.es.md) · **Português** · [العربية](BUILD.ar.md) · [فارسی](BUILD.fa.md) · [Türkçe](BUILD.tr.md) · [Bahasa Indonesia](BUILD.id.md) · [日本語](BUILD.ja.md)

[← Navo Messenger](../README.pt-BR.md) · [GitHub Actions](#github-actions) · [Telegram API](https://my.telegram.org/apps) · [TDLib](https://core.telegram.org/tdlib)

## Compilação local

Execute os comandos na raiz do repositório. Instale Git, Python 3 e as ferramentas da plataforma. A primeira compilação baixa as dependências nativas. Os pacotes ficam em `dist/`.

| Plataforma | Sistema e ferramentas |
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

Escolha uma plataforma. O exemplo do Android gera um APK. Para distribuir, informe suas credenciais da API do Telegram, o arquivo do Firebase e os dados de assinatura. No Windows, use python no lugar de python3 se necessário.

```sh
python3 scripts/release/credentials.py init --platform android
python3 scripts/release/credentials.py run android -- --arch=arm64
```

É possível extrair os valores de `.env` do aplicativo. Guarde chaves de assinatura e senhas em `.env.release`, ignorado pelo Git. As variáveis do ambiente têm prioridade.

| Plataforma | Firebase |
| --- | --- |
| Android | `android/app/google-services.json` |
| iOS | `ios/Runner/GoogleService-Info.plist` |
| macOS | `macos/Runner/GoogleService-Info.plist` |

## Pacotes por plataforma

### Android · APK / AAB

Use o APK para instalar e o AAB para o Google Play. Sem o keystore de distribuição, o APK local pode usar a chave de depuração.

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

Use Apple Distribution e um perfil da App Store com notificações push de produção. Guarde os dSYM do mesmo arquivo de compilação.

```sh
python3 scripts/release/credentials.py init --platform ios
python3 scripts/release/credentials.py run ios
```

### macOS · DMG / PKG

Escolha um canal. O DMG para o site exige Developer ID Application e notarização. O PKG exige Apple Distribution, Mac Installer Distribution e o perfil da loja correspondente. Instale as duas identidades no Acesso às Chaves antes do último comando.

Os comandos diretos do Dart exigem `lib/config/secrets.dart` e a configuração do Firebase. O assistente gera ambos. Para a loja, use o comando Dart com o caminho do seu perfil.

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

O instalador inclui o runtime do VC++. A versão portátil em ZIP pode exigir a instalação separada desse componente. [VC++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)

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

Escolha a branch release e a plataforma. Baixe os pacotes em Artifacts na página da execução concluída.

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

O envio vem desativado. Ative-o para enviar o IPA ou PKG ao App Store Connect. Com `all`, o fluxo também gera o PKG. Escolha a compilação e envie para análise no App Store Connect.

- [App Store Connect](https://appstoreconnect.apple.com/) · IPA / PKG · [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
- `require_windows_signing=true` → Authenticode
- [Windows release packages](https://github.com/NavoMessenger/Navo-Client/actions/workflows/windows-store.yml) → `release` → `direct` (EXE) / `store` (MSIX) / `both`

## Credenciais

Codifique cada arquivo em Base64 em uma única linha. Crie os ambientes e restrinja o acesso à branch release. Os dois últimos comandos gravam dados no GitHub. Substitua OWNER/REPO pelo seu repositório.

```sh
gh auth status
python3 scripts/release/credentials.py sync --platform android --repo OWNER/REPO
python3 scripts/release/credentials.py client-env --repo OWNER/REPO
```

Configure manualmente os segredos da Mac App Store e do envio. O script sincroniza apenas as configurações permitidas e mantém a chave `NAVO_NVIDIA_API_KEY` na máquina local.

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

## Verificação e solução de problemas

Use cada exemplo separadamente. A proteção local vale para todos os pacotes da mesma plataforma na mesma hora.

**UTC · `YYMMDDHH`** · 2026-12-11 09:37 UTC → `26121109`

A numeração muda a cada hora UTC. Para aumentá-la, aguarde a próxima hora. Use `--overwrite` apenas para substituir arquivos locais.

Se faltar uma biblioteca, recompile sem `--skip-native`. Se a assinatura falhar, confira o certificado, a chave privada, a equipe e o perfil. Estes comandos testam a CLI sem gerar pacotes.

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

[Compilação nativa avançada (EN)](BUILD.md#native-reference) · [TDLib](TDLIB_DIAGNOSTICS.md) · [GitHub](PUBLIC_BUILD.md)
