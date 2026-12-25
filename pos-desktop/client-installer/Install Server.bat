@echo off
rem Installs the Textile Inventory POS server on the MAIN PC (only one PC in the shop).
rem Copies it to C:\TextilePOS\Server, optionally imports the old XAMPP data,
rem and makes it start with Windows. No Python needed.
title Install Textile Inventory POS Server

rem Needs Administrator: ask Windows for it if we don't have it.
net session >nul 2>&1
if errorlevel 1 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)

set "SRC=%~dp0Server"
set "DEST=C:\TextilePOS\Server"
if not exist "%SRC%\TextileServer.exe" (
  echo Cannot find the Server folder next to this file. Unzip the whole package first.
  pause
  exit /b 1
)

echo Stopping an older server if one is running...
schtasks /end /tn "Textile Inventory POS Server" >nul 2>&1
taskkill /im TextileServer.exe /f >nul 2>&1

echo Copying the server to %DEST% ...
robocopy "%SRC%" "%DEST%" /E /NFL /NDL /NJH /NJS /NP >nul
if errorlevel 8 (
  echo Copy failed.
  pause
  exit /b 1
)

echo.
choice /c YN /m "Copy your existing data from XAMPP MySQL now (only the first time; MySQL must be running)"
if errorlevel 2 goto install
set /p UPLOADS="Folder with product images (press Enter for D:\XAMPPN\htdocs\textile-inventory\backend\uploads): "
if "%UPLOADS%"=="" set "UPLOADS=D:\XAMPPN\htdocs\textile-inventory\backend\uploads"
"%DEST%\TextileServer.exe" --import-mysql --uploads "%UPLOADS%"
if errorlevel 1 (
  echo Import failed - see the message above. The server is still installed; you can import later.
  pause
)

:install
echo.
echo Setting the server to start with Windows...
powershell -NoProfile -ExecutionPolicy Bypass -File "%DEST%\install-server.ps1"
echo.
echo Done. Install the app on this PC too (Install Textile POS.bat) and connect it to localhost:8765.
pause
