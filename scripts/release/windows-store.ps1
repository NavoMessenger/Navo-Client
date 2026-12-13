param(
  [Parameter(Mandatory)]
  [ValidatePattern('^[0-9]{8}$')]
  [string]$BuildNumber
)

$ErrorActionPreference = 'Stop'
$culture = [Globalization.CultureInfo]::InvariantCulture
$hour = [DateTime]::ParseExact("20$BuildNumber", 'yyyyMMddHH', $culture)
# The Store reserves the last component. Split the UTC build hour across
# three 16-bit integers and keep the original eight digits in the filename.
$packageVersion = '{0}.{1}.{2}.0' -f ($hour.Year % 100), $hour.Month, ($hour.Day * 100 + $hour.Hour)

$root = (Resolve-Path "$PSScriptRoot/../..").Path
$release = (Resolve-Path "$root/build/windows/x64/runner/Release").Path
$null = New-Item -ItemType Directory -Force "$root/dist"
$package = "$root/dist/navo-$BuildNumber-store-x64.msix"
$sdkBin = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/bin'
$makeAppx = Get-ChildItem "$sdkBin/*/x64/makeappx.exe" |
  Sort-Object { [version]$_.Directory.Parent.Name } -Descending |
  Select-Object -First 1
if (-not $makeAppx) { throw 'MakeAppx.exe is missing from the Windows SDK.' }

$work = (New-Item -ItemType Directory (Join-Path ([IO.Path]::GetTempPath()) "navo-msix-$([Guid]::NewGuid())")).FullName
try {
  $stage = (New-Item -ItemType Directory "$work/stage").FullName
  Get-ChildItem -LiteralPath $release -Exclude '*.pdb' |
    Copy-Item -Destination $stage -Recurse

  [xml]$manifest = Get-Content "$root/windows/packaging/msix/AppxManifest.xml" -Raw
  $identity = $manifest.Package.Identity
  $identity.SetAttribute('Version', $packageVersion)
  $manifest.Save("$stage/AppxManifest.xml")

  Add-Type -AssemblyName System.Drawing
  $null = New-Item -ItemType Directory "$stage/StoreAssets"
  $logos = @{ StoreLogo = 50; Square44x44Logo = 44; Square150x150Logo = 150 }
  $icon = [Drawing.Image]::FromFile("$root/assets/app_icons/default.png")
  try {
    foreach ($logo in $logos.GetEnumerator()) {
      $bitmap = [Drawing.Bitmap]::new($icon, $logo.Value, $logo.Value)
      try {
        $bitmap.Save("$stage/StoreAssets/$($logo.Key).png", [Drawing.Imaging.ImageFormat]::Png)
      } finally {
        $bitmap.Dispose()
      }
    }
  } finally {
    $icon.Dispose()
  }

  $candidate = "$work/navo.msix"
  & $makeAppx.FullName pack /d $stage /p $candidate
  if ($LASTEXITCODE -ne 0) { throw "MakeAppx pack failed ($LASTEXITCODE)." }
  $archive = [IO.Compression.ZipFile]::OpenRead($candidate)
  try {
    if (-not $archive.GetEntry('AppxBlockMap.xml')) { throw 'MSIX is missing its block map.' }
  } finally {
    $archive.Dispose()
  }
  $unpacked = "$work/unpacked"
  & $makeAppx.FullName unpack /p $candidate /d $unpacked
  if ($LASTEXITCODE -ne 0) { throw "MakeAppx unpack failed ($LASTEXITCODE)." }

  [xml]$packedManifest = Get-Content "$unpacked/AppxManifest.xml" -Raw
  $packedIdentity = $packedManifest.Package.Identity
  foreach ($attribute in 'Name', 'Publisher', 'Version', 'ProcessorArchitecture') {
    if ($packedIdentity.GetAttribute($attribute) -cne $identity.GetAttribute($attribute)) {
      throw "Packaged manifest identity differs in $attribute."
    }
  }
  $requiredFiles = @(
    'navo.exe', 'flutter_windows.dll', 'tdjson.dll', 'ntgcalls.dll',
    'data/app.so', 'data/icudtl.dat', 'data/flutter_assets/AssetManifest.bin',
    'StoreAssets/StoreLogo.png', 'StoreAssets/Square44x44Logo.png', 'StoreAssets/Square150x150Logo.png'
  )
  foreach ($file in $requiredFiles) {
    if (-not (Test-Path -LiteralPath "$unpacked/$file" -PathType Leaf)) {
      throw "MSIX is missing $file."
    }
  }

  $exe = [IO.BinaryReader]::new([IO.File]::OpenRead("$unpacked/navo.exe"))
  try {
    $exe.BaseStream.Position = 0x3c
    $exe.BaseStream.Position = $exe.ReadInt32()
    if ($exe.ReadUInt32() -ne 0x4550 -or $exe.ReadUInt16() -ne 0x8664) {
      throw 'The packaged navo.exe is not an x64 PE binary.'
    }
  } finally {
    $exe.Dispose()
  }

  Move-Item -LiteralPath $candidate -Destination $package -Force
  Write-Host "Verified $($packedIdentity.Name) | $($packedIdentity.Publisher) | $packageVersion | x64"
  Get-FileHash -LiteralPath $package -Algorithm SHA256
} finally {
  Remove-Item -LiteralPath $work -Recurse -Force
}
