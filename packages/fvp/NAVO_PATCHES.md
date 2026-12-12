# Navo maintained FVP fork

Upstream base: `wang-bin/fvp` tag `v0.38.1`
(`162d1cb1beb3537ed9912dcd8840945adaeb848c`).

This fork exists so the application's native player fixes are versioned and
reproducible.  Navo-specific changes are deliberately limited to:

- serialized CreateRT/ReleaseRT operations per player, with deterministic,
  awaitable and idempotent shutdown;
- safe teardown quarantine: a timed-out platform texture operation keeps its
  MDK handle alive until the real ownership acknowledgement arrives;
- create failures are surfaced through a synthetic player event instead of a
  throwing platform-create Future, so `video_player` can always dispose it;
- per-source texture limits (reserved FVP option headers) for small inline
  previews without lowering fullscreen quality;
- bounded native logging and texture allocations;
- Apple Metal command-buffer backpressure;
- Apple CocoaPods exports only the Objective-C plugin entry point to Swift;
  internal C++ callback/readback headers stay outside the umbrella module;
- Android Surface/TextureEntry ownership fixes;
- cancellable preparation and unique failed-player identifiers;
- prepare-callback metadata isolation: MDK stream metadata is read only after
  `MediaStatus.loaded`, never re-entrantly from `FrameReader::load`;
- prepare boost lifetime: only a zero-position load may write the native
  boost flag; nonzero seek completions can carry an expired stack pointer in
  MDK 0.38, so both explicit settings and synchronous replies leave it untouched;
- the existing Android GPU-profiler compatibility workaround; and
- deterministic MDK dependency download/checksum support.

Darwin builds use MDK `~> 0.38.0`, as declared by the upstream 0.38.1
podspec. Android defaults to the immutable official MDK `v0.38.0` archive
and verifies its published SHA-256 before extraction; custom mirrors can still
override both values. Keep this file and `pubspec.yaml` in sync when rebasing
the fork.
