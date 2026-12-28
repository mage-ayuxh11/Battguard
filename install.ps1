#Requires -RunAsAdministrator
$ErrorActionPreference = "Stop"

Write-Host "Installing BattGuard for Windows..." -ForegroundColor Cyan

$Repo = if ($env:BATTGUARD_REPO) { $env:BATTGUARD_REPO } else { "mage-ayuxh11/Battguard" }
$Ref = if ($env:BATTGUARD_REF) { $env:BATTGUARD_REF } else { "v2.0.1" }
$RawBase = "https://raw.githubusercontent.com/$Repo/$Ref"

$WindowsFiles = @(
    "windows/bin/battguard.cmd",
    "windows/bin/battguard-run.cmd",
    "windows/config/games.txt",
    "windows/scripts/notify.ps1",
    "windows/scripts/check-ac.ps1",
    "windows/scripts/status.ps1",
    "windows/scripts/battguard-event.ps1",
    "windows/scripts/watch-games.ps1",
    "windows/scripts/battguard-report.ps1"
)

$InstallDir = "$env:ProgramData\BattGuard"
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null

$StageDir = $null
$SrcRoot = $null
if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot "windows\scripts\watch-games.ps1")) -and (Test-Path (Join-Path $PSScriptRoot "windows\scripts\battguard-report.ps1"))) {
    $SrcRoot = $PSScriptRoot
}

function Get-PowerCfgDcValue([string]$SubGroup, [string]$Setting) {
    try {
        $out = & "$env:SystemRoot\System32\powercfg.exe" /query SCHEME_CURRENT $SubGroup $Setting 2>$null
        $hexValues = @()
        foreach ($ln in $out) {
            if ($ln -match "0x([0-9a-fA-F]+)\s*$") {
                $hexValues += [Convert]::ToInt32($Matches[1], 16)
            }
        }
        if ($hexValues.Count -ge 2) {
            return $hexValues[$hexValues.Count - 1]
        }
    } catch {
        Write-Debug "powercfg DC query unavailable"
    }
    return $null
}

function Get-ActivePowerSchemeGuid {
    try {
        $out = & "$env:SystemRoot\System32\powercfg.exe" /getactivescheme 2>$null
        if ($out -match "([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})") {
            return $Matches[1]
        }
    } catch {
        Write-Debug "powercfg DC query unavailable"
    }
    return $null
}

try {
    if (-not $SrcRoot) {
        Write-Host "Fetching BattGuard ($Ref) with SHA256 verification..." -ForegroundColor Cyan
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $StageDir = Join-Path $env:TEMP ("battguard-stage-" + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Force -Path $StageDir | Out-Null

        $SumsPath = Join-Path $StageDir "SHA256SUMS"
        Invoke-WebRequest -Uri "$RawBase/SHA256SUMS" -OutFile $SumsPath -UseBasicParsing

        $ExpectedHashes = @{}
        foreach ($line in Get-Content -Path $SumsPath -Encoding UTF8) {
            if ($line -match "^([0-9a-fA-F]{64})\s+(.+)$") {
                $ExpectedHashes[$Matches[2].Trim()] = $Matches[1].ToLowerInvariant()
            }
        }

        foreach ($rel in $WindowsFiles) {
            if (-not $ExpectedHashes.ContainsKey($rel)) {
                throw "Checksum entry missing for $rel in SHA256SUMS."
            }
            $dest = Join-Path $StageDir ($rel -replace "/", "\")
            $destDir = Split-Path -Parent $dest
            if (-not (Test-Path $destDir)) { New-Item -ItemType Directory -Force -Path $destDir | Out-Null }
            Invoke-WebRequest -Uri "$RawBase/$rel" -OutFile $dest -UseBasicParsing
            $actual = (Get-FileHash -Algorithm SHA256 -Path $dest).Hash.ToLowerInvariant()
            if ($actual -ne $ExpectedHashes[$rel]) {
                throw "SHA256 checksum mismatch for $rel (expected $($ExpectedHashes[$rel]), got $actual)."
            }
        }
        $SrcRoot = $StageDir
    }

    # Snapshot original active power scheme DC values once before BattGuard modifies them
    $BackupPath = Join-Path $InstallDir "power-backup.json"
    if (-not (Test-Path $BackupPath)) {
        $Snapshot = [ordered]@{
            captured_at        = (Get-Date).ToString("o")
            scheme_guid        = Get-ActivePowerSchemeGuid
            procthrottlemax    = Get-PowerCfgDcValue "SUB_PROCESSOR" "PROCTHROTTLEMAX"
            turboboost         = Get-PowerCfgDcValue "SUB_PROCESSOR" "be337238-0d82-4146-a960-4f3749d470c7"
            batlevellow        = Get-PowerCfgDcValue "SUB_BATTERY" "BATLEVELLOW"
            batlevelcrit       = Get-PowerCfgDcValue "SUB_BATTERY" "BATLEVELCRIT"
            modernstandbynet   = Get-PowerCfgDcValue "SUB_NONE" "F15576E8-98B7-4186-B944-EAFA664402D9"
        }
        $Snapshot | ConvertTo-Json -Depth 3 | Set-Content -Path $BackupPath -Encoding UTF8
    }

    # Copy modular scripts, binaries, and config
    Copy-Item -Path (Join-Path $SrcRoot "windows\bin\battguard.cmd") -Destination (Join-Path $InstallDir "battguard.cmd") -Force
    Copy-Item -Path (Join-Path $SrcRoot "windows\bin\battguard-run.cmd") -Destination (Join-Path $InstallDir "battguard-run.cmd") -Force
    if (-not (Test-Path (Join-Path $InstallDir "games.txt"))) {
        Copy-Item -Path (Join-Path $SrcRoot "windows\config\games.txt") -Destination (Join-Path $InstallDir "games.txt") -Force
    }
    foreach ($scriptName in @("notify.ps1", "check-ac.ps1", "status.ps1", "battguard-event.ps1", "watch-games.ps1")) {
        Copy-Item -Path (Join-Path $SrcRoot "windows\scripts\$scriptName") -Destination (Join-Path $InstallDir $scriptName) -Force
    }
    Copy-Item -Path (Join-Path $SrcRoot "windows\scripts\battguard-report.ps1") -Destination (Join-Path $InstallDir "report.ps1") -Force

    # Harden write permissions on ProgramData\BattGuard (Admin/SYSTEM full; Users read/execute only)
    & icacls.exe "$InstallDir" /inheritance:r /grant:r "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-32-545:(OI)(CI)RX" | Out-Null

    # Apply zero-overhead battery power optimizations to the active Windows power scheme
    Write-Host "Applying zero-overhead battery power optimizations..." -ForegroundColor Cyan
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 80 | Out-Null
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR be337238-0d82-4146-a960-4f3749d470c7 0 | Out-Null
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_BATTERY BATLEVELLOW 20 | Out-Null
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_BATTERY BATLEVELCRIT 10 | Out-Null
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_NONE F15576E8-98B7-4186-B944-EAFA664402D9 0 2>$null | Out-Null
    & powercfg /setactive SCHEME_CURRENT | Out-Null

    # Add BattGuard to System PATH
    $CurrentPath = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $PathEntries = @()
    if ($CurrentPath) {
        $PathEntries = @($CurrentPath.Split(';') | Where-Object { $_ -and $_.Trim() -ne "" })
    }
    if ($PathEntries -notcontains $InstallDir) {
        $NewPath = ($PathEntries + $InstallDir) -join ';'
        [Environment]::SetEnvironmentVariable("Path", $NewPath, "Machine")
        $env:Path += ";$InstallDir"
    }

    $InteractiveUser = (Get-CimInstance Win32_ComputerSystem).UserName
    if (-not $InteractiveUser) {
        $InteractiveUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    }

    # Event-driven unplug toast task (Kernel-Power Event ID 105)
    $Action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$InstallDir\battguard-event.ps1`""
    $Principal = New-ScheduledTaskPrincipal -UserId $InteractiveUser -LogonType Interactive -RunLevel Limited
    $Settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 1)

    $CIMTriggerClass = Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace Root/Microsoft/Windows/TaskScheduler
    $EventTrigger = New-CimInstance -CimClass $CIMTriggerClass -ClientOnly
    $EventTrigger.Subscription = "<QueryList><Query Id='0' Path='System'><Select Path='System'>*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and EventID=105]]</Select></Query></QueryList>"
    $EventTrigger.Enabled = $true
    Register-ScheduledTask -TaskName "BattGuardPowerWatcher" -Action $Action -Principal $Principal -Trigger $EventTrigger -Settings $Settings -Force | Out-Null

    # Battery-only game watcher task (RunLevel Limited under interactive desktop user)
    $WatchAction = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$InstallDir\watch-games.ps1`""
    $PowerTrigger = New-CimInstance -CimClass $CIMTriggerClass -ClientOnly
    $PowerTrigger.Enabled = $true
    $PowerTrigger.Subscription = "<QueryList><Query Id='0' Path='System'><Select Path='System'>*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and EventID=105]]</Select></Query></QueryList>"
    $LogonTrigger = New-ScheduledTaskTrigger -AtLogOn -User $InteractiveUser
    $WatchPrincipal = New-ScheduledTaskPrincipal -UserId $InteractiveUser -LogonType Interactive -RunLevel Limited
    $WatchSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Days 365) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName "BattGuard-Watch" -Action $WatchAction -Trigger @($PowerTrigger, $LogonTrigger) -Principal $WatchPrincipal -Settings $WatchSettings -Force | Out-Null
    Start-ScheduledTask -TaskName "BattGuard-Watch" -ErrorAction SilentlyContinue

    $Vendor = (Get-CimInstance Win32_ComputerSystem).Manufacturer
    Write-Host ""
    Write-Host "BattGuard installed successfully (0% overhead on AC; 3s watcher only on battery)." -ForegroundColor Green
    Write-Host "Tip for 80% Charge Limit on ${Vendor}:" -ForegroundColor Yellow
    switch -Wildcard ($Vendor) {
        "*Lenovo*" { Write-Host "  Enable 'Conservation Mode' in Lenovo Vantage." }
        "*ASUS*"   { Write-Host "  Enable 'Battery Health Charging (80%)' in MyASUS or G-Helper." }
        "*Dell*"   { Write-Host "  Set 'Primarily AC Use' or Custom 80% in Dell Power Manager / BIOS." }
        "*MSI*"    { Write-Host "  Enable 'Balanced (80%)' in MSI Center -> Battery Master." }
        "*HP*"     { Write-Host "  Enable 'Adaptive Battery Optimizer' in BIOS (F10 at boot)." }
        "*Acer*"   { Write-Host "  Enable 'Battery Charge Limit (80%)' in Acer Care Center." }
        default    { Write-Host "  Check your laptop BIOS or manufacturer app for an 80% Charge Limit option." }
    }
    Write-Host ""
    Write-Host "Run 'battguard report --open' anytime for your offline HTML battery ledger." -ForegroundColor Cyan
} finally {
    if ($StageDir -and (Test-Path $StageDir)) {
        Remove-Item -Path $StageDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
