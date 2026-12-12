#!/usr/bin/env bash
# Read-only source checks. Never updates golden baselines or publishes artifacts.
set -euo pipefail
: "${NAVO_TEST_FONT:?Set the approved CJK font path; release must not skip visual tests}"
: "${NAVO_TEST_EMOJI_FONT:?Set the approved emoji font path}"
test -s "$NAVO_TEST_FONT"
test -s "$NAVO_TEST_EMOJI_FONT"
task_report_dir="${NAVO_PREFLIGHT_OUTPUT:-build/release-preflight}"
mkdir -p "$task_report_dir"
git rev-parse HEAD > "$task_report_dir/commit.txt"
git diff --binary HEAD | shasum -a 256 > "$task_report_dir/worktree-diff.sha256"
git status --short > "$task_report_dir/worktree-status.txt"
git ls-files --others --exclude-standard -z | while IFS= read -r -d '' task_source; do
  test ! -f "$task_source" || shasum -a 256 "$task_source"
done > "$task_report_dir/untracked-source.sha256"
shasum -a 256 "$NAVO_TEST_FONT" "$NAVO_TEST_EMOJI_FONT" > "$task_report_dir/fonts.sha256"
flutter --version > "$task_report_dir/flutter.txt"
git diff --check
flutter analyze --no-fatal-infos --no-fatal-warnings 2>&1 | tee "$task_report_dir/analyze.log"
flutter test --reporter expanded 2>&1 | tee "$task_report_dir/tests.log"
