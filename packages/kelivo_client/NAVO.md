# Kelivo in Navo

Navo incorporates source from [Chevey339/kelivo](https://github.com/Chevey339/kelivo/tree/2c9c19d3092f4b0cc5fd3f13006a44529a4a32c4), version 1.3.10+95, commit `2c9c19d3092f4b0cc5fd3f13006a44529a4a32c4`, dated 2026-12-26. Copyright remains with the upstream contributors. The upstream [GNU Affero General Public License v3](LICENSE) is included verbatim.

## Modifications by Navo on 2026-12-28

* The iOS AI composer reads pasted text through Navo's asynchronous clipboard bridge and keeps selection during the permission dialog. Media fallback is scoped to the original draft.

* The [ChatGPT plan interface](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) excludes image generation. Navo offers an explicit handoff to ChatGPT Images, including for failed chat batches. No credentials, prompts, or files are forwarded. Other image providers keep their existing adapters.

* The host tracks daily use without imposing a local request cap. Conversation titles use the selected model by default with local fallback and offline repair of untitled history.

* The embedded interface uses the host theme, locale and product name. The six shared settings groups omit standalone application controls, proxy editors, upstream promotions and website links. Dependency notices are available from Navo's About page.
* New snapshot and export filenames use Navo prefixes. Restore and cleanup accept legacy names. Previously configured providers and assistant grants retain their stored identifiers. Legacy package, command, backup format and URI identifiers are interoperability details.

## Modifications by Navo on 2026-12-27

* Selective updates from [Kelivo 00870b9](https://github.com/Chevey339/kelivo/tree/00870b93dde052669014bdf04f4b2b49b9075ff2) include `core/models/model_spec.dart` and `core/models/provider_usage.dart`. Adapted the per-model Kimi protocol selection, quota detection and usage refresh to the host account lifecycle. Older stored Kimi protocol overrides remain readable.

* The Flutter application is an embedded package. Navo owns the app, account selection, main window, navigator and application lifecycle. Imports retain the upstream package name `Kelivo`. The host maps bundled resource URLs into Flutter's package asset namespace.
* The Navo entry point mounts a nested navigator. It binds the database and network lifecycle to the current account. Restoration restarts the account pane. Application updates and process termination stay under host control.
* Shared keys, fallback key payloads, shared search authorization and upstream OAuth application identifiers were removed. Account-scoped credentials belong to the host. Portable backups omit private service configurations. Personal model references resolve at dispatch.
* The host keeps control of Telegram data. No Telegram client, chat model or return address is passed to Kelivo. A composer can request a plain text result.
* The host does not register an unrestricted shell. External workspace traversal is restricted. Desktop keyboard bindings and proxy configuration belong to the active client. Scheduled notifications on iOS use generic text.
* Selected native integrations were adapted under `android/app/src/main/kotlin/im/navo/app/`, `ios/Runner/AiTools/`, `ios/IncomingShare/` and `ios/AiShare/`. Xcode embeds the iOS share and activity extensions. `ios/build_ai_extensions.rb` verifies the signed result. The share extension streams files to an App Group. Only the host can drain the legacy keychain inbox. The signed iOS app includes HealthKit and WeatherKit. Each health summary requires explicit approval. Android accessibility control is not included.
* The upstream iSH bridge and Alpine preparation sources under `ios/Runner/Workspace` and `ios/sandbox` are adapted for account ownership, cancellation, scoped mounts and Navo builds. See `ios/sandbox/NOTICE`. A different owner cannot reuse a booted kernel. The Android terminal uses a separate, signature-checked companion UID with no Internet permission. See `android/linux-companion/NOTICE` for the upstream binary and JNI sources.
* ChatGPT plan sign-in uses dynamic client registration for local open-source clients and the public Responses endpoint. Grok uses the public device client from the pinned Kelivo revision with Navo attribution and an optional dedicated ID override. The private Kelivo experiment enables Kimi device grants and Claude PKCE via `NAVO_KELIVO_PERSONAL_LOGIN`. Both identify Navo on requests. A provider may reject authorization or inference. Leave the experiment off in public releases. See the provider restrictions in `docs/kelivo-integration.md`. No upstream client secrets or tokens are bundled.
* Mobile reminders are prepared during an active session. Android receivers store only occurrence IDs, time and generic reminder text. Navo owns the desktop system shortcut and the Windows AppContainer launcher.
* Mac commands and local MCP servers require an available sandbox and an account-owned workspace. The host never supplies a general desktop command fallback. The Navo integration adds model onboarding, quota controls, shortcuts and client lifecycle checks. The test adapters use real SQLite setup outside the simulated widget clock.
* The manifest, native hook, vendored libraries, rendering dependencies and test selection were adjusted for the host SDK. The source inventory and verification notes are in [the host integration report](../../docs/kelivo-integration.md).

## Bundled components

The upstream snapshot includes its own markstream package, workspace native code, skill content, model catalog and visual assets. The bundled versions of [downsize](dependencies/downsize/LICENSE), [mcp_client](dependencies/mcp_client/LICENSE), [re_editor](dependencies/re_editor/LICENSE), [terminal_view](dependencies/terminal_view/LICENSE) and [tray_manager](dependencies/tray_manager/packages/tray_manager/LICENSE) retain their license files. Keep upstream attributions in source and assets. Check the complete asset and SDK inventory before distribution.

To update, compare against the pinned tree. Review new endpoints, authentication defaults, generated resources and platform plugins before bringing in upstream changes. Re-run the host test suite and the local backup round trip. Never copy an upstream service credential or a production identity into this package.
