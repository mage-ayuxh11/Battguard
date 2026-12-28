#Requires -RunAsAdministrator
$ErrorActionPreference = "Stop"

Write-Host "Uninstalling BattGuard for Windows..." -ForegroundColor Cyan

# Stop running watcher processes and remove Scheduled Tasks before deleting files
Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like "*watch-games.ps1*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Unregister-ScheduledTask -TaskName "BattGuardPowerWatcher" -Confirm:$false -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName "BattGuard-Watch" -Confirm:$false -ErrorAction SilentlyContinue

$InstallDir = "$env:ProgramData\BattGuard"
$BackupPath = Join-Path $InstallDir "power-backup.json"

function Restore-PowerCfgDcValue([string]$Scheme, [string]$SubGroup, [string]$Setting, [object]$Value) {
    if ($null -eq $Value) { return }
    & powercfg /setdcvalueindex $Scheme $SubGroup $Setting ([int]$Value) 2>$null | Out-Null
}

if (Test-Path $BackupPath) {
    $Backup = Get-Content -Path $BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $TargetScheme = if ($Backup.scheme_guid) { "$($Backup.scheme_guid)" } else { "SCHEME_CURRENT" }
    Restore-PowerCfgDcValue $TargetScheme "SUB_PROCESSOR" "PROCTHROTTLEMAX" $Backup.procthrottlemax
    Restore-PowerCfgDcValue $TargetScheme "SUB_PROCESSOR" "be337238-0d82-4146-a960-4f3749d470c7" $Backup.turboboost
    Restore-PowerCfgDcValue $TargetScheme "SUB_BATTERY" "BATLEVELLOW" $Backup.batlevellow
    Restore-PowerCfgDcValue $TargetScheme "SUB_BATTERY" "BATLEVELCRIT" $Backup.batlevelcrit
    Restore-PowerCfgDcValue $TargetScheme "SUB_NONE" "F15576E8-98B7-4186-B944-EAFA664402D9" $Backup.modernstandbynet
    & powercfg /setactive $TargetScheme 2>$null | Out-Null
} else {
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null | Out-Null
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR be337238-0d82-4146-a960-4f3749d470c7 2 2>$null | Out-Null
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_BATTERY BATLEVELLOW 10 2>$null | Out-Null
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_BATTERY BATLEVELCRIT 5 2>$null | Out-Null
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_NONE F15576E8-98B7-4186-B944-EAFA664402D9 2 2>$null | Out-Null
    & powercfg /setactive SCHEME_CURRENT 2>$null | Out-Null
}

# Remove from System PATH
$CurrentPath = [Environment]::GetEnvironmentVariable("Path", "Machine")
if ($CurrentPath) {
    $NewPath = ($CurrentPath.Split(';') | Where-Object { $_ -ne $InstallDir -and $_ -ne "" }) -join ';'
    [Environment]::SetEnvironmentVariable("Path", $NewPath, "Machine")
}

# Delete installed files
if (Test-Path $InstallDir) {
    Remove-Item -Path $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "BattGuard has been completely removed and prior Windows power settings restored." -ForegroundColor Green
