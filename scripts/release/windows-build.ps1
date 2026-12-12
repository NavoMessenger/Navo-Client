# Install an environment-supplied identity for this packaging command.
$ErrorActionPreference = 'Stop'
if (-not $env:WINDOWS_CERTIFICATE_B64 -or -not $env:WINDOWS_CERTIFICATE_PASSWORD) {
  throw 'Set WINDOWS_CERTIFICATE_B64 and WINDOWS_CERTIFICATE_PASSWORD.'
}
$existing = @(Get-ChildItem Cert:\CurrentUser\My | Select-Object -ExpandProperty Thumbprint)
$pfx = Join-Path ([IO.Path]::GetTempPath()) "navo-$([guid]::NewGuid()).pfx"
$certs = @()
try {
  [IO.File]::WriteAllBytes($pfx, [Convert]::FromBase64String($env:WINDOWS_CERTIFICATE_B64))
  $password = ConvertTo-SecureString $env:WINDOWS_CERTIFICATE_PASSWORD -AsPlainText -Force
  $certs = @(Import-PfxCertificate -FilePath $pfx -Password $password -CertStoreLocation Cert:\CurrentUser\My)
  $identities = @($certs | Where-Object HasPrivateKey)
  if ($identities.Count -ne 1) { throw 'Expected one Windows signing identity.' }
  Remove-Item Env:WINDOWS_CERTIFICATE_B64, Env:WINDOWS_CERTIFICATE_PASSWORD -ErrorAction SilentlyContinue
  $env:NAVO_WINDOWS_SIGNING_THUMBPRINT = $identities[0].Thumbprint
  $buildCommand = $args[0]
  $buildArguments = @($args | Select-Object -Skip 1)
  if ($buildArguments -notcontains '--require-signing') {
    $buildArguments += '--require-signing'
  }
  & $buildCommand @buildArguments
  exit $LASTEXITCODE
} finally {
  Remove-Item -LiteralPath $pfx -Force -ErrorAction SilentlyContinue
  foreach ($certificate in $certs) {
    if ($certificate.Thumbprint -notin $existing) {
      Remove-Item "Cert:\CurrentUser\My\$($certificate.Thumbprint)" -ErrorAction SilentlyContinue
    }
  }
}
