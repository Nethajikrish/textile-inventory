# Run once on the main PC, as Administrator, from the folder that holds TextileServer.exe:
#   powershell -ExecutionPolicy Bypass -File install-server.ps1            (install)
#   powershell -ExecutionPolicy Bypass -File install-server.ps1 -Uninstall
# Starts the server at every Windows start-up (before anyone logs in) and lets the counters reach it.
param([switch]$Uninstall, [int]$Port = 8765)

$ErrorActionPreference = 'Stop'
$task = 'Textile Inventory POS Server'
$exe = Join-Path $PSScriptRoot 'TextileServer.exe'

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this from an Administrator PowerShell window.'
}

Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
netsh advfirewall firewall delete rule name="$task" | Out-Null
if ($Uninstall) { Write-Host 'Removed. The data in C:\ProgramData\TextileInventoryPOS is kept.'; return }
if (-not (Test-Path $exe)) { throw "TextileServer.exe not found next to this script ($exe)" }

# SYSTEM account, at start-up, restarted if it ever stops. Data and backups live in C:\ProgramData\TextileInventoryPOS.
$action = New-ScheduledTaskAction -Execute $exe -WorkingDirectory $PSScriptRoot
$trigger = New-ScheduledTaskTrigger -AtStartup
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -StartWhenAvailable
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName $task -Action $action -Trigger $trigger -Settings $settings -Principal $principal | Out-Null

netsh advfirewall firewall add rule name="$task" dir=in action=allow protocol=TCP localport=$Port profile=private,domain | Out-Null
Start-ScheduledTask -TaskName $task
Start-Sleep -Seconds 3
try {
    $r = Invoke-RestMethod "http://127.0.0.1:$Port/api/ping" -TimeoutSec 5
    Write-Host "Server running ($($r.data.version)). Counters connect to one of:"
    Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
        ForEach-Object { Write-Host "   $($_.IPAddress):$Port" }
} catch {
    Write-Warning "Installed, but the server did not answer yet. Check C:\ProgramData\TextileInventoryPOS\server.log"
}
