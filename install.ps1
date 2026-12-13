#Requires -RunAsAdministrator
$ErrorActionPreference = "Stop"

Write-Host "Installing BattGuard for Windows..." -ForegroundColor Cyan

$InstallDir = "$env:ProgramData\BattGuard"
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null

# 1. Editable list of game process names for mid-game unplug alerts
$DefaultGames = @(
    "cs2"
    "dota2"
    "VALORANT-Win64-Shipping"
    "GenshinImpact"
    "Client-Win64-Shipping"
    "ZenlessZoneZero"
    "GTA5"
    "Cyberpunk2077"
    "eldenring"
    "r5apex"
    "FortniteClient-Win64-Shipping"
    "Minecraft.Windows"
    "javaw"
    "mGBA"
    "retroarch"
    "pcsx2"
    "rpcs3"
    "dolphin"
    "PPSSPPWindows64"
)
if (-not (Test-Path "$InstallDir\games.txt")) {
    Set-Content -Path "$InstallDir\games.txt" -Value $DefaultGames -Encoding UTF8
}

# 2. Native Windows Toast notification helper
$NotifyHelper = @'
function Show-BattGuardToast {
    param([string]$Title, [string]$Message)
    try {
        [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
        [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
        $SafeTitle = [System.Security.SecurityElement]::Escape($Title)
        $SafeMsg   = [System.Security.SecurityElement]::Escape($Message)
        $XmlStr = "<toast><visual><binding template='ToastGeneric'><text>$SafeTitle</text><text>$SafeMsg</text></binding></visual></toast>"
        $Xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $Xml.LoadXml($XmlStr)
        $Toast = [Windows.UI.Notifications.ToastNotification]::new($Xml)
        $AppId = "{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe"
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($AppId).Show($Toast)
    } catch {
        Add-Type -AssemblyName PresentationFramework -ErrorAction SilentlyContinue
        [System.Windows.MessageBox]::Show($Message, $Title, "OK", "Warning") | Out-Null
    }
}
'@
Set-Content -Path "$InstallDir\notify.ps1" -Value $NotifyHelper

# 3. AC check script used by battguard-run.cmd
$CheckAcScript = @'
. "$env:ProgramData\BattGuard\notify.ps1"
$Batteries = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)
if ($Batteries.Count -eq 0) { exit 0 }

# BatteryStatus 1 = Discharging (On Battery)
Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
$PowerLine = [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus
$IsDischarging = @($Batteries | Where-Object { $_.BatteryStatus -eq 1 }).Count -gt 0
if ($PowerLine -eq "Offline" -or $IsDischarging) {
    Add-Type -AssemblyName PresentationFramework -ErrorAction SilentlyContinue
    $Choice = [System.Windows.MessageBox]::Show("AC Charger is UNPLUGGED! Plug in your adapter first to protect your battery.`n`nDo you want to play on battery anyway?", "BattGuard: On Battery Power", "YesNo", "Warning", "No")
    if ($Choice -ne "Yes") { exit 1 }
}
exit 0
'@
Set-Content -Path "$InstallDir\check-ac.ps1" -Value $CheckAcScript -Encoding UTF8

# 4. Game-on-Battery wrapper (battguard-run.cmd)
$RunWrapper = @'
@echo off
setlocal EnableDelayedExpansion
if "%~1"=="" (
    echo Usage: battguard-run [--force] ^<command^>
    exit /b 1
)
if /i "%~1"=="--force" (
    shift
    if "%~1"=="" (
        echo Usage: battguard-run [--force] ^<command^>
        exit /b 1
    )
    set "ARGS="
    :loop
    if "%~1"=="" goto :run_forced
    set "ARGS=!ARGS! %1"
    shift
    goto :loop
    :run_forced
    !ARGS!
    exit /b %ERRORLEVEL%
)
powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%ProgramData%\BattGuard\check-ac.ps1"
if errorlevel 1 exit /b 1
%*
exit /b %ERRORLEVEL%
'@
Set-Content -Path "$InstallDir\battguard-run.cmd" -Value $RunWrapper -Encoding Ascii

# 5. Status CLI (battguard.cmd + status.ps1)
$StatusScript = @'
$Battery = Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $Battery) {
    Write-Host "No battery detected on this system."
    exit 0
}
$StatusMap = @{ 1 = "Discharging"; 2 = "AC Connected"; 3 = "Fully Charged"; 6 = "Charging" }
$StatusText = if ($StatusMap.ContainsKey([int]$Battery.BatteryStatus)) { $StatusMap[[int]$Battery.BatteryStatus] } else { "Status $($Battery.BatteryStatus)" }

$Health = "N/A"
$StaticData = Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -ErrorAction SilentlyContinue | Select-Object -First 1
$FullData   = Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue | Select-Object -First 1
if ($StaticData -and $FullData -and $StaticData.DesignedCapacity -gt 0) {
    $Pct = [math]::Round(($FullData.FullChargedCapacity / $StaticData.DesignedCapacity) * 100, 1)
    $Health = "$Pct%"
}

$Cycles = "N/A"
$CycleData = Get-CimInstance -Namespace root\wmi -ClassName BatteryCycleCount -ErrorAction SilentlyContinue | Select-Object -First 1
if ($CycleData -and $CycleData.CycleCount -gt 0) {
    $Cycles = "$($CycleData.CycleCount)"
}

function Get-PowerCfgDcHex([string]$SubGroup, [string]$Setting) {
    $out = & powercfg /query SCHEME_CURRENT $SubGroup $Setting 2>$null
    foreach ($ln in $out) {
        if ($ln -match "Current DC Power Setting Index:\s*0x([0-9a-fA-F]+)") {
            return [Convert]::ToInt32($Matches[1], 16)
        }
    }
    return $null
}

$DcCap = Get-PowerCfgDcHex "SUB_PROCESSOR" "PROCTHROTTLEMAX"
$DcCapText = if ($null -ne $DcCap) { "DC CPU Cap: $DcCap%" } else { "Managed by Windows" }
$DcBoostVal = Get-PowerCfgDcHex "SUB_PROCESSOR" "be337238-0d82-4146-a960-4f3749d470c7"
$BoostMap = @{ 0 = "Disabled"; 1 = "Enabled"; 2 = "Aggressive"; 3 = "Efficient Enabled"; 4 = "Efficient Aggressive" }
$BoostText = if ($null -ne $DcBoostVal -and $BoostMap.ContainsKey($DcBoostVal)) { "DC $($BoostMap[$DcBoostVal])" } else { "Unknown" }

$Vendor = (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).Manufacturer
Write-Host "=== BattGuard Battery Report ===" -ForegroundColor Cyan
Write-Host "Power Status:   $StatusText"
Write-Host "Current Charge: $($Battery.EstimatedChargeRemaining)%"
Write-Host "Battery Health: $Health"
Write-Host "Cycle Count:    $Cycles"
Write-Host "Power Cap:      $DcCapText (OEM BIOS Care on $Vendor)"
Write-Host "CPU Boost:      $BoostText"
Write-Host "Vendor:         $Vendor"
'@
Set-Content -Path "$InstallDir\status.ps1" -Value $StatusScript -Encoding UTF8

$CliCmd = @'
@echo off
if "%~1"=="" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%ProgramData%\BattGuard\status.ps1"
    exit /b %ERRORLEVEL%
)
if /I "%~1"=="status" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%ProgramData%\BattGuard\status.ps1"
    exit /b %ERRORLEVEL%
)
if /I "%~1"=="report" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%ProgramData%\BattGuard\report.ps1" %2 %3 %4 %5 %6 %7 %8 %9
    exit /b %ERRORLEVEL%
)
echo Usage: battguard [status ^| report [--open] [--out PATH] [--json]]
exit /b 1
'@
Set-Content -Path "$InstallDir\battguard.cmd" -Value $CliCmd -Encoding Ascii

# 6. Event-triggered unplug handler (Kernel-Power Event ID 105)
$EventScript = @'
. "$env:ProgramData\BattGuard\notify.ps1"
$Batteries = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)
if ($Batteries.Count -eq 0) { exit 0 }

$IsDischarging = @($Batteries | Where-Object { $_.BatteryStatus -eq 1 }).Count -gt 0
if ($IsDischarging) {
    $GameNames = Get-Content "$env:ProgramData\BattGuard\games.txt" -ErrorAction SilentlyContinue | ForEach-Object { $_.Trim() -replace "\.exe$", "" } | Where-Object { $_ -ne "" -and -not $_.StartsWith("#") }
    $RunningGames = if ($GameNames) { Get-Process -Name $GameNames -ErrorAction SilentlyContinue } else { $null }
    if ($RunningGames) {
        Show-BattGuardToast -Title "BattGuard: Charger Unplugged While Gaming!" -Message "Plug in your charger immediately to prevent battery voltage sag and heat wear."
    } else {
        Show-BattGuardToast -Title "BattGuard: On Battery Power" -Message "Battery protections active (CPU boost disabled & capped at 80%)."
    }
}
'@
Set-Content -Path "$InstallDir\battguard-event.ps1" -Value $EventScript -Encoding UTF8

# 7. Apply zero-overhead battery protections to the active Windows power scheme (works on Modern Standby too)
Write-Host "Applying zero-overhead battery power optimizations..." -ForegroundColor Cyan
# Cap max CPU state on battery to 80%
powercfg /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 80 | Out-Null
# Disable CPU Turbo Boost on battery (0 = Disabled)
powercfg /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR be337238-0d82-4146-a960-4f3749d470c7 0 | Out-Null
# Prevent deep discharge: Low battery at 20%, Critical battery at 10%
powercfg /setdcvalueindex SCHEME_CURRENT SUB_BATTERY BATLEVELLOW 20 | Out-Null
powercfg /setdcvalueindex SCHEME_CURRENT SUB_BATTERY BATLEVELCRIT 10 | Out-Null
# Disable network connectivity in Modern Standby on battery (prevents backpack overheating)
powercfg /setdcvalueindex SCHEME_CURRENT SUB_NONE F15576E8-98B7-4186-B944-EAFA664402D9 0 2>$null | Out-Null
powercfg /setactive SCHEME_CURRENT | Out-Null

# 8. Add BattGuard to System PATH so 'battguard' and 'battguard-run' work everywhere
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

# 9. Register event-driven Scheduled Task (ONLY fires on AC/DC switch - Event ID 105)
$InteractiveUser = (Get-CimInstance Win32_ComputerSystem).UserName
if (-not $InteractiveUser) {
    $InteractiveUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
}

$Action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$InstallDir\battguard-event.ps1`""
$Principal = New-ScheduledTaskPrincipal -UserId $InteractiveUser -LogonType Interactive -RunLevel Limited
$Settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 1)

$CIMTriggerClass = Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace Root/Microsoft/Windows/TaskScheduler
$EventTrigger = New-CimInstance -CimClass $CIMTriggerClass -ClientOnly
$EventTrigger.Subscription = "<QueryList><Query Id='0' Path='System'><Select Path='System'>*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and EventID=105]]</Select></Query></QueryList>"
$EventTrigger.Enabled = $true

Register-ScheduledTask -TaskName "BattGuardPowerWatcher" -Action $Action -Principal $Principal -Trigger $EventTrigger -Settings $Settings -Force | Out-Null

# 10. Vendor-specific 80% charge cap guidance (Windows has no universal OS charge-limit API)
$Vendor = (Get-CimInstance Win32_ComputerSystem).Manufacturer
Write-Host ""
Write-Host "BattGuard installed successfully!" -ForegroundColor Green
Write-Host "Tip for 80% Charge Limit on $Vendor:" -ForegroundColor Yellow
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
Write-Host "Restart any open terminals or Steam so 'battguard-run' is recognized." -ForegroundColor Cyan


# --- BattGuard Automatic Battery-Only Game Watcher ---

$WatchScript = @'
Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, "Local\BattGuardWatch", [ref]$createdNew)
if (-not $createdNew) {
    $mutex.Dispose()
    exit 0
}

function Test-OnBattery {
    return ([System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -eq "Offline")
}

if (-not (Test-OnBattery)) {
    try { $mutex.ReleaseMutex() } catch {}
    $mutex.Dispose()
    exit 0
}

$GamesFile = Join-Path $env:ProgramData "BattGuard\games.txt"
$GameDirs = @("\steamapps\common\", "\Epic Games\", "\Riot Games\", "\GOG Galaxy\Games\", "\XboxGames\", "\Genshin Impact\", "\Wuthering Waves\")
$Ignore = @(
    "steam", "steamwebhelper", "epicgameslauncher", "crashreportclient",
    "unitycrashhandler64", "unitycrashhandler32", "unrealcefsubprocess",
    "easyanticheat", "easyanticheat_eos", "beservice", "battleye",
    "vcredist_x64", "vcredist_x86", "dxsetup", "dotnet",
    "zfgamebrowser", "hyp", "launcher", "eosoverlayrenderer-win64-shipping",
    "eosoverlayrenderer-win32-shipping", "unins000", "setup", "updater"
)
$Allowed = New-Object System.Collections.Generic.HashSet[string]

function Get-CustomGames {
    $set = New-Object System.Collections.Generic.HashSet[string]
    if (Test-Path $GamesFile) {
        foreach ($line in Get-Content $GamesFile -ErrorAction SilentlyContinue) {
            $t = $line.Trim().ToLower() -replace "\.exe$", ""
            if ($t -and -not $t.StartsWith("#")) { [void]$set.Add($t) }
        }
    }
    return $set
}

try {
    while (Test-OnBattery) {
        $custom = Get-CustomGames
        $matches = @()
        foreach ($proc in Get-Process -ErrorAction SilentlyContinue) {
            $pname = $proc.ProcessName.ToLower()
            if ($Ignore -contains $pname -or $Allowed.Contains($pname)) { continue }
            $isGame = $custom.Contains($pname)
            if (-not $isGame) {
                try {
                    $ppath = $proc.Path
                    if ($ppath) {
                        foreach ($d in $GameDirs) {
                            if ($ppath.IndexOf($d, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $isGame = $true; break }
                        }
                    }
                } catch {}
            }
            if ($isGame) { $matches += $proc }
        }
        if ($matches.Count -gt 0) {
            $target = $matches[0]
            $targetKey = $target.ProcessName.ToLower()
            $msg = "AC Charger is UNPLUGGED! ($($target.ProcessName))`n`nPlug in your adapter first to protect your battery.`n`nClick YES to Play on Battery Anyway, or NO to Close the Game."
            $choice = [System.Windows.Forms.MessageBox]::Show($msg, "BattGuard: Gaming on Battery", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning, [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
            if ($choice -eq [System.Windows.Forms.DialogResult]::Yes) {
                [void]$Allowed.Add($targetKey)
            } else {
                foreach ($m in @($matches | Where-Object { $_.ProcessName.ToLower() -eq $targetKey })) {
                    Stop-Process -Id $m.Id -Force -ErrorAction SilentlyContinue
                }
            }
        }
        Start-Sleep -Seconds 2
    }
} finally {
    try { $mutex.ReleaseMutex() } catch {}
    $mutex.Dispose()
}
'@

Set-Content -Path "$InstallDir\watch-games.ps1" -Value $WatchScript -Encoding UTF8

$CurrentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$WatchAction = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$InstallDir\watch-games.ps1`""
$CIMTriggerClass = Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace Root/Microsoft/Windows/TaskScheduler
$PowerTrigger = New-CimInstance -CimClass $CIMTriggerClass -ClientOnly
$PowerTrigger.Enabled = $true
$PowerTrigger.Subscription = "<QueryList><Query Id='0' Path='System'><Select Path='System'>*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and EventID=105]]</Select></Query></QueryList>"
$LogonTrigger = New-ScheduledTaskTrigger -AtLogOn -User $CurrentUser
$WatchPrincipal = New-ScheduledTaskPrincipal -UserId $CurrentUser -LogonType Interactive -RunLevel Highest
$WatchSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Days 365) -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName "BattGuard-Watch" -Action $WatchAction -Trigger @($PowerTrigger, $LogonTrigger) -Principal $WatchPrincipal -Settings $WatchSettings -Force | Out-Null
Start-ScheduledTask -TaskName "BattGuard-Watch" -ErrorAction SilentlyContinue

Write-Host "BattGuard automatic battery-only game watcher enabled (0% overhead on AC)."

# 10. Offline HTML Battery Ledger Report (parses native Windows powercfg XML history)
$LocalReport = if ($PSScriptRoot) { Join-Path $PSScriptRoot "battguard-report.ps1" } else { "" }
if ($LocalReport -and (Test-Path $LocalReport)) {
    Copy-Item -Path $LocalReport -Destination "$InstallDir\report.ps1" -Force
} elseif (Test-Path ".\battguard-report.ps1") {
    Copy-Item -Path ".\battguard-report.ps1" -Destination "$InstallDir\report.ps1" -Force
} else {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri "https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/battguard-report.ps1" -OutFile "$InstallDir\report.ps1" -UseBasicParsing
}
Write-Host "BattGuard HTML diagnostic report ready. Run: battguard report --open" -ForegroundColor Cyan
