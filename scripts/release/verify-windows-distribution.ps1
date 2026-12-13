$ErrorActionPreference = 'Stop'

$dist = Join-Path $PSScriptRoot '../../dist'
$installers = @(Get-ChildItem -Path "$dist/*-windows-setup.exe" -File)
if ($installers.Count -ne 1) { throw 'Expected exactly one Windows setup executable.' }
$installer = $installers[0]
$zip = Join-Path $dist ($installer.BaseName -replace '-setup$', '.zip')
if (-not (Test-Path -LiteralPath $zip -PathType Leaf)) { throw "Missing portable ZIP: $zip" }

$temp = (New-Item -ItemType Directory (Join-Path $env:RUNNER_TEMP "navo-install-$([guid]::NewGuid())")).FullName
try {
  $portable = Join-Path $temp 'portable'
  $installed = Join-Path $temp 'installed'
  $installLog = Join-Path $temp 'setup.log'
  Expand-Archive -LiteralPath $zip -DestinationPath $portable
  $process = Start-Process -FilePath $installer.FullName -ArgumentList @(
    '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/TASKS=""', "/DIR=`"$installed`"", "/LOG=`"$installLog`""
  ) -Wait -PassThru
  if ($process.ExitCode -ne 0) {
    if (Test-Path -LiteralPath $installLog) { Get-Content -LiteralPath $installLog -Tail 35 }
    throw "The Windows installer exited with code $($process.ExitCode)."
  }

  foreach ($file in 'navo.exe', 'flutter_windows.dll', 'tdjson.dll', 'ntgcalls.dll', 'data/app.so', 'data/flutter_assets/AssetManifest.bin') {
    $installedHash = (Get-FileHash -LiteralPath (Join-Path $installed $file) -Algorithm SHA256).Hash
    $portableHash = (Get-FileHash -LiteralPath (Join-Path $portable $file) -Algorithm SHA256).Hash
    if ($installedHash -ne $portableHash) { throw "Installer and portable ZIP differ in $file." }
  }
  $signature = Get-AuthenticodeSignature -LiteralPath $installer.FullName
  Write-Host "Verified Windows installer and portable ZIP. Installer signature: $($signature.Status)."
  Get-FileHash -LiteralPath $installer.FullName, $zip -Algorithm SHA256
} finally {
  Remove-Item -LiteralPath $temp -Recurse -Force
}
