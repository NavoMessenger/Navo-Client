# Build PulseAudio webrtc-audio-processing (AEC3) for Windows MSVC.
#
# Prerequisites (on Windows):
#   - Visual Studio 2022/2026 with C++ workload
#   - meson + ninja: pip install meson ninja
#   - git
#
# Usage (PowerShell, from repo root; cl.exe auto-loaded via VsDevCmd if needed):
#   powershell -ExecutionPolicy Bypass -File .\scripts\build-webrtc-apm-windows.ps1
#
param(
  [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path,
  # MSVC CRT must match Flutter: release/profile=/MD, debug=/MDd.
  # Default release — use -BuildType debug only for flutter run (Debug).
  [ValidateSet("release", "debug")]
  [string]$BuildType = "release"
)

$ErrorActionPreference = "Stop"
$Src = if ($env:WEBRTC_APM_SRC) { $env:WEBRTC_APM_SRC } else { Join-Path $RepoRoot ".tdlib-build\webrtc-audio-processing" }
$Build = Join-Path $Src "build-windows"
$Dest = Join-Path $RepoRoot "windows\runner\webrtc-apm"

function Import-VsDevEnvironment {
  if (Get-Command cl -ErrorAction SilentlyContinue) { return $true }

  $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
  if (-not (Test-Path $vswhere)) { return $false }

  $vs = & $vswhere -latest -products * `
    -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
    -property installationPath 2>$null
  if (-not $vs) {
    $vs = & $vswhere -latest -products * -property installationPath 2>$null
  }
  if (-not $vs) { return $false }

  $devCmd = Join-Path $vs.Trim() "Common7\Tools\VsDevCmd.bat"
  if (-not (Test-Path $devCmd)) { return $false }

  Write-Host "Loading VS env: $devCmd"
  $bat = Join-Path $env:TEMP ("navo-vsdev-" + [guid]::NewGuid().ToString("n") + ".bat")
  @"
@echo off
call "$devCmd" -arch=amd64 -host_arch=amd64 >nul
set
"@ | Set-Content -Encoding ASCII $bat
  try {
    cmd /c "`"$bat`"" | ForEach-Object {
      if ($_ -match '^([^=]+)=(.*)$') {
        Set-Item -Path "Env:$($Matches[1])" -Value $Matches[2]
      }
    }
  } finally {
    Remove-Item $bat -Force -ErrorAction SilentlyContinue
  }
  return [bool](Get-Command cl -ErrorAction SilentlyContinue)
}

if (-not (Get-Command meson -ErrorAction SilentlyContinue)) {
  Write-Error "meson not found. Install: pip install meson ninja"
}
if (-not (Get-Command ninja -ErrorAction SilentlyContinue)) {
  Write-Error "ninja not found. Install: pip install meson ninja"
}
if (-not (Import-VsDevEnvironment)) {
  Write-Error "cl.exe not found. Install VS C++ workload, or open 'x64 Native Tools Command Prompt for VS'."
}

if (-not (Test-Path (Join-Path $Src ".git"))) {
  New-Item -ItemType Directory -Force -Path (Split-Path $Src) | Out-Null
  git clone --depth 1 https://gitlab.freedesktop.org/pulseaudio/webrtc-audio-processing.git $Src
}

$mesonBuildType = if ($BuildType -eq "debug") { "debug" } else { "release" }
Write-Host "meson setup -> $Build (prefix=$Dest, buildtype=$mesonBuildType)"
& meson setup $Build $Src `
  ("-Dprefix=" + $Dest) `
  "-Ddefault_library=static" `
  "-Dcpp_std=c++20" `
  ("--buildtype=" + $mesonBuildType) `
  --wipe
if ($LASTEXITCODE -ne 0) { throw "meson setup failed ($LASTEXITCODE)" }

# MSVC/meson may emit either .a (ninja target name) or .lib.
$TargetA = "webrtc/modules/audio_processing/libwebrtc-audio-processing-2.a"
Write-Host "ninja -C $Build $TargetA (+ abseil)"
& ninja -C $Build $TargetA
if ($LASTEXITCODE -ne 0) { throw "ninja failed ($LASTEXITCODE)" }

# Abseil is a meson subproject; APM static lib does not absorb it — build + ship libs.
$AbseilBuild = Get-ChildItem (Join-Path $Build "subprojects") -Directory -Filter "abseil-cpp-*" |
  Select-Object -First 1
if (-not $AbseilBuild) {
  throw "abseil-cpp subproject build dir not found under $Build\subprojects"
}
$AbseilLibs = @(
  "libabsl_base.a",
  "libabsl_flags.a",
  "libabsl_container.a",
  "libabsl_debugging.a",
  "libabsl_strings.a",
  "libabsl_crc.a",
  "libabsl_numeric.a",
  "libabsl_profiling.a",
  "libabsl_hash.a",
  "libabsl_synchronization.a",
  "libabsl_time.a",
  "libabsl_types.a"
)
$AbseilTargets = $AbseilLibs | ForEach-Object {
  "subprojects/$($AbseilBuild.Name)/$_"
}
& ninja -C $Build @AbseilTargets
if ($LASTEXITCODE -ne 0) { throw "ninja abseil failed ($LASTEXITCODE)" }

$builtLib = $null
foreach ($cand in @(
    (Join-Path $Build "webrtc\modules\audio_processing\libwebrtc-audio-processing-2.a"),
    (Join-Path $Build "webrtc\modules\audio_processing\libwebrtc-audio-processing-2.lib"),
    (Join-Path $Build "webrtc\modules\audio_processing\webrtc-audio-processing-2.lib")
  )) {
  if (Test-Path $cand) { $builtLib = $cand; break }
}
if (-not $builtLib) {
  throw "Built library not found under $Build\webrtc\modules\audio_processing\"
}

$AbseilSrc = Get-ChildItem (Join-Path $Src "subprojects") -Directory -Filter "abseil-cpp-*" |
  Select-Object -First 1
if (-not $AbseilSrc) {
  throw "abseil-cpp sources not found under $Src\subprojects"
}

New-Item -ItemType Directory -Force -Path (Join-Path $Dest "lib") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Dest "include\webrtc-audio-processing-2") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $Dest "include") | Out-Null

Copy-Item $builtLib (Join-Path $Dest "lib\webrtc-audio-processing-2.lib") -Force
foreach ($name in $AbseilLibs) {
  $srcLib = Join-Path $AbseilBuild.FullName $name
  if (-not (Test-Path $srcLib)) {
    throw "Missing abseil lib: $srcLib"
  }
  # MSVC links .lib; meson emits .a with the same COFF archive format.
  $destName = ($name -replace '^lib', '' -replace '\.a$', '.lib')
  Copy-Item $srcLib (Join-Path $Dest "lib\$destName") -Force
}

robocopy (Join-Path $Src "webrtc") (Join-Path $Dest "include\webrtc-audio-processing-2\webrtc") /MIR /NFL /NDL /NJH /NJS /nc /ns /np | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy webrtc headers failed ($LASTEXITCODE)" }
robocopy (Join-Path $AbseilSrc.FullName "absl") (Join-Path $Dest "include\absl") /MIR /NFL /NDL /NJH /NJS /nc /ns /np | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy absl headers failed ($LASTEXITCODE)" }

Write-Host "Installed WebRTC APM -> $Dest"
Write-Host "  lib: $(Join-Path $Dest 'lib\webrtc-audio-processing-2.lib') (+ absl_*.lib)"
Write-Host "Re-run: flutter build windows / flutter run -d windows"
