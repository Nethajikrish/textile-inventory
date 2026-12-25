@echo off
rem Installs the Textile Inventory POS app on a billing counter PC.
rem Copies the app to C:\TextilePOS\App and puts a shortcut on the desktop.
title Install Textile Inventory POS
set "SRC=%~dp0App"
set "DEST=C:\TextilePOS\App"

if not exist "%SRC%\textile_pos.exe" (
  echo Cannot find the App folder next to this file. Unzip the whole package first.
  pause
  exit /b 1
)

echo Closing the app if it is open...
taskkill /im textile_pos.exe /f >nul 2>&1

echo Copying the app to %DEST% ...
robocopy "%SRC%" "%DEST%" /E /NFL /NDL /NJH /NJS /NP >nul
if errorlevel 8 (
  echo Copy failed.
  pause
  exit /b 1
)

echo Creating the desktop shortcut...
powershell -NoProfile -Command "$s=(New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Desktop')+'\Textile Inventory POS.lnk'); $s.TargetPath='%DEST%\textile_pos.exe'; $s.WorkingDirectory='%DEST%'; $s.Save()"

echo.
echo Done. Open "Textile Inventory POS" from the desktop.
echo On first start, enter the main computer's address shown in the server window, e.g. 192.168.1.4:8765
echo.
start "" "%DEST%\textile_pos.exe"
pause
