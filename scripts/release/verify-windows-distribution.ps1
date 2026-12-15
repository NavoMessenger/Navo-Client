$ErrorActionPreference = 'Stop'

$dist = Join-Path $PSScriptRoot '../../dist'
$installers = @(Get-ChildItem -Path "$dist/*-windows-setup.exe" -File)
if ($installers.Count -ne 1) { throw 'Expected exactly one Windows setup executable.' }
$installer = $installers[0]
$release = (Resolve-Path "$PSScriptRoot/../../build/windows/x64/runner/Release").Path

$temp = (New-Item -ItemType Directory (Join-Path $env:RUNNER_TEMP "navo-install-$([guid]::NewGuid())")).FullName
try {
  $installed = Join-Path $temp 'installed'
  $installLog = Join-Path $temp 'setup.log'
  $process = Start-Process -FilePath $installer.FullName -ArgumentList @(
    '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/TASKS=""', "/DIR=`"$installed`"", "/LOG=`"$installLog`""
  ) -Wait -PassThru
  if ($process.ExitCode -ne 0) {
    if (Test-Path -LiteralPath $installLog) { Get-Content -LiteralPath $installLog -Tail 35 }
    throw "The Windows installer exited with code $($process.ExitCode)."
  }

  foreach ($file in 'navo.exe', 'flutter_windows.dll', 'tdjson.dll', 'ntgcalls.dll', 'data/app.so', 'data/flutter_assets/AssetManifest.bin') {
    $installedHash = (Get-FileHash -LiteralPath (Join-Path $installed $file) -Algorithm SHA256).Hash
    $releaseHash = (Get-FileHash -LiteralPath (Join-Path $release $file) -Algorithm SHA256).Hash
    if ($installedHash -ne $releaseHash) { throw "Installer and release directory differ in $file." }
  }
  $signature = Get-AuthenticodeSignature -LiteralPath $installer.FullName
  Write-Host "Verified Windows installer against the release directory. Installer signature: $($signature.Status)."
  Get-FileHash -LiteralPath $installer.FullName -Algorithm SHA256
} finally {
  Remove-Item -LiteralPath $temp -Recurse -Force
}
