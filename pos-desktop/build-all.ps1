# Builds everything the shop needs and packs it into two zips in .\packages:
#   TextilePOS-Server.zip  (main PC)    TextilePOS-Client.zip  (every PC)
#   powershell -ExecutionPolicy Bypass -File build-all.ps1
# The app is built with --obfuscate: class and function names in the machine code are scrambled.
# The matching symbol files go to .\symbols\<version> - keep them private; they are needed only to
# read crash stack traces (flutter symbolize).
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

Write-Host '== Server =='
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'server\build.ps1')
if ($LASTEXITCODE) { throw 'Server build failed' }

Write-Host '== App (obfuscated) =='
$version = ((Get-Content (Join-Path $root 'app\pubspec.yaml')) -match '^version:' -replace 'version:\s*', '').Trim()
$symbols = Join-Path $root "symbols\$version"
Push-Location (Join-Path $root 'app')
try {
    flutter build windows --release --obfuscate --split-debug-info="$symbols"
    if ($LASTEXITCODE) { throw 'App build failed' }
} finally { Pop-Location }

Write-Host '== Packages =='
$pkg = Join-Path $root 'packages'
New-Item -ItemType Directory -Force $pkg | Out-Null
function New-Package([string]$Name, [string]$From, [string]$Folder, [string[]]$Extra) {
    $stage = Join-Path $env:TEMP "textilepos-$Name"
    if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
    New-Item -ItemType Directory $stage | Out-Null
    robocopy $From (Join-Path $stage $Folder) /E /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copy failed for $Name" }
    foreach ($e in $Extra) { Copy-Item $e $stage }
    $zip = Join-Path $pkg "$Name.zip"
    Compress-Archive -Path "$stage\*" -DestinationPath $zip -Force
    Remove-Item $stage -Recurse -Force
    Write-Host ("{0}  {1:N1} MB" -f $zip, ((Get-Item $zip).Length / 1MB))
}
New-Package 'TextilePOS-Server' (Join-Path $root 'server\dist\TextileServer') 'Server' @((Join-Path $root 'client-installer\Install Server.bat'))
New-Package 'TextilePOS-Client' (Join-Path $root 'app\build\windows\x64\runner\Release') 'App' @((Join-Path $root 'client-installer\Install Textile POS.bat'))
Write-Host "Done. Version $version. Symbols for crash reports: $symbols"
exit 0
