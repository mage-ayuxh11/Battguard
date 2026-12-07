#Requires -RunAsAdministrator
$ErrorActionPreference = "SilentlyContinue"

Write-Host "Uninstalling BattGuard for Windows..." -ForegroundColor Cyan

# Remove Scheduled Task
Unregister-ScheduledTask -TaskName "BattGuardPowerWatcher" -Confirm:$false

# Restore Windows default battery power values
powercfg /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 | Out-Null
powercfg /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR be337238-0d82-4146-a960-4f3749d470c7 2 | Out-Null
powercfg /setdcvalueindex SCHEME_CURRENT SUB_BATTERY BATLEVELLOW 10 | Out-Null
powercfg /setdcvalueindex SCHEME_CURRENT SUB_BATTERY BATLEVELCRIT 5 | Out-Null
powercfg /setdcvalueindex SCHEME_CURRENT SUB_NONE F15576E8-98B7-4186-B944-EAFA664402D9 2 | Out-Null
powercfg /setactive SCHEME_CURRENT | Out-Null

# Remove from System PATH
$InstallDir = "$env:ProgramData\BattGuard"
$CurrentPath = [Environment]::GetEnvironmentVariable("Path", "Machine")
if ($CurrentPath) {
    $NewPath = ($CurrentPath.Split(';') | Where-Object { $_ -ne $InstallDir -and $_ -ne "" }) -join ';'
    [Environment]::SetEnvironmentVariable("Path", $NewPath, "Machine")
}

# Delete installed files
if (Test-Path $InstallDir) {
    Remove-Item -Path $InstallDir -Recurse -Force
}

Write-Host "BattGuard has been completely removed and Windows power defaults restored." -ForegroundColor Green

# Stop and remove BattGuard-Watch
Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like "*watch-games.ps1*" } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Unregister-ScheduledTask -TaskName "BattGuard-Watch" -Confirm:$false -ErrorAction SilentlyContinue
Remove-Item -Path "C:\ProgramData\BattGuard\watch-games.ps1" -Force -ErrorAction SilentlyContinue
Remove-Item -Path "C:\ProgramData\BattGuard\report.ps1" -Force -ErrorAction SilentlyContinue
