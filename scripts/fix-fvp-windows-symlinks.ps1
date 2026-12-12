# Validate the vendored bridge before building the Windows player.
# Upstream files do not contain all of Navo's playback and readback changes.
param(
  [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
)

$ErrorActionPreference = "Stop"
$Source = Join-Path $RepoRoot "packages\fvp\lib\src"
$Required = @{
  "callbacks.cpp" = "MdkPrepareWithBoost"
  "callbacks.h" = "MdkCallbacksRegisterPort"
  "dart_api_types.h" = "Dart_CObject"
  "frame_copy_pixels.h" = "copyPremultipliedBgra"
  "frame_readback_buffer.h" = "FrameReadbackBuffer"
  "prepare_callback_policy.h" = "applyPrepareBoost"
}

foreach ($Entry in $Required.GetEnumerator()) {
  $Path = Join-Path $Source $Entry.Key
  if (!(Test-Path -LiteralPath $Path -PathType Leaf) -or
      !(Select-String -LiteralPath $Path -Pattern $Entry.Value -SimpleMatch -Quiet)) {
    throw "Invalid vendored FVP source: $Path. Restore the file from this checkout."
  }
}
