param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference = 'Stop'

if ($env:NAVO_WINDOWS_SIGNING_THUMBPRINT -notmatch '^[0-9a-fA-F]{40}$') {
  throw 'Missing or invalid Windows signing certificate thumbprint.'
}
$signtool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" |
  Sort-Object { [version]$_.Directory.Parent.Name } -Descending |
  Select-Object -First 1 -ExpandProperty FullName
if (-not $signtool) { throw 'SignTool was not found in the Windows SDK.' }

& $signtool sign /sha1 $env:NAVO_WINDOWS_SIGNING_THUMBPRINT /fd SHA256 /tr 'http://timestamp.digicert.com' /td SHA256 $Path
if ($LASTEXITCODE -ne 0) { throw "Signing failed: $Path" }
& $signtool verify /pa /tw $Path
if ($LASTEXITCODE -ne 0) { throw "Signature verification failed: $Path" }
