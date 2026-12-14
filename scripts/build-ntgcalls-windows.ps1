# Run from an x64 Visual Studio Developer PowerShell with CMake/Ninja/Git/Python.
$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$Src = Join-Path $RepoRoot ".tdlib-build\ntgcalls-windows-src"
$Build = Join-Path $RepoRoot ".tdlib-build\ntgcalls-windows-build"
$Dest = Join-Path $RepoRoot "windows\runner\ntgcalls"
function Run-Checked([string]$Command, [string[]]$Arguments) {
  & $Command @Arguments
  if ($LASTEXITCODE -ne 0) { throw "$Command failed ($LASTEXITCODE)" }
}
foreach ($Command in @("cmake", "ninja", "git", "cl", "python")) {
  if (-not (Get-Command $Command -ErrorAction SilentlyContinue)) {
    throw "$Command missing; use an x64 Visual Studio Developer PowerShell with CMake, Ninja and Python"
  }
}
if (-not (Test-Path (Join-Path $Src ".git"))) {
  New-Item -ItemType Directory -Force -Path (Split-Path $Src) | Out-Null
  Run-Checked git @("clone", "--depth", "1", "--branch", "v2.2.5", "https://github.com/pytgcalls/ntgcalls.git", $Src)
}
$Commit = (& git -C $Src rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0 -or $Commit -ne "1f4e4baadc77ce74753c037741c21ca95b1ca737") { throw "Unexpected ntgcalls revision" }
$Patches = @("0003-unregister-outgoing-sinks.patch", "0005-desktop-screen-preview.patch", "0006-windows-developer-toolchain.patch", "0007-windows-desktop-capture-abi.patch", "0008-windows-screen-and-window-capturers.patch", "0010-windows-release-results.patch")
foreach ($Name in $Patches) {
  $Patch = Join-Path $RepoRoot "third_party\ntgcalls-patches\$Name"
  $AlreadyApplied = & {
    # An unapplied patch is expected to fail this probe and write to stderr.
    $ErrorActionPreference = "Continue"
    $PSNativeCommandUseErrorActionPreference = $false
    & git -C $Src apply --reverse --check $Patch 2>$null
    $LASTEXITCODE -eq 0
  }
  if (-not $AlreadyApplied) { Run-Checked git @("-C", $Src, "apply", $Patch) }
}
Run-Checked cmake @("-S", $Src, "-B", $Build, "-G", "Ninja", "-DCMAKE_SYSTEM_NAME=Windows", "-DCMAKE_TOOLCHAIN_FILE=$Src/cmake/Toolchain.cmake", "-DSTATIC_BUILD=OFF", "-DCMAKE_BUILD_TYPE=Release")
Run-Checked cmake @("--build", $Build, "--parallel", "6")
New-Item -ItemType Directory -Force -Path "$Dest\lib", "$Dest\include" | Out-Null
foreach ($Name in @("ntgcalls.dll", "ntgcalls.lib")) {
  Copy-Item "$Src\shared-output\lib\$Name" "$Dest\lib\$Name" -Force
  Copy-Item "$Src\shared-output\lib\$Name" "$Dest\$Name" -Force
}
Copy-Item "$Src\include\ntgcalls.h" "$Dest\include\ntgcalls.h" -Force
Copy-Item "$Src\include\ntgcalls.h" "$Dest\ntgcalls.h" -Force
$HashAlgorithm = [System.Security.Cryptography.SHA256]::Create()
try {
  $DllStream = [System.IO.File]::OpenRead("$Dest\lib\ntgcalls.dll")
  try {
    $LibraryHash = [System.BitConverter]::ToString($HashAlgorithm.ComputeHash($DllStream)).Replace("-", "").ToLowerInvariant()
  } finally {
    $DllStream.Dispose()
  }
} finally {
  $HashAlgorithm.Dispose()
}
$Provenance = @{
  version = "2.2.5"; sourceCommit = $Commit; architecture = "x86_64"
  librarySha256 = $LibraryHash
  patches = $Patches
}
$Provenance | ConvertTo-Json | Set-Content "$Dest\navo-build.json" -Encoding UTF8
