# Shared by the release setup and the direct Flutter command wrapper.
function Get-NavoWindowsFlutter {
  param(
    [Parameter(Mandatory = $true)][string]$RepoRoot,
    [string]$PreferredFlutter,
    [switch]$CheckOnly
  )
  $version = (Get-Content -LiteralPath (Join-Path $RepoRoot 'windows\flutter_sdk.version') -Raw).Trim()
  function Read-FrameworkVersion([string]$FlutterPath) {
    if (-not $FlutterPath -or -not (Test-Path -LiteralPath $FlutterPath -PathType Leaf)) { return '' }
    $metadata = Join-Path (Split-Path (Split-Path $FlutterPath)) 'bin\cache\flutter.version.json'
    if (-not (Test-Path -LiteralPath $metadata)) { return '' }
    return (Get-Content -LiteralPath $metadata -Raw | ConvertFrom-Json).frameworkVersion
  }
  if ($PreferredFlutter -and (Read-FrameworkVersion $PreferredFlutter) -eq $version) {
    return $PreferredFlutter
  }
  $sdkRoot = Join-Path $RepoRoot ".tdlib-build\flutter-windows-$version"
  $flutter = Join-Path $sdkRoot 'bin\flutter.bat'
  if ((Read-FrameworkVersion $flutter) -ne $version) {
    if ($CheckOnly) {
      throw "Windows requires Flutter $version (ANGLE multi-engine regression in 3.50). Run scripts/flutter-windows.ps1 --version to prepare the pinned SDK."
    }
    if (-not (Test-Path -LiteralPath $flutter)) {
      Write-Host "Preparing Windows Flutter $version in $sdkRoot"
      & git.exe clone --depth 1 --branch $version https://github.com/flutter/flutter.git $sdkRoot | Out-Host
      if ($LASTEXITCODE -ne 0) { throw 'Pinned Windows Flutter checkout failed.' }
    }
    & $flutter --version | Out-Host
    if ($LASTEXITCODE -ne 0 -or (Read-FrameworkVersion $flutter) -ne $version) {
      throw "Expected Flutter $version in $sdkRoot. SDK initialization failed or the cached checkout has changed."
    }
  }
  return $flutter
}
