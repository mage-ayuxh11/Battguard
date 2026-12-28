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

function Restore-PowerCfgDcValue([string]$Scheme, [string]$SubGroup, [string]$Setting, [object]$Value, [object]$Fallback = $null) {
    $resolved = if ($null -ne $Value) { $Value } else { $Fallback }
    if ($null -eq $resolved) { return }
    & powercfg /setdcvalueindex $Scheme $SubGroup $Setting ([int]$resolved) 2>$null | Out-Null
}

if (Test-Path $BackupPath) {
    $Backup = Get-Content -Path $BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $TargetScheme = if ($Backup.scheme_guid) { "$($Backup.scheme_guid)" } else { "SCHEME_CURRENT" }
    $hasAnyValue = ($null -ne $Backup.procthrottlemax) -or
        ($null -ne $Backup.turboboost) -or
        ($null -ne $Backup.batlevellow) -or
        ($null -ne $Backup.batlevelcrit) -or
        ($null -ne $Backup.modernstandbynet)

    if ($hasAnyValue) {
        Restore-PowerCfgDcValue $TargetScheme "SUB_PROCESSOR" "PROCTHROTTLEMAX" $Backup.procthrottlemax 100
        Restore-PowerCfgDcValue $TargetScheme "SUB_PROCESSOR" "be337238-0d82-4146-a960-4f3749d470c7" $Backup.turboboost 2
        Restore-PowerCfgDcValue $TargetScheme "SUB_BATTERY" "BATLEVELLOW" $Backup.batlevellow 10
        Restore-PowerCfgDcValue $TargetScheme "SUB_BATTERY" "BATLEVELCRIT" $Backup.batlevelcrit 5
        Restore-PowerCfgDcValue $TargetScheme "SUB_NONE" "F15576E8-98B7-4186-B944-EAFA664402D9" $Backup.modernstandbynet $null
    } else {
        Restore-PowerCfgDcValue $TargetScheme "SUB_PROCESSOR" "PROCTHROTTLEMAX" $null 100
        Restore-PowerCfgDcValue $TargetScheme "SUB_PROCESSOR" "be337238-0d82-4146-a960-4f3749d470c7" $null 2
        Restore-PowerCfgDcValue $TargetScheme "SUB_BATTERY" "BATLEVELLOW" $null 10
        Restore-PowerCfgDcValue $TargetScheme "SUB_BATTERY" "BATLEVELCRIT" $null 5
        Restore-PowerCfgDcValue $TargetScheme "SUB_NONE" "F15576E8-98B7-4186-B944-EAFA664402D9" $null 2
    }
    & powercfg /setactive $TargetScheme 2>$null | Out-Null
} else {
    Restore-PowerCfgDcValue "SCHEME_CURRENT" "SUB_PROCESSOR" "PROCTHROTTLEMAX" $null 100
    Restore-PowerCfgDcValue "SCHEME_CURRENT" "SUB_PROCESSOR" "be337238-0d82-4146-a960-4f3749d470c7" $null 2
    Restore-PowerCfgDcValue "SCHEME_CURRENT" "SUB_BATTERY" "BATLEVELLOW" $null 10
    Restore-PowerCfgDcValue "SCHEME_CURRENT" "SUB_BATTERY" "BATLEVELCRIT" $null 5
    Restore-PowerCfgDcValue "SCHEME_CURRENT" "SUB_NONE" "F15576E8-98B7-4186-B944-EAFA664402D9" $null 2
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
