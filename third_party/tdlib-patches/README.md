# Navo TDLib patches

Pinned TDLib commit: `03220f6b3043c6fd7785fbf0901d63f19ad19974` (TDLib 1.8.70, API layer 233).

The authoritative production order is
[`production-manifest.txt`](production-manifest.txt). Run
`scripts/tdlib-diagnostics.sh audit` to verify every platform builder still uses
that exact pin and patch set.

## `navo-session-backup.patch`

Adds the C exports used by Navo account session backup:

- `td_navo_export_session_string`
- `td_navo_import_session_string`
- `td_navo_last_error`

## `navo-join-by-request-guard-bot.patch`

Fixes `toggleSupergroupJoinByRequest` when `guard_bot_user_id` is `0`
(no guard bot). Upstream 1.8.65 always called `get_input_user(0)`, which
returns **"User not found"** and makes the admin-approval toggle fail on
every group. Matches the upstream master fix: only resolve the bot when a
non-zero id is provided.

## `navo-silence-album-iv-noise.patch`

Stops TDLib from `LOG(ERROR)`-spamming when an album Instant View includes
non-media blocks such as AI summary quotes (`pageBlockBlockQuote`, e.g.
"Cocoon AI Summary"). Those blocks are ignored while extracting album media;
empty albums still return `linkPreviewTypeUnsupported` without an ERROR line.

## `navo-force-server-older-history.patch`

Forces explicit "older history" `getChatHistory` requests (valid anchor, not
from the end, network-enabled) to be served from the server instead of the
local in-memory/database chain. The local chain can contain islands or holes
(previous-session windows, TTL/auto-delete, deleted messages) and paging over
them silently skips or stalls real messages; the server guarantees consecutive
pages, matching the negative-offset (newer direction) requests. All platform
build scripts apply this patch — a release/ad-hoc package that rebuilds
`tdjson` without it regresses older-history loading in chats with local holes.

## `navo-bot-ton-revenue.patch`

Adds the pinned fork's bot/channel TON revenue API surface. It is part of the
production patch manifest on every platform.

## `navo-proactive-email-login.patch`

Experimental patch retained for review but **not included in the production
manifest and not applied by release builders**. Diagnostics intentionally do
not apply it, so their source tree matches shipped TDLib.

All platform build scripts under `scripts/build-tdjson-*.sh` check out the
pinned commit and apply every patch in `production-manifest.txt` before
compiling `tdjson`.

Dart FFI (`lib/tdlib/td_bindings.dart`) prefers `td_navo_*` and keeps a
legacy `td_mithka_*` lookup fallback for older local libraries only.

Widget support requires layer 233. Android embeds the official widget-sandbox
submodule pinned at v0.6.5 (1cde0068daba8437f53eac0b61c395d29b8f89e3).
The guard-bot fix is now upstream; the builders accept its reverse check.
The TON revenue patch retains the existing request names while adapting to
the upstream Gram revenue result types. Rebuild native artifacts per platform
with the matching pinned source and patches before release.

## `navo-live-location-no-replay.patch`

TDLib reassigns temporary message IDs when replaying its outgoing queue after a
restart. An ID stored before shutdown cannot safely identify a pending live
location or its cancellation. Route only replayed live locations through the
normal failed-send path. A new location requires a fresh user action. Static
locations, other outgoing messages and already published live locations are
unchanged. Rebuild the four TDLib binaries before relying on this behavior.
