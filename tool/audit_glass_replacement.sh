#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAIL=0

check() {
  local label="$1"
  local pattern="$2"
  local matches
  matches="$(cd "$ROOT" && rg --pcre2 --glob '!test/**' -n "$pattern" lib -g '*.dart' \
    | grep -vE '^\s*[0-9]+:[0-9]+:\s*//|//' || true)"
  if [[ -n "$matches" ]]; then
    echo "FAIL: $label"
    echo "$matches"
    FAIL=1
  fi
}

check "legacy Frosted widget classes" \
  '\b(FrostedSurface|FrostedBar|FrostedFloatingBar|FrostedCard|FrostedPill)\b'
# ImageFiltered is allowed only in the two dedicated media/call backdrop
# implementations where it blurs an avatar or thumbnail, not the UI surface.
DIRECT_BLUR="$(cd "$ROOT" && rg --pcre2 --glob '!test/**' -n \
  '\b(BackdropFilter|ImageFiltered)\b|ImageFilter\.blur' lib -g '*.dart' \
  | grep -vE '^lib/(call/call_screen|components/media_loading_backdrop)\.dart:' \
  | grep -vE '^\s*[0-9]+:[0-9]+:\s*//|//' || true)"
if [[ -n "$DIRECT_BLUR" ]]; then
  echo "FAIL: direct backdrop blur"
  echo "$DIRECT_BLUR"
  FAIL=1
fi
check "Material popup menus" \
  '\bPopupMenuButton\b|\bPopupMenuItem\b|(?<![\w.])showMenu<'
check "modal routes bypassing the shared overlay shell" \
  '(?<![\w.])show(Dialog|CupertinoDialog|ModalBottomSheet)(<|\()'
check "custom glass controls" \
  '(?<!\.)\bGlassIconButton\(|(?<!\.)\bGlassDialogAction\('

# Raw glass color tokens are only allowed in theme/token/renderer files.
RAW="$(cd "$ROOT" && rg --pcre2 -n 'glassFill(?!Color)|\bglassFillThick\b|\bglassBorder(?!Color)\b' lib -g '*.dart' \
  | grep -v 'lib/theme/app_theme.dart' \
  | grep -v 'lib/theme/glass_surface_style.dart' \
  | grep -v 'lib/theme/glass_theme_bridge.dart' \
  | grep -vE '^lib/theme/(glass_visual_policy|conversation_appearance)\.dart:' \
  | grep -vE '^\s*[0-9]+:[0-9]+:\s*//|//' || true)"
if [[ -n "$RAW" ]]; then
  echo "FAIL: raw glass color tokens outside theme/renderer"
  echo "$RAW"
  FAIL=1
fi

# Interactive glass must share the same tint, contrast and input adapters.
CONTROLS="$(cd "$ROOT" && rg --pcre2 -n \
  '\bglass\.(GlassIconButton|GlassButton|GlassSlider|GlassSwitch|GlassSearchBar|GlassTextField|GlassSegmentedControl|GlassTabBar|GlassCheckbox|GlassRadio|GlassPageControl)(?:\.|\()' lib -g '*.dart' \
  | grep -v '^lib/components/navo_glass_components.dart:' \
  | grep -vE '//|^\s*[0-9]+:[0-9]+:\s*//' || true)"
if [[ -n "$CONTROLS" ]]; then
  echo "FAIL: interactive glass bypasses shared adapters"
  echo "$CONTROLS"
  FAIL=1
fi

# Page code may select semantic roles, never renderer recipes or quality tiers.
RECIPES="$(cd "$ROOT" && rg --pcre2 -n \
  'glass\.(LiquidGlassSettings|GlassThemeSettings)\(|quality:\s*glass\.GlassQuality\.' lib -g '*.dart' \
  | grep -vE '^lib/(theme/|components/)' \
  | grep -vE '//|^\s*[0-9]+:[0-9]+:\s*//' || true)"
if [[ -n "$RECIPES" ]]; then
  echo "FAIL: page-level glass material/quality override"
  echo "$RECIPES"
  FAIL=1
fi

if [[ "$FAIL" -ne 0 ]]; then
  echo "glass replacement audit failed"
  exit 1
fi

(cd "$ROOT" && python3 tool/audit_ui_system.py)
(cd "$ROOT" && dart run tool/audit_glass_bindings.dart)
echo "glass replacement audit passed"
