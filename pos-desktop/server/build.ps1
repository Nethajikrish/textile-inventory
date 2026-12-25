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
    run.py
if ($LASTEXITCODE) { throw 'PyInstaller failed' }

Copy-Item install-server.ps1 dist\TextileServer\
Write-Host "Done: $PSScriptRoot\dist\TextileServer\TextileServer.exe"
