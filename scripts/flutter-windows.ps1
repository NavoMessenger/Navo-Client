param([Parameter(ValueFromRemainingArguments = $true)][string[]]$FlutterArguments)

$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
. (Join-Path $PSScriptRoot 'windows-flutter-sdk.ps1')
$preferred = if ($env:FLUTTER_ROOT) { Join-Path $env:FLUTTER_ROOT 'bin\flutter.bat' } else { '' }
$flutter = Get-NavoWindowsFlutter -RepoRoot $RepoRoot -PreferredFlutter $preferred
$env:FLUTTER_ROOT = Split-Path (Split-Path $flutter)
$env:Path = "$(Join-Path $env:FLUTTER_ROOT 'bin');$env:Path"
Push-Location $RepoRoot
try {
  & $flutter @FlutterArguments
  $FlutterExitCode = $LASTEXITCODE
} finally {
  Pop-Location
}
exit $FlutterExitCode
