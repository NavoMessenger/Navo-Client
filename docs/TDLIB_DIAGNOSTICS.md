# TDLib native diagnostics and symbol retention

This project intentionally remains on **TDLib 1.8.65**, commit
`a8f21f5230172634becc1739050ef23ecd6ea291`, while native mutex and invalid-free
failures are investigated. Do not upgrade TDLib as a diagnostic shortcut. First
symbolicate against the exact binary, reproduce under ASan/TSan, and determine
whether the fault is in an Navo patch or upstream TDLib.

The source pin and production patch order live in
[`third_party/tdlib-patches/production-manifest.txt`](../third_party/tdlib-patches/production-manifest.txt).
All patch files used by release builders are tracked. The diagnostics script
fails its audit if Android, iOS, macOS, or Windows builders diverge from that
manifest.

## Fast, read-only audit

```bash
scripts/tdlib-diagnostics.sh audit
scripts/tdlib-diagnostics.sh dry-run relwithdebinfo
scripts/tdlib-diagnostics.sh dry-run asan
scripts/tdlib-diagnostics.sh dry-run tsan
```

`audit` reports only build metadata: commit pins, patch hashes, native binary
hashes, provenance, and Mach-O UUIDs when available. Production iOS/macOS
builders generate content-addressed provenance files beside their artifacts.
The audit rejects a binary whose hash, commit, patch fingerprint, or platform
does not match, and rejects undeclared `x_navo_encrypted_push_*` capability.
It also reports whether the installed macOS app matches the workspace UUID.
Set `NAVO_INSTALLED_IOS_APP` to an extracted device app bundle to perform the
same read-only iOS check. It does not inspect or collect TDLib
databases, messages, account identifiers, paths, media, runtime logs, or crash
reports. It performs no network requests and writes nothing.

## Reproducible macOS diagnostic builds

Install `cmake`, `gperf`, and Homebrew `openssl@3`, then build one variant at a
time:

```bash
# Optimized enough to reproduce timing, with complete symbols and frame pointers.
scripts/tdlib-diagnostics.sh build relwithdebinfo

# Heap overflows, use-after-free, double-free, and leaks.
scripts/tdlib-diagnostics.sh build asan

# Mutex misuse and data races. Never combine TSan and ASan in one binary.
scripts/tdlib-diagnostics.sh build tsan
```

The script uses a dedicated `.tdlib-diagnostics/` checkout and never resets or
cleans the production `.tdlib-build/td` tree. Every variant uses
`RelWithDebInfo`, disables LTO, retains frame pointers, and remaps source/build
paths in DWARF to `/src/tdlib` and `/build/tdlib`. This prevents local user and
workspace paths from entering an uploaded symbol file. Archiving also scans the
binary and dSYM for the current home, repository, and diagnostics paths and
fails closed if any remains.

Sanitizer builds are investigation artifacts, not release binaries. Exercise
the same account-independent scenario that triggered the crash, stop at the
first sanitizer report, and retain the exact app commit and tdjson archive.
ASan and TSan substantially change timing and memory usage, so a clean run is
evidence against a specific reproduction—not proof that the defect is absent.

## Archive exact symbols

After a build:

```bash
scripts/tdlib-diagnostics.sh archive relwithdebinfo
# or: archive asan / archive tsan
```

The local archive contains only:

- the deployable `tdjson` binary used for UUID matching;
- its generated dSYM;
- SHA-256 checksums;
- an allowlisted manifest with TDLib/app commits, dirty boolean, build type,
  sanitizer, architecture, UUIDs, tool versions, and patch hashes.

No upload happens automatically. The archive excludes runtime logs, `.crash`
files, core dumps, TDLib databases, downloaded media, URLs, runtime filenames,
private host paths, host/user names, and application content. Source locations
required for symbolication use only the synthetic `/src/tdlib` and
`/build/tdlib` prefixes;
no private host path is allowed. Keep symbol archives in access-controlled
storage and upload only the one whose UUID matches the failing image.

`archive` runs `dsymutil` first, then removes Mach-O debug-map entries from its
runtime binary copy. Those entries otherwise expose absolute object paths. The
operation preserves `LC_UUID`, and the script verifies the binary/dSYM UUIDs
again before completing. Use the archived `tdjson` copy in the diagnostic app;
do not substitute the raw unstripped CMake output and call it the exact runtime
artifact.

Verify a crash image UUID before symbolication:

```bash
dwarfdump --uuid /path/to/archive/tdjson
dwarfdump --uuid /path/to/archive/tdjson.dSYM
```

The UUIDs must be identical to the `tdjson` image UUID in the crash report.
Never use symbols from a later rebuild, even at the same commit: compiler and
linker changes can produce a different image.

## Investigation decision gate

1. Reproduce with the exact `RelWithDebInfo` binary and symbolicate every TDLib
   frame.
2. Reproduce under ASan for invalid allocation/free symptoms, or TSan for
   mutex/race symptoms. Do not run both sanitizers simultaneously.
3. If the first bad frame is in a file touched by a production patch, minimize
   and repair that patch in place, then rerun the same sanitizer scenario.
4. If the failing code is untouched upstream TDLib, identify an upstream commit
   that fixes that exact defect and backport only that commit after review.
5. Rebuild and archive again. Record the new binary UUID and patch fingerprint;
   do not overwrite the previous archive.

This process deliberately avoids changing Dart chat semantics, pagination,
folders, local unlimited pins, or any other product behavior.
