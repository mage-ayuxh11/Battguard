Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, "Local\BattGuardWatch", [ref]$createdNew)
if (-not $createdNew) {
    $mutex.Dispose()
    exit 0
}

function Test-OnBattery {
    return ([System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -eq "Offline")
}

function Show-CenteredTopmostPrompt {
    param(
        [string]$Message,
        [string]$Title
    )
    $area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $owner = New-Object System.Windows.Forms.Form
    $owner.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
    $owner.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $owner.Size = New-Object System.Drawing.Size(1, 1)
    $owner.Location = New-Object System.Drawing.Point(
        [int]($area.Left + ($area.Width / 2)),
        [int]($area.Top + ($area.Height / 2))
    )
    $owner.ShowInTaskbar = $false
    $owner.Opacity = 0.0
    $owner.TopMost = $true
    try {
        $owner.Show()
        $owner.Activate()
        return [System.Windows.Forms.MessageBox]::Show(
            $owner,
            $Message,
            $Title,
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning,
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2
        )
    } finally {
        $owner.Close()
        $owner.Dispose()
    }
}

if (-not (Test-OnBattery)) {
    try { $mutex.ReleaseMutex() } catch { Write-Debug "Mutex already released" }
    $mutex.Dispose()
    exit 0
}

$GamesFile = Join-Path $env:ProgramData "BattGuard\games.txt"
$GameDirs = @("\steamapps\common\", "\Epic Games\", "\Riot Games\", "\GOG Galaxy\Games\", "\XboxGames\", "\Genshin Impact\", "\Wuthering Waves\")
$Ignore = @(
    "steam", "steamwebhelper", "epicgameslauncher", "epicwebhelper",
    "crashreportclient", "crashhandler", "unitycrashhandler64", "unitycrashhandler32",
    "unrealcefsubprocess", "easyanticheat", "easyanticheat_eos", "beservice", "battleye",
    "vgc", "vgtray", "vcredist_x64", "vcredist_x86", "dxsetup", "dotnet",
    "zfgamebrowser", "hyp", "nadare", "nadarelauncher", "launcher",
    "eosoverlayrenderer-win64-shipping", "eosoverlayrenderer-win32-shipping",
    "unins000", "setup", "updater",
    "wallpaper_engine", "wallpaper32", "wallpaper64",
    "losslessscaling", "soundpad", "borderlessgaming", "obs64", "blender"
)
$Allowed = New-Object System.Collections.Generic.HashSet[string]

function Get-CustomGameList {
    $set = New-Object System.Collections.Generic.HashSet[string]
    if (Test-Path $GamesFile) {
        foreach ($line in Get-Content $GamesFile -ErrorAction SilentlyContinue) {
            $t = $line.Trim().ToLower() -replace "\.exe$", ""
            if ($t -and -not $t.StartsWith("#")) { [void]$set.Add($t) }
        }
    }
    return $set
}

function Test-MinecraftJavaProcess([int]$ProcessId) {
    try {
        $cimProc = Get-CimInstance Win32_Process -Filter "ProcessId = $ProcessId" -ErrorAction SilentlyContinue
        if ($cimProc -and $cimProc.CommandLine -and ($cimProc.CommandLine -match "(?i)minecraft|lwjgl|mojang")) {
            return $true
        }
    } catch {
        Write-Debug "CIM CommandLine query unavailable"
    }
    return $false
}

try {
    while (Test-OnBattery) {
        $custom = Get-CustomGameList
        $gameMatches = @()
        foreach ($proc in Get-Process -ErrorAction SilentlyContinue) {
            $pname = $proc.ProcessName.ToLower()
            if ($Ignore -contains $pname -or $Allowed.Contains($pname)) { continue }
            $isGame = $false
            if ($pname -eq "javaw") {
                $isGame = Test-MinecraftJavaProcess -ProcessId $proc.Id
            } elseif ($custom.Contains($pname)) {
                $isGame = $true
            }
            if (-not $isGame -and $pname -ne "javaw") {
                try {
                    $ppath = $proc.Path
                    if ($ppath) {
                        foreach ($d in $GameDirs) {
                            if ($ppath.IndexOf($d, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $isGame = $true; break }
                        }
                    }
                } catch {
                    Write-Debug "Process path inaccessible"
                }
            }
            if ($isGame) { $gameMatches += $proc }
        }
        if ($gameMatches.Count -gt 0) {
            $target = $gameMatches[0]
            $targetKey = $target.ProcessName.ToLower()
            $msg = "AC Charger is UNPLUGGED! ($($target.ProcessName))`n`nPlug in your adapter first to protect your battery.`n`nClick YES to Play on Battery Anyway, or NO to Close the Game."
            $choice = Show-CenteredTopmostPrompt -Message $msg -Title "BattGuard: Gaming on Battery"
            if ($choice -eq [System.Windows.Forms.DialogResult]::Yes) {
                [void]$Allowed.Add($targetKey)
            } elseif (Test-OnBattery) {
                foreach ($m in @($gameMatches | Where-Object { $_.ProcessName.ToLower() -eq $targetKey })) {
                    try {
                        $null = $m.CloseMainWindow()
                        if (-not $m.WaitForExit(2000)) {
                            $m.Kill()
                        }
                    } catch {
                        Write-Debug "Target process already exited"
                    }
                }
            }
        }
        Start-Sleep -Seconds 3
    }
} finally {
    try { $mutex.ReleaseMutex() } catch { Write-Debug "Mutex already released" }
    $mutex.Dispose()
}
