# Builds the server into dist\TextileServer\TextileServer.exe (no Python needed on the shop PC).
#   powershell -ExecutionPolicy Bypass -File build.ps1
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

if (-not (Test-Path .venv)) { python -m venv .venv }
$py = '.\.venv\Scripts\python.exe'
& $py -m pip install -q -r requirements.txt pyinstaller
if ($LASTEXITCODE) { throw 'pip install failed' }

& $py -m PyInstaller --noconfirm --clean --onedir --name TextileServer `
    --add-data 'app\schema.sql;app' `
    --collect-submodules uvicorn `
    --hidden-import tools.import_mysql `
    --hidden-import pymysql `
    --hidden-import cryptography.hazmat.primitives.asymmetric.ed25519 `
    run.py
if ($LASTEXITCODE) { throw 'PyInstaller failed' }

# The vendor's licence signing key and key log must never ship (see ..\vendor-tools\README.md).
$leaks = Get-ChildItem dist\TextileServer -Recurse -File -Include *.pem, *.key, issued_keys.csv | Where-Object {
    $_.Name -like 'private*' -or $_.Name -eq 'issued_keys.csv' -or (Select-String -Path $_.FullName -Pattern 'PRIVATE KEY' -Quiet)
}
if ($leaks) { throw "Private licence key material found in the package; remove it and rebuild:`n$($leaks.FullName -join "`n")" }

Copy-Item install-server.ps1 dist\TextileServer\
Write-Host "Done: $PSScriptRoot\dist\TextileServer\TextileServer.exe"
