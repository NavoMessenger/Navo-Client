# Run in the same x64 VS Developer PowerShell used to build the media SDK.
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$SdkSource = Join-Path $RepoRoot '.tdlib-build/ntgcalls-windows-src'
$SdkBuild = Join-Path $RepoRoot '.tdlib-build/ntgcalls-windows-build'
$TestInclude = Join-Path $RepoRoot 'test/native/ntgcalls_windows_tests.cmake'
function Run-Checked([string]$Command, [string[]]$Arguments) {
  & $Command @Arguments
  if ($LASTEXITCODE -ne 0) { throw "$Command failed ($LASTEXITCODE)" }
}
Run-Checked cmake @('-S', $SdkSource, '-B', $SdkBuild, "-DCMAKE_PROJECT_ntgcalls_INCLUDE=$TestInclude")
try {
  Run-Checked cmake @('--build', $SdkBuild, '--target', 'navo_windows_capture_test', 'navo_windows_capture_abi_fixed', 'navo_windows_capture_abi_mismatch', '--parallel', '6')
  Run-Checked (Join-Path $SdkBuild 'navo_windows_capture_abi_mismatch.exe') @()
  Run-Checked (Join-Path $SdkBuild 'navo_windows_capture_abi_fixed.exe') @()
  Run-Checked (Join-Path $SdkBuild 'navo_windows_capture_test.exe') @()
} finally {
  # Do not leave a repository-specific test hook in the SDK's normal build.
  Run-Checked cmake @('-S', $SdkSource, '-B', $SdkBuild, '-U', 'CMAKE_PROJECT_ntgcalls_INCLUDE')
}
$TestOutput = Join-Path $RepoRoot 'build/windows-screen-share-tests'
New-Item -ItemType Directory -Force -Path $TestOutput | Out-Null
$TestBinary = Join-Path $TestOutput 'windows_screen_share_test.exe'
Run-Checked cl @('/nologo', '/EHsc', '/std:c++17', '/W4', '/WX',
  "/I$RepoRoot/windows/runner/ntgcalls/include", "$RepoRoot/test/native/windows_screen_share_test.cpp",
  "/Fo:$TestOutput/windows_screen_share_test.obj", "/Fe:$TestBinary", '/link',
  "$RepoRoot/windows/runner/ntgcalls/lib/ntgcalls.lib")
Copy-Item "$RepoRoot/windows/runner/ntgcalls/ntgcalls.dll" "$TestOutput/ntgcalls.dll" -Force
Run-Checked $TestBinary @()
