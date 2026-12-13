param(
  [string]$DartPath,
  [string]$SetupPath,
  [string]$ArgumentsBase64,
  [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$BuildArgs = @('windows')
if ($ArgumentsBase64) {
  $BuildArgs = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($ArgumentsBase64)) | ConvertFrom-Json
}
$NeedsTdlib = $BuildArgs -notcontains '--skip-native'
$NeedsInstaller = $BuildArgs -notcontains '--no-installer'

function Invoke-Checked([string]$Program, [string[]]$Parameters) {
  & $Program @Parameters
  if ($LASTEXITCODE -ne 0) { throw "$Program failed ($LASTEXITCODE)" }
}

function Add-ToolDirectory([string]$Directory) {
  if ($Directory -and (Test-Path -LiteralPath $Directory)) {
    $env:Path = "$Directory;$env:Path"
  }
}

function Refresh-Path {
  $env:Path = "$env:Path;$([Environment]::GetEnvironmentVariable('Path', 'User'));$([Environment]::GetEnvironmentVariable('Path', 'Machine'))"
}

function Find-Tool([string]$Name, [string[]]$Candidates = @()) {
  $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($command -and $command.Source -notlike '*\Microsoft\WindowsApps\python.exe') { return $command.Source }
  foreach ($candidate in $Candidates) {
    if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { return $candidate }
  }
  return $null
}

function Install-Package([string]$Id, [string[]]$Extra = @()) {
  if ($CheckOnly) { throw "Missing dependency: $Id. Run without -CheckOnly to install it." }
  $winget = Find-Tool 'winget.exe' @("$env:LOCALAPPDATA\Microsoft\WindowsApps\winget.exe")
  if (-not $winget) { throw 'winget is required for automatic installation. Install Microsoft App Installer, then retry.' }
  Write-Host "Installing $Id"
  Invoke-Checked $winget (@('install', '--id', $Id, '--exact', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity') + $Extra)
  Refresh-Path
}

# Discover Git Bash from Git's installation and registered/default locations.
function Find-Bash {
  $candidates = @("$env:ProgramFiles\Git\bin\bash.exe", "${env:ProgramFiles(x86)}\Git\bin\bash.exe", "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe")
  $git = Find-Tool 'git.exe'
  if ($git) { $candidates = @((Join-Path (Split-Path (Split-Path $git)) 'bin\bash.exe')) + $candidates }
  foreach ($key in 'HKLM:\SOFTWARE\GitForWindows', 'HKCU:\SOFTWARE\GitForWindows') {
    $install = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
    if ($install.InstallPath) { $candidates += Join-Path $install.InstallPath 'bin\bash.exe' }
  }
  # Use Git Bash so Windows paths are not routed through WSL.
  foreach ($candidate in $candidates) {
    if (Test-Path -LiteralPath $candidate) { return $candidate }
  }
}

$bash = Find-Bash
if (-not $bash) { Install-Package 'Git.Git'; $bash = Find-Bash }
if (-not $bash) { throw 'Git Bash was installed but bash.exe could not be located.' }
$env:NAVO_WINDOWS_GIT_BASH = $bash
Add-ToolDirectory (Split-Path $bash)
Add-ToolDirectory (Join-Path (Split-Path (Split-Path $bash)) 'cmd')
Write-Host "Git Bash: $bash"

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
function Find-VisualStudio {
  if (Test-Path -LiteralPath $vswhere) {
    & $vswhere -latest -version '[17.0,)' -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 Microsoft.VisualStudio.Component.VC.CMake.Project -property installationPath | Select-Object -First 1
  }
}
$vs = Find-VisualStudio
if (-not $vs) {
  Install-Package 'Microsoft.VisualStudio.2022.BuildTools' @('--force', '--override', '--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended')
  $vs = Find-VisualStudio
}
if (-not $vs) { throw 'Visual Studio C++ and CMake components were not found after installation. Complete any pending installer/reboot, then retry.' }
& (Join-Path $vs 'Common7\Tools\Launch-VsDevShell.ps1') -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
Add-ToolDirectory (Join-Path $vs 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin')
Add-ToolDirectory (Join-Path $vs 'Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja')
foreach ($tool in 'cl.exe', 'cmake.exe', 'ninja.exe', 'git.exe') {
  $found = Find-Tool $tool
  if (-not $found) { throw "Visual Studio environment is missing $tool" }
  Write-Host "$tool`: $found"
}

function Find-Python {
  $candidates = @(Get-ChildItem "$env:LOCALAPPDATA\Programs\Python\Python*\python.exe", "$env:ProgramFiles\Python*\python.exe" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
  $launcher = Find-Tool 'py.exe'
  if ($launcher) {
    $selected = & $launcher -3 -c 'import sys; print(sys.executable)' 2>$null
    if ($LASTEXITCODE -eq 0) { $candidates = @($selected) + $candidates }
  }
  Find-Tool 'python.exe' $candidates
}
$python = Find-Python
if (-not $python) { Install-Package 'Python.Python.3.12' @('--scope', 'user'); $python = Find-Python }
if (-not $python) { throw 'Python could not be located after installation.' }
Add-ToolDirectory (Split-Path $python)
Invoke-Checked $python @('--version')

$flutterCandidates = @("$env:FLUTTER_ROOT\bin\flutter.bat", 'C:\flutter\bin\flutter.bat', 'D:\flutter\bin\flutter.bat', 'E:\flutter\bin\flutter.bat', "$env:USERPROFILE\flutter\bin\flutter.bat", "$env:LOCALAPPDATA\flutter\bin\flutter.bat")
if ($DartPath) {
  # Flutter bundles Dart under bin/cache/dart-sdk/bin.
  $dartBin = Split-Path $DartPath
  $flutterCandidates = @((Join-Path $dartBin '..\..\..\..\bin\flutter.bat')) + $flutterCandidates
}
$flutter = Find-Tool 'flutter.bat' $flutterCandidates
. (Join-Path $PSScriptRoot 'windows-flutter-sdk.ps1')
$flutter = Get-NavoWindowsFlutter -RepoRoot $RepoRoot -PreferredFlutter $flutter -CheckOnly:$CheckOnly
$env:FLUTTER_ROOT = Split-Path (Split-Path ([IO.Path]::GetFullPath($flutter)))
Add-ToolDirectory (Join-Path $env:FLUTTER_ROOT 'bin')
Write-Host "Flutter: $flutter"

$tools = Join-Path $RepoRoot '.tdlib-build\tools'
$nuget = Find-Tool 'nuget.exe' @("$tools/nuget.exe", "$RepoRoot/build/windows/x64/nuget.exe")
if (-not $nuget) {
  if ($CheckOnly) { throw 'NuGet CLI is missing.' }
  New-Item -ItemType Directory -Force -Path $tools | Out-Null
  $nuget = Join-Path $tools 'nuget.exe'
  # Match the version and checksum pinned by the webview_windows plugin.
  Invoke-WebRequest 'https://dist.nuget.org/win-x86-commandline/v5.10.0/nuget.exe' -OutFile "$nuget.download" -UseBasicParsing
  $sha = [Security.Cryptography.SHA256]::Create()
  try { $hash = [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes("$nuget.download"))).Replace('-', '').ToLowerInvariant() } finally { $sha.Dispose() }
  if ($hash -ne '852b71cc8c8c2d40d09ea49d321ff56fd2397b9d6ea9f96e532530307bbbafd3') { throw 'NuGet download checksum mismatch.' }
  Move-Item -LiteralPath "$nuget.download" -Destination $nuget -Force
}
Add-ToolDirectory (Split-Path $nuget)
Write-Host "NuGet: $nuget"

if ($NeedsInstaller) {
  function Find-Inno {
    $candidates = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe")
    $candidates += @(Get-ItemProperty 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'Inno Setup*' -and $_.InstallLocation } | ForEach-Object { Join-Path $_.InstallLocation 'ISCC.exe' })
    Find-Tool 'ISCC.exe' $candidates
  }
  $inno = Find-Inno
  if (-not $inno) { Install-Package 'JRSoftware.InnoSetup' @('--version', '6.7.0'); $inno = Find-Inno }
  if (-not $inno) { throw 'Inno Setup could not be located after installation.' }
  Add-ToolDirectory (Split-Path $inno)
  Write-Host "Inno Setup: $inno"
}

if ($NeedsTdlib) {
  function Find-Gperf {
    Find-Tool 'gperf.exe' @(Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\oss-winget.gperf_*\gperf.exe" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
  }
  $gperf = Find-Gperf
  if (-not $gperf) { Install-Package 'oss-winget.gperf'; $gperf = Find-Gperf }
  if (-not $gperf) { throw 'gperf could not be located after installation.' }
  Add-ToolDirectory (Split-Path $gperf)

  $deps = Join-Path $RepoRoot '.tdlib-build\vcpkg-deps'
  $installed = Join-Path $deps 'installed\x64-windows'
  $vcpkgInstalled = if ($env:VCPKG_ROOT) { Join-Path $env:VCPKG_ROOT 'installed\x64-windows' } else { $installed }
  # Keep explicit caller settings. Discover common installs for missing values.
  foreach ($candidate in @($installed, $vcpkgInstalled, (Join-Path $RepoRoot '.tdlib-build\openssl-windows'), 'C:\vcpkg\installed\x64-windows', 'D:\vcpkg\installed\x64-windows')) {
    if (-not $env:OPENSSL_ROOT_DIR -and (Test-Path "$candidate/include/openssl/ssl.h") -and (Test-Path "$candidate/lib/libcrypto.lib")) { $env:OPENSSL_ROOT_DIR = $candidate }
  }
  foreach ($candidate in @($installed, $vcpkgInstalled, $env:OPENSSL_ROOT_DIR, (Join-Path $RepoRoot '.tdlib-build\zlib-windows'), 'C:\vcpkg\installed\x64-windows', 'D:\vcpkg\installed\x64-windows')) {
    if ($candidate -and -not $env:ZLIB_ROOT -and (Test-Path "$candidate/include/zlib.h")) { $env:ZLIB_ROOT = $candidate }
  }
  $sslValid = $env:OPENSSL_ROOT_DIR -and (Test-Path "$env:OPENSSL_ROOT_DIR/include/openssl/ssl.h") -and (Test-Path "$env:OPENSSL_ROOT_DIR/lib/libcrypto.lib")
  $zlibValid = $env:ZLIB_ROOT -and (Test-Path "$env:ZLIB_ROOT/include/zlib.h") -and (@(Get-Item "$env:ZLIB_ROOT/lib/zlib.lib", "$env:ZLIB_ROOT/lib/libz.lib", "$env:ZLIB_ROOT/lib/zlibstatic.lib", "$env:ZLIB_ROOT/lib/zdll.lib" -ErrorAction SilentlyContinue).Count -gt 0)
  if (-not $sslValid -or -not $zlibValid) {
    if ($CheckOnly) { throw 'OpenSSL or zlib x64 development libraries are missing or their configured paths are invalid.' }
    $vcpkgRoot = Join-Path $RepoRoot '.tdlib-build\vcpkg-tool'
    if (-not (Test-Path "$vcpkgRoot/.git")) { Invoke-Checked 'git.exe' @('clone', '--depth', '1', 'https://github.com/microsoft/vcpkg.git', $vcpkgRoot) }
    if (-not (Test-Path "$vcpkgRoot/vcpkg.exe")) { Invoke-Checked "$vcpkgRoot/bootstrap-vcpkg.bat" @('-disableMetrics') }
    New-Item -ItemType Directory -Force -Path $deps | Out-Null
    if (-not (Test-Path "$deps/vcpkg.json")) {
      '{"name":"navo-tdlib-deps","version-string":"1.0.0","dependencies":["openssl","zlib"]}' | Set-Content "$deps/vcpkg.json" -Encoding Ascii
    }
    Invoke-Checked "$vcpkgRoot/vcpkg.exe" @('install', '--triplet=x64-windows', "--x-manifest-root=$deps", "--x-install-root=$deps/installed")
    if (-not $sslValid) { $env:OPENSSL_ROOT_DIR = $installed }
    if (-not $zlibValid) { $env:ZLIB_ROOT = $installed }
  }
  Write-Host "OpenSSL: $env:OPENSSL_ROOT_DIR"
  Write-Host "zlib: $env:ZLIB_ROOT"
}

if ($CheckOnly) { Write-Host 'Windows build environment is ready.'; exit 0 }
# The caller may have launched setup with a different global Dart. Use the
# pinned SDK's Dart as well as its Flutter tool in the prepared child process.
$DartPath = Join-Path $env:FLUTTER_ROOT 'bin\cache\dart-sdk\bin\dart.exe'
if (-not (Test-Path -LiteralPath $DartPath)) { Invoke-Checked $flutter @('--version') }
if (-not $SetupPath) { $SetupPath = Join-Path $RepoRoot 'buildscripts\setup.dart' }
# Only the prepared child process receives these settings.
$env:PSExecutionPolicyPreference = 'Bypass'
$env:NAVO_WINDOWS_ENV_READY = '1'
Push-Location (Split-Path $SetupPath)
try {
  if (-not (Test-Path '.dart_tool/package_config.json')) { Invoke-Checked $DartPath @('pub', 'get') }
  & $DartPath $SetupPath @BuildArgs
  $BuildExitCode = $LASTEXITCODE
} finally {
  Pop-Location
}
exit $BuildExitCode
