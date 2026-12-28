# BattGuard Offline Battery Ledger Report (Windows PowerShell 5.1+)
$ErrorActionPreference = "Stop"
$Inv = [System.Globalization.CultureInfo]::InvariantCulture
$NumStyle = [System.Globalization.NumberStyles]::Any

$OpenBrowser = $false
$JsonMode = $false
$OutPath = ""
for ($i = 0; $i -lt $args.Count; $i++) {
    $arg = "$($args[$i])".ToLower()
    if ($arg -eq "--open" -or $arg -eq "-open") {
        $OpenBrowser = $true
    } elseif ($arg -eq "--json" -or $arg -eq "-json") {
        $JsonMode = $true
    } elseif ($arg -eq "--help" -or $arg -eq "-h" -or $arg -eq "-help") {
        Write-Host "Usage: battguard report [--open] [--out PATH] [--json]"
        exit 0
    } elseif ($arg -eq "--out" -or $arg -eq "-out") {
        if ($i + 1 -ge $args.Count) {
            Write-Error "Missing path argument for --out."
            exit 1
        }
        $OutPath = "$($args[$i + 1])"
        $i++
    } else {
        Write-Error "Unknown argument: $($args[$i]). Use --open, --out PATH, or --json."
        exit 1
    }
}

if ([string]::IsNullOrWhiteSpace($OutPath)) {
    $OutDir = Join-Path $env:LOCALAPPDATA "BattGuard"
    if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
    $OutPath = Join-Path $OutDir "battery-report.html"
} else {
    $OutPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutPath)
    $ParentDir = Split-Path -Parent $OutPath
    if ($ParentDir -and -not (Test-Path $ParentDir)) { New-Item -ItemType Directory -Path $ParentDir -Force | Out-Null }
}

function Format-HtmlText([string]$s) {
    if ($null -eq $s) { return "" }
    return [System.Net.WebUtility]::HtmlEncode($s)
}

function Format-Metric([object]$val, [string]$suffix = "", [int]$dec = 1) {
    if ($null -eq $val) { return "—" }
    return ([double]$val).ToString("F$dec", $Inv) + $suffix
}

function Format-SvgCoord([double]$val) {
    return $val.ToString("F1", $Inv)
}

function ConvertFrom-IsoDuration([string]$iso) {
    if ([string]::IsNullOrWhiteSpace($iso)) { return 0.0 }
    try {
        $ts = [System.Xml.XmlConvert]::ToTimeSpan($iso)
        return [double]$ts.TotalHours
    } catch {
        return 0.0
    }
}

# 1. Generate and parse native Windows powercfg XML report (or optional mock XML in CI)
$TempXml = Join-Path $env:TEMP ("battguard-xml-" + [guid]::NewGuid().ToString("N") + ".xml")
$XmlDoc = $null
try {
    $MockXml = $env:BATTGUARD_MOCK_XML
    if ($MockXml -and (Test-Path $MockXml)) {
        Copy-Item -Path $MockXml -Destination $TempXml -Force
    } else {
        & "$env:SystemRoot\System32\powercfg.exe" /batteryreport /xml /output "$TempXml" 2>&1 | Out-Null
    }
    if (Test-Path $TempXml) {
        [xml]$XmlDoc = Get-Content -Path $TempXml -Raw -Encoding UTF8
    }
} catch {
    Write-Debug "powercfg batteryreport XML unavailable"
} finally {
    if (Test-Path $TempXml) { Remove-Item -Path $TempXml -Force -ErrorAction SilentlyContinue }
}

# 2. Gather live hardware & OS metadata
$NowStr = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss", $Inv)
$CS = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
$OS = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
$WinBat = Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1

$HostModel = $env:COMPUTERNAME
if ($CS -and $CS.Model) {
    $HostModel = $CS.Model.Trim()
    if ($CS.Manufacturer -and ($HostModel.ToLower() -notlike "*$($CS.Manufacturer.Trim().ToLower())*")) {
        $HostModel = "$($CS.Manufacturer.Trim()) $HostModel"
    }
}
$OsInfo = "Windows"
if ($OS) {
    $OsInfo = "$($OS.Caption.Trim()) · Build $($OS.BuildNumber)"
}

$ChargePct = $null
$AcOnline = $true
$StatusText = "Unknown"
if ($WinBat) {
    if ($null -ne $WinBat.EstimatedChargeRemaining) { $ChargePct = [double]$WinBat.EstimatedChargeRemaining }
    $bs = [int]$WinBat.BatteryStatus
    if ($bs -eq 1) { $AcOnline = $false; $StatusText = "Discharging" }
    elseif ($bs -eq 2) { $AcOnline = $true; $StatusText = "AC Connected" }
    elseif ($bs -in 3, 6, 7, 8, 9) { $AcOnline = $true; $StatusText = "Charging" }
    else { $AcOnline = $true; $StatusText = "Full" }
}

# 3. Extract battery specs + history from XML (fallback to WMI if XML unavailable)
$BatId = "N/A"
$BatMfr = "—"
$BatModel = "—"
$BatChem = "—"
$DesignMwh = $null
$FullMwh = $null
$Cycles = $null
$Daily = @()
$RecentPts = @()

if ($XmlDoc -and $XmlDoc.BatteryReport) {
    $Rep = $XmlDoc.BatteryReport
    $BatNode = @($Rep.Batteries.Battery) | Where-Object { $null -ne $_ } | Select-Object -First 1
    if ($BatNode) {
        if ($BatNode.Id) { $BatId = "$($BatNode.Id)".Trim() }
        if ($BatNode.Manufacturer) { $BatMfr = "$($BatNode.Manufacturer)".Trim() }
        if ($BatNode.Name) { $BatModel = "$($BatNode.Name)".Trim() }
        elseif ($BatId -ne "N/A") { $BatModel = $BatId }
        if ($BatNode.Chemistry) { $BatChem = "$($BatNode.Chemistry)".Trim() }
        $tmpD = 0.0; $tmpF = 0.0; $tmpC = 0
        if ([double]::TryParse("$($BatNode.DesignCapacity)", $NumStyle, $Inv, [ref]$tmpD) -and $tmpD -gt 0) { $DesignMwh = $tmpD }
        if ([double]::TryParse("$($BatNode.FullChargeCapacity)", $NumStyle, $Inv, [ref]$tmpF) -and $tmpF -gt 0) { $FullMwh = $tmpF }
        if ([int]::TryParse("$($BatNode.CycleCount)", $NumStyle, $Inv, [ref]$tmpC) -and $tmpC -gt 0) { $Cycles = $tmpC }
    }

    $HistEntries = @($Rep.History.HistoryEntry) | Where-Object { $null -ne $_ }
    foreach ($h in $HistEntries) {
        $dRaw = if ($h.LocalStartDate) { "$($h.LocalStartDate)" } else { "$($h.StartDate)" }
        $dParsed = [datetime]::MinValue
        if ([datetime]::TryParse($dRaw, $Inv, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$dParsed)) {
            $day = $dParsed.ToString("yyyy-MM-dd", $Inv)
        } elseif ($dRaw.Length -ge 10 -and $dRaw.Substring(0, 10) -match '^\d{4}-\d{2}-\d{2}$') {
            $day = $dRaw.Substring(0, 10)
        } else {
            continue
        }
        $fc = 0.0; $dc = 0.0
        [void][double]::TryParse("$($h.FullChargeCapacity)", $NumStyle, $Inv, [ref]$fc)
        [void][double]::TryParse("$($h.DesignCapacity)", $NumStyle, $Inv, [ref]$dc)
        if ($dc -le 0 -and $DesignMwh) { $dc = $DesignMwh }
        if ($fc -gt 0 -and $dc -gt 0) {
            $hp = [Math]::Round(($fc / $dc) * 100.0, 2)
            $Daily += [PSCustomObject]@{
                Day = $day
                Health = $hp
                Wh = $fc / 1000.0
                AcHrs = ConvertFrom-IsoDuration "$($h.ActiveAcTime)"
                DcHrs = ConvertFrom-IsoDuration "$($h.ActiveDcTime)"
            }
        }
    }

    $RecentEntries = @($Rep.RecentUsage.UsageEntry) | Where-Object { $null -ne $_ }
    foreach ($u in $RecentEntries) {
        $tsRaw = if ($u.LocalTimestamp) { "$($u.LocalTimestamp)" } else { "$($u.Timestamp)" }
        $dtVal = [datetime]::MinValue
        if (-not [datetime]::TryParse($tsRaw, $Inv, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$dtVal)) { continue }
        $cc = 0.0; $ufc = 0.0
        [void][double]::TryParse("$($u.ChargeCapacity)", $NumStyle, $Inv, [ref]$cc)
        [void][double]::TryParse("$($u.FullChargeCapacity)", $NumStyle, $Inv, [ref]$ufc)
        if ($ufc -le 0 -and $FullMwh) { $ufc = $FullMwh }
        if ($ufc -gt 0 -and $cc -ge 0) {
            $pct = [Math]::Min(100.0, [Math]::Max(0.0, ($cc / $ufc) * 100.0))
            $isAc = ("$($u.Ac)" -eq "1")
            $RecentPts += [PSCustomObject]@{
                Dt = $dtVal
                Pct = $pct
                State = if ($isAc) { "AC" } else { "discharging" }
                EntryType = "$($u.EntryType)"
                Ac = $isAc
            }
        }
    }
}

# Fallback to WMI root\wmi if XML missed capacities or cycles
if (-not $DesignMwh -or -not $FullMwh) {
    try {
        $Static = Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -ErrorAction Stop | Select-Object -First 1
        $FullData = Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction Stop | Select-Object -First 1
        if ($Static.DesignedCapacity -gt 0) { $DesignMwh = [double]$Static.DesignedCapacity }
        if ($FullData.FullChargedCapacity -gt 0) { $FullMwh = [double]$FullData.FullChargedCapacity }
    } catch {
        Write-Debug "WMI battery capacity unavailable"
    }
}
if ($null -eq $Cycles) {
    try {
        $CycWmi = Get-CimInstance -Namespace root\wmi -ClassName BatteryCycleCount -ErrorAction Stop | Select-Object -First 1
        if ($CycWmi -and $CycWmi.CycleCount -gt 0) { $Cycles = [int]$CycWmi.CycleCount }
    } catch {
        Write-Debug "WMI cycle count unavailable"
    }
}
if (-not $WinBat -and -not $DesignMwh -and -not $FullMwh) {
    $StatusText = "No Battery"
    $AcOnline = $true
} elseif ($BatId -eq "N/A" -and ($WinBat -or $DesignMwh -or $FullMwh)) {
    $BatId = "BAT0"
}

# Live voltage & draw rate from WMI BatteryStatus
$DrawW = $null
$VoltV = $null
try {
    $LiveWmi = Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus -ErrorAction Stop | Select-Object -First 1
    if ($LiveWmi) {
        if ($LiveWmi.Voltage -gt 0) { $VoltV = [double]$LiveWmi.Voltage / 1000.0 }
        if ($LiveWmi.DischargeRate -gt 0) { $DrawW = [double]$LiveWmi.DischargeRate / 1000.0 }
        elseif ($LiveWmi.ChargeRate -gt 0) { $DrawW = [double]$LiveWmi.ChargeRate / 1000.0 }
    }
} catch {
    Write-Debug "WMI live battery status unavailable"
}

$DesignWh = if ($DesignMwh) { $DesignMwh / 1000.0 } else { $null }
$FullWh = if ($FullMwh) { $FullMwh / 1000.0 } else { $null }
$HealthPct = if ($FullMwh -and $DesignMwh -and $DesignMwh -gt 0) { [Math]::Round(($FullMwh / $DesignMwh) * 100.0, 1) } else { $null }
$WearPct = if ($null -ne $HealthPct) { [Math]::Round([Math]::Max(0.0, 100.0 - $HealthPct), 1) } else { $null }
$LostWh = if ($DesignWh -and $FullWh) { [Math]::Round([Math]::Max(0.0, $DesignWh - $FullWh), 1) } else { $null }

# Deduplicate daily history by date and append today's baseline if missing
$ByDay = @{}
foreach ($d in $Daily) { $ByDay[$d.Day] = $d }
$TodayKey = (Get-Date).ToString("yyyy-MM-dd", $Inv)
if ($HealthPct -and $FullWh -and -not $ByDay.ContainsKey($TodayKey)) {
    $ByDay[$TodayKey] = [PSCustomObject]@{ Day = $TodayKey; Health = $HealthPct; Wh = $FullWh; AcHrs = 0.0; DcHrs = 0.0 }
}
$DailySorted = @($ByDay.Keys | Sort-Object | ForEach-Object { $ByDay[$_] })

# Health tone
$HealthTone = "neutral"; $HealthTag = "Unknown"
if ($null -ne $HealthPct) {
    if ($HealthPct -ge 85.0) { $HealthTone = "good"; $HealthTag = "Healthy" }
    elseif ($HealthPct -ge 70.0) { $HealthTone = "warn"; $HealthTag = "Moderate Wear" }
    else { $HealthTone = "bad"; $HealthTag = "Service Soon" }
}

# Live powercfg DC processor cap & boost state (no hardcoded assumptions)
function Get-PowerCfgDcSetting([string]$SubGroup, [string]$Setting) {
    try {
        $lines = & "$env:SystemRoot\System32\powercfg.exe" /query SCHEME_CURRENT $SubGroup $Setting 2>$null
        $hexValues = @()
        foreach ($ln in $lines) {
            if ($ln -match "0x([0-9a-fA-F]+)\s*$") {
                $hexValues += [Convert]::ToInt32($Matches[1], 16)
            }
        }
        if ($hexValues.Count -ge 2) {
            return $hexValues[$hexValues.Count - 1]
        }
    } catch {
        Write-Debug "powercfg DC setting unavailable"
    }
    return $null
}

$DcCapPct = Get-PowerCfgDcSetting "SUB_PROCESSOR" "PROCTHROTTLEMAX"
$DcBoostIdx = Get-PowerCfgDcSetting "SUB_PROCESSOR" "be337238-0d82-4146-a960-4f3749d470c7"
$BoostNames = @{ 0 = "Disabled"; 1 = "Enabled"; 2 = "Aggressive"; 3 = "Efficient"; 4 = "Eff. Aggressive" }
$CpuBoostText = if ($null -ne $DcBoostIdx -and $BoostNames.ContainsKey($DcBoostIdx)) { $BoostNames[$DcBoostIdx] } else { "Unknown" }
$ChargeLimitText = if ($null -ne $DcCapPct -and $DcCapPct -lt 100) { "DC $DcCapPct% Cap" } elseif ($null -ne $DcCapPct) { "Uncapped (100%)" } else { "OS Managed" }
$ChargeLimitSub = if ($CS -and $CS.Manufacturer) { "OEM BIOS Care ($($CS.Manufacturer.Trim()))" } else { "Windows Power Plan" }

# Watcher task status
$WatcherText = "Not installed via Task Scheduler"
$WatcherTone = "neutral"
try {
    $Task = Get-ScheduledTask -TaskName "BattGuard-Watch" -ErrorAction Stop
    if ($Task.State -eq "Running") {
        $WatcherText = "Armed · Watching games on battery"
        $WatcherTone = "good"
    } elseif ($Task.State -eq "Ready") {
        if ($AcOnline) { $WatcherText = "Idle on AC · 0% CPU / RAM overhead"; $WatcherTone = "good" }
        else { $WatcherText = "Standby on battery"; $WatcherTone = "warn" }
    }
} catch {
    Write-Debug "BattGuard-Watch task not registered"
}

if ($JsonMode) {
    $JsonSnap = [ordered]@{
        timestamp = $NowStr
        event = "json"
        status = $StatusText
        ac_online = if ($AcOnline) { 1 } else { 0 }
        capacity_pct = $ChargePct
        energy_full_mwh = $FullMwh
        energy_design_mwh = $DesignMwh
        health_pct = $HealthPct
        cycle_count = $Cycles
        power_mw = if ($null -ne $DrawW) { [Math]::Round($DrawW * 1000.0, 1) } else { $null }
        voltage_mv = if ($null -ne $VoltV) { [Math]::Round($VoltV * 1000.0, 1) } else { $null }
        meta = [ordered]@{
            device = $BatId
            manufacturer = $BatMfr
            model = $BatModel
            technology = $BatChem
            charge_limit = $ChargeLimitText
            charge_limit_sub = $ChargeLimitSub
            cpu_boost = $CpuBoostText
            watcher_text = $WatcherText
            watcher_tone = $WatcherTone
            host_model = $HostModel
            os_info = $OsInfo
        }
    }
    $JsonSnap | ConvertTo-Json -Depth 4
    exit 0
}

# Runtime estimate
function Convert-HoursToHM([double]$hrs) {
    $tot = [int][Math]::Max(0, [Math]::Round($hrs * 60.0))
    return @([int][Math]::Floor($tot / 60), ($tot % 60))
}

$RuntimeEst = "Runtime estimate unavailable"
if ($FullWh) {
    $RemPct = if ($null -ne $ChargePct) { $ChargePct } else { 100.0 }
    $RemWh = $FullWh * ($RemPct / 100.0)
    if ((-not $AcOnline) -and $DrawW -and ($DrawW -gt 1.0)) {
        $hm = Convert-HoursToHM ($RemWh / $DrawW)
        $RuntimeEst = "~$($hm[0])h $($hm[1].ToString('00'))m remaining at $(Format-Metric $DrawW ' W' 1)"
    } else {
        $hm = Convert-HoursToHM ($FullWh / 12.0)
        $RuntimeEst = "~$($hm[0])h $($hm[1].ToString('00'))m est. full charge @ 12 W light load"
    }
}

# Forecast linear regression (gated behind 30+ days of data)
$Caveat = "Note: BMS recalibration and ambient temperature can shift readings by 2–5%."
$Forecast = "Baseline captured today. Windows powercfg history will build your wear trend automatically. $Caveat"
if ($DailySorted.Count -ge 2) {
    $d0 = [datetime]::ParseExact($DailySorted[0].Day, "yyyy-MM-dd", $Inv)
    $xs = @(); $ys = @()
    foreach ($d in $DailySorted) {
        $xs += ([datetime]::ParseExact($d.Day, "yyyy-MM-dd", $Inv) - $d0).TotalDays
        $ys += [double]$d.Health
    }
    $span = $xs[$xs.Count - 1] - $xs[0]
    if ($span -lt 30) {
        $Forecast = "Tracking active since $($DailySorted[0].Day) ($([int]$span) day(s) span, $($DailySorted.Count) logged). Linear wear projection unlocks after 30+ days of data. $Caveat"
    } else {
        $n = $xs.Count
        $mx = ($xs | Measure-Object -Average).Average
        $my = ($ys | Measure-Object -Average).Average
        $num = 0.0; $den = 0.0
        for ($i = 0; $i -lt $n; $i++) {
            $num += ($xs[$i] - $mx) * ($ys[$i] - $my)
            $den += [Math]::Pow(($xs[$i] - $mx), 2)
        }
        if ($den -eq 0) {
            $Forecast = "Full-charge capacity has remained steady across $([int]$span) recorded days. $Caveat"
        } else {
            $slopeDay = $num / $den
            $perMonth = $slopeDay * 30.0
            $curH = $ys[$ys.Count - 1]
            if ($slopeDay -ge -0.002) {
                $sign = if ($perMonth -ge 0) { "+" } else { "" }
                $Forecast = "Stable ($sign$(Format-Metric $perMonth '% / month' 1) over $([int]$span) days). No measurable wear trend. $Caveat"
            } elseif ($curH -le 70.0) {
                $Forecast = "Losing ~$(Format-Metric ([Math]::Abs($perMonth)) '% / month' 1) over $([int]$span) days; already below the 70% replacement threshold. $Caveat"
            } else {
                $mTo70 = ($curH - 70.0) / [Math]::Abs($perMonth)
                $Forecast = "Degrading ~$(Format-Metric ([Math]::Abs($perMonth)) '% / month' 1) over $([int]$span) days — projected to hit 70% in ~$(Format-Metric $mTo70 ' months' 1). $Caveat"
            }
        }
    }
}

# Build Capacity Bar HTML
$CapBarHtml = ""
if ($FullWh -and $DesignWh -and $null -ne $HealthPct) {
    $clamped = [Math]::Max(0.0, [Math]::Min(100.0, $HealthPct))
    $CapBarHtml = @"
<div class="cap-meter">
  <div class="cap-meter-head mono">
    <span>Usable capacity: <strong>$(Format-Metric $FullWh ' Wh' 1)</strong> ($(Format-Metric $clamped '%' 1))</span>
    <span>Wear loss: $(Format-Metric $LostWh ' Wh' 1) &middot; Design: $(Format-Metric $DesignWh ' Wh' 1)</span>
  </div>
  <div class="cap-track">
    <div class="cap-fill tone-bg-$HealthTone" style="width:$(Format-SvgCoord $clamped)%"></div>
    <div class="cap-threshold" title="70% recommended service threshold"></div>
  </div>
  <div class="cap-meter-foot mono">
    <span>0%</span>
    <span class="cap-70-label">70% service line</span>
    <span>100%</span>
  </div>
</div>
"@
}

# Build Capacity SVG Chart
$CapSvg = '<div class="empty-note">No capacity telemetry recorded yet.</div>'
if ($DailySorted.Count -ge 1) {
    $w = 760.0; $h = 210.0; $padL = 54.0; $padR = 18.0; $padT = 22.0; $padB = 32.0
    $cw = $w - $padL - $padR; $ch = $h - $padT - $padB
    $peak = ($DailySorted | ForEach-Object { $_.Wh } | Measure-Object -Maximum).Maximum
    if ($DesignWh -and $DesignWh -gt $peak) { $peak = $DesignWh }
    if ($peak -lt 10.0) { $peak = 10.0 }

    $yMax = [Math]::Ceiling($peak / 25.0) * 25.0
    $ticks = @(0, ($yMax * 0.25), ($yMax * 0.5), ($yMax * 0.75), $yMax)
    foreach ($step in @(5, 10, 20, 25, 50, 100)) {
        $top = [Math]::Ceiling($peak / $step) * $step
        $cnt = [int]($top / $step)
        if ($cnt -ge 3 -and $cnt -le 5) {
            $yMax = [double]$top
            $ticks = @(0..$cnt | ForEach-Object { [double]($_ * $step) })
            break
        }
    }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<svg viewBox=`"0 0 760 210`" class=`"chart-svg`" role=`"img`" aria-label=`"Full charge capacity history`">")
    foreach ($tv in $ticks) {
        $yp = $padT + $ch - ($tv / $yMax) * $ch
        [void]$sb.Append("<line x1=`"$padL`" y1=`"$(Format-SvgCoord $yp)`" x2=`"$($w - $padR)`" y2=`"$(Format-SvgCoord $yp)`" class=`"grid-line`" />")
        [void]$sb.Append("<text x=`"$($padL - 8)`" y=`"$(Format-SvgCoord ($yp + 4))`" text-anchor=`"end`" class=`"axis-label`">$([int]$tv) Wh</text>")
    }
    if ($DesignWh) {
        $yd = $padT + $ch - ($DesignWh / $yMax) * $ch
        $labelY = if ($yd -lt ($padT + 14.0)) { $yd + 13.0 } else { $yd - 5.0 }
        [void]$sb.Append("<line x1=`"$padL`" y1=`"$(Format-SvgCoord $yd)`" x2=`"$($w - $padR)`" y2=`"$(Format-SvgCoord $yd)`" class=`"design-line`" />")
        [void]$sb.Append("<text x=`"$($w - $padR)`" y=`"$(Format-SvgCoord $labelY)`" text-anchor=`"end`" class=`"design-label`">Design $(Format-Metric $DesignWh ' Wh' 1)</text>")
    }

    $n = $DailySorted.Count
    if ($n -eq 1) {
        $d = $DailySorted[0]
        $xp = $padL + ($cw / 2.0)
        $yp = $padT + $ch - ($d.Wh / $yMax) * $ch
        $tip = Format-HtmlText "$($d.Day) · $(Format-Metric $d.Wh ' Wh' 1) ($(Format-Metric $d.Health '%' 1) health)"
        [void]$sb.Append("<line x1=`"$padL`" y1=`"$(Format-SvgCoord $yp)`" x2=`"$($w - $padR)`" y2=`"$(Format-SvgCoord $yp)`" class=`"series-line-muted`" />")
        [void]$sb.Append("<circle cx=`"$(Format-SvgCoord $xp)`" cy=`"$(Format-SvgCoord $yp)`" r=`"5`" class=`"series-dot`" tabindex=`"0`" data-target=`"cap-readout`" data-tip=`"$tip`" />")
        [void]$sb.Append("<text x=`"$(Format-SvgCoord $xp)`" y=`"$($h - 8)`" text-anchor=`"middle`" class=`"axis-label`">$(Format-HtmlText $d.Day)</text>")
    } else {
        $pts = New-Object System.Collections.Generic.List[string]
        $dots = New-Object System.Text.StringBuilder
        $coords = @()
        for ($i = 0; $i -lt $n; $i++) {
            $d = $DailySorted[$i]
            $xp = $padL + ($i / ($n - 1.0)) * $cw
            $yp = $padT + $ch - ($d.Wh / $yMax) * $ch
            $coords += [PSCustomObject]@{ X = $xp; Y = $yp; Day = $d.Day }
            $pts.Add("$(Format-SvgCoord $xp),$(Format-SvgCoord $yp)")
            $tip = Format-HtmlText "$($d.Day) · $(Format-Metric $d.Wh ' Wh' 1) ($(Format-Metric $d.Health '%' 1) health)"
            [void]$dots.Append("<circle cx=`"$(Format-SvgCoord $xp)`" cy=`"$(Format-SvgCoord $yp)`" r=`"3.5`" class=`"series-dot`" tabindex=`"0`" data-target=`"cap-readout`" data-tip=`"$tip`" />")
        }
        $ptsStr = $pts -join " "
        $baseY = Format-SvgCoord ($padT + $ch)
        $areaStr = "$(Format-SvgCoord $coords[0].X),$baseY $ptsStr $(Format-SvgCoord $coords[$n - 1].X),$baseY"
        [void]$sb.Append("<polygon points=`"$areaStr`" class=`"series-area`" />")
        [void]$sb.Append("<polyline points=`"$ptsStr`" class=`"series-line`" />")
        [void]$sb.Append($dots.ToString())
        foreach ($idx in (@(0, [int]($n / 2), ($n - 1)) | Select-Object -Unique)) {
            $anchor = if ($idx -eq 0) { "start" } elseif ($idx -eq ($n - 1)) { "end" } else { "middle" }
            [void]$sb.Append("<text x=`"$(Format-SvgCoord $coords[$idx].X)`" y=`"$($h - 8)`" text-anchor=`"$anchor`" class=`"axis-label`">$(Format-HtmlText $coords[$idx].Day)</text>")
        }
    }
    [void]$sb.Append("</svg>")
    $CapSvg = $sb.ToString()
}

# Build Recent Charge SVG Chart
$RecentSvg = '<div class="empty-note">Waiting for Windows powercfg recent usage events.</div>'
$RecentSrc = "Windows powercfg telemetry"
$RecSorted = @($RecentPts | Sort-Object Dt)
if ($RecSorted.Count -gt 160) {
    $lastIdx = $RecSorted.Count - 1
    $RecSorted = @(0..159 | ForEach-Object { $RecSorted[[Math]::Min($lastIdx, [int][Math]::Round($_ * $lastIdx / 159.0))] })
}
if ($RecSorted.Count -ge 2) {
    $RecentSrc = "Windows powercfg 72h telemetry · shaded = battery"
    $w = 760.0; $h = 175.0; $padL = 46.0; $padR = 18.0; $padT = 14.0; $padB = 30.0
    $cw = $w - $padL - $padR; $ch = $h - $padT - $padB
    $t0 = $RecSorted[0].Dt.Ticks
    $t1 = $RecSorted[$RecSorted.Count - 1].Dt.Ticks
    $tspan = [Math]::Max([double]($t1 - $t0), 1.0)

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<svg viewBox=`"0 0 760 175`" class=`"chart-svg`" role=`"img`" aria-label=`"Recent battery charge percentage`">")
    for ($i = 0; $i -lt $RecSorted.Count - 1; $i++) {
        if (-not $RecSorted[$i].Ac) {
            $xa = $padL + (($RecSorted[$i].Dt.Ticks - $t0) / $tspan) * $cw
            $xb = $padL + (($RecSorted[$i + 1].Dt.Ticks - $t0) / $tspan) * $cw
            if ($xb -gt $xa) {
                [void]$sb.Append("<rect x=`"$(Format-SvgCoord $xa)`" y=`"$padT`" width=`"$(Format-SvgCoord ($xb - $xa))`" height=`"$ch`" class=`"discharge-band`" />")
            }
        }
    }
    foreach ($pct in @(0, 25, 50, 75, 100)) {
        $yp = $padT + $ch - ($pct / 100.0) * $ch
        [void]$sb.Append("<line x1=`"$padL`" y1=`"$(Format-SvgCoord $yp)`" x2=`"$($w - $padR)`" y2=`"$(Format-SvgCoord $yp)`" class=`"grid-line`" />")
        [void]$sb.Append("<text x=`"$($padL - 8)`" y=`"$(Format-SvgCoord ($yp + 4))`" text-anchor=`"end`" class=`"axis-label`">$pct%</text>")
    }
    $pts = New-Object System.Collections.Generic.List[string]
    $dots = New-Object System.Text.StringBuilder
    $dotStep = [Math]::Max(1, [int]($RecSorted.Count / 45))
    for ($i = 0; $i -lt $RecSorted.Count; $i++) {
        $r = $RecSorted[$i]
        $xp = $padL + (($r.Dt.Ticks - $t0) / $tspan) * $cw
        $yp = $padT + $ch - ($r.Pct / 100.0) * $ch
        $pts.Add("$(Format-SvgCoord $xp),$(Format-SvgCoord $yp)")
        if ($i % $dotStep -eq 0) {
            $lbl = $r.Dt.ToString("MMM dd HH:mm", $Inv)
            $tip = Format-HtmlText "$lbl · $([int][Math]::Round($r.Pct))% ($($r.State))"
            [void]$dots.Append("<circle cx=`"$(Format-SvgCoord $xp)`" cy=`"$(Format-SvgCoord $yp)`" r=`"3.2`" class=`"series-dot-thin`" tabindex=`"0`" data-target=`"rec-readout`" data-tip=`"$tip`" />")
        }
    }
    [void]$sb.Append("<polyline points=`"$($pts -join ' ')`" class=`"series-line`" />")
    [void]$sb.Append($dots.ToString())
    $tStartStr = $RecSorted[0].Dt.ToString('MMM dd HH:mm', $Inv)
    $tMidStr = $RecSorted[[int]($RecSorted.Count / 2)].Dt.ToString('MMM dd HH:mm', $Inv)
    $tEndStr = $RecSorted[$RecSorted.Count - 1].Dt.ToString('MMM dd HH:mm', $Inv)
    [void]$sb.Append("<text x=`"$padL`" y=`"$($h - 8)`" text-anchor=`"start`" class=`"axis-label`">$tStartStr</text>")
    if ($RecSorted.Count -ge 3 -and $tMidStr -ne $tStartStr -and $tMidStr -ne $tEndStr) {
        [void]$sb.Append("<text x=`"$(Format-SvgCoord ($padL + $cw / 2))`" y=`"$($h - 8)`" text-anchor=`"middle`" class=`"axis-label`">$tMidStr</text>")
    }
    [void]$sb.Append("<text x=`"$($w - $padR)`" y=`"$($h - 8)`" text-anchor=`"end`" class=`"axis-label`">$tEndStr</text>")
    [void]$sb.Append("</svg>")
    $RecentSvg = $sb.ToString()
}

# Monthly table
$MonthlyHtml = '<div class="empty-note">No monthly data available yet.</div>'
if ($DailySorted.Count -ge 1) {
    $Groups = $DailySorted | Group-Object { $_.Day.Substring(0, 7) } | Sort-Object Name
    $mRows = @()
    $prevH = $null
    foreach ($g in $Groups) {
        $avgH = [Math]::Round(($g.Group | Measure-Object -Property Health -Average).Average, 1)
        $minWh = [Math]::Round(($g.Group | Measure-Object -Property Wh -Minimum).Minimum, 1)
        $maxWh = [Math]::Round(($g.Group | Measure-Object -Property Wh -Maximum).Maximum, 1)
        $acTot = [Math]::Round(($g.Group | Measure-Object -Property AcHrs -Sum).Sum, 1)
        $dcTot = [Math]::Round(($g.Group | Measure-Object -Property DcHrs -Sum).Sum, 1)
        $deltaHtml = "—"
        if ($null -ne $prevH) {
            $dh = [Math]::Round($avgH - $prevH, 1)
            if ([Math]::Abs($dh) -lt 0.05) { $dh = 0.0 }
            $cls = if ($dh -lt -0.5) { "tone-bad" } elseif ($dh -gt 0) { "tone-good" } else { "" }
            $sgn = if ($dh -gt 0) { "+" } else { "" }
            $deltaHtml = "<span class=`"$cls`">$sgn$(Format-Metric $dh '%' 1)</span>"
        }
        $prevH = $avgH
        $capRng = if ($minWh -ne $maxWh) { "$(Format-Metric $minWh '' 1) – $(Format-Metric $maxWh ' Wh' 1)" } else { Format-Metric $maxWh " Wh" 1 }
        $mRows += "<tr><td class=`"mono`">$($g.Name)</td><td class=`"num mono`">$(Format-Metric $avgH '%' 1)</td><td class=`"num mono`">$deltaHtml</td><td class=`"num mono`">$capRng</td><td class=`"num mono`">$(Format-Metric $dcTot 'h' 1) batt / $(Format-Metric $acTot 'h' 1) AC</td></tr>"
    }
    [array]::Reverse($mRows)
    $MonthlyHtml = "<div class=`"table-wrap`"><table><thead><tr><th>Month</th><th class='num'>Avg Health</th><th class='num'>MoM Change</th><th class='num'>Full Capacity</th><th class='num'>Active Usage</th></tr></thead><tbody>$($mRows -join '')</tbody></table></div>"
}

# Notable drops (>= 0.5%)
$Drops = @()
for ($i = 1; $i -lt $DailySorted.Count; $i++) {
    $prev = $DailySorted[$i - 1]; $cur = $DailySorted[$i]
    $diff = [Math]::Round($cur.Health - $prev.Health, 1)
    if ($diff -le -0.5) {
        $dWh = [Math]::Round($cur.Wh - $prev.Wh, 1)
        $Drops += "<tr><td class=`"mono`">$($cur.Day)</td><td class=`"num mono`">$(Format-Metric $prev.Health '%' 1) &rarr; $(Format-Metric $cur.Health '%' 1)</td><td class=`"num mono tone-bad`">$(Format-Metric $diff '%' 1) ($(Format-Metric $dWh ' Wh' 1))</td><td>Capacity recalibration or wear step</td></tr>"
    }
}
$DropsHtml = '<div class="empty-note">No sudden capacity drops (&ge; 0.5% period-over-period) detected in recorded history.</div>'
if ($Drops.Count -gt 0) {
    [array]::Reverse($Drops)
    $DropsHtml = "<div class=`"table-wrap`"><table><thead><tr><th>Date</th><th class='num'>Health Shift</th><th class='num'>Loss</th><th>Context</th></tr></thead><tbody>$(($Drops | Select-Object -First 12) -join '')</tbody></table></div>"
}

# Recent events table
$EventsHtml = ""
if ($RecSorted.Count -gt 0) {
    $eRows = @()
    $tail = @($RecSorted | Select-Object -Last 15)
    [array]::Reverse($tail)
    foreach ($r in $tail) {
        $pwr = if ($r.Ac) { "AC" } else { "Battery" }
        $etype = if ($r.EntryType) { Format-HtmlText $r.EntryType } else { "state" }
        $eRows += "<tr><td class=`"mono`">$($r.Dt.ToString('yyyy-MM-dd HH:mm:ss', $Inv))</td><td><span class=`"tag mono`">$etype</span></td><td class=`"mono`">$pwr</td><td class=`"num mono`">$([int][Math]::Round($r.Pct))%</td></tr>"
    }
    $EventsHtml = "<div class=`"table-wrap`"><table><thead><tr><th>Timestamp</th><th>State</th><th>Power</th><th class='num'>Charge</th></tr></thead><tbody>$($eRows -join '')</tbody></table></div>"
}

$Template = @'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>BattGuard — Battery Diagnostic Report</title>
<style>
  :root {
    --bg: #f6f6f3; --surface: #ffffff; --ink: #141413; --muted: #61615c;
    --line: #e2e2dc; --line-strong: #c8c8c0; --good: #1f6f43; --warn: #9a6700;
    --bad: #b42318; --series: #1d4ed8; --series-fill: rgba(29, 78, 216, 0.08);
    --discharge: rgba(154, 103, 0, 0.09);
  }
  [data-theme="dark"] {
    --bg: #111210; --surface: #171816; --ink: #ebebea; --muted: #93948e;
    --line: #282a26; --line-strong: #3c3f39; --good: #4ead77; --warn: #d8a234;
    --bad: #e35d52; --series: #60a5fa; --series-fill: rgba(96, 165, 250, 0.11);
    --discharge: rgba(216, 162, 52, 0.12);
  }
  * { box-sizing: border-box; }
  body { margin: 0; background: var(--bg); color: var(--ink); font-family: -apple-system, BlinkMacSystemFont, "Inter", "Segoe UI", Roboto, sans-serif; font-size: 15px; line-height: 1.5; -webkit-font-smoothing: antialiased; }
  .mono { font-family: ui-monospace, "JetBrains Mono", "Cascadia Mono", "SFMono-Regular", Menlo, Consolas, monospace; font-variant-numeric: tabular-nums; }
  .sheet { max-width: 1080px; margin: 28px auto 64px; background: var(--surface); border: 1px solid var(--line); }
  .masthead { display: flex; justify-content: space-between; align-items: flex-start; flex-wrap: wrap; gap: 16px; padding: 26px 32px 20px; border-bottom: 1px solid var(--line); }
  .eyebrow { font-size: 13px; letter-spacing: 0.12em; text-transform: uppercase; color: var(--muted); margin-bottom: 6px; }
  h1 { margin: 0; font-size: 22px; font-weight: 600; letter-spacing: -0.02em; }
  .submeta { margin-top: 6px; color: var(--muted); font-size: 13px; }
  .actions { display: flex; gap: 8px; flex-shrink: 0; }
  button.ctrl { background: transparent; color: var(--ink); border: 1px solid var(--line-strong); padding: 6px 12px; font-size: 13px; font-family: inherit; cursor: pointer; }
  button.ctrl:hover { border-color: var(--ink); }
  button.ctrl:focus-visible, [data-tip]:focus-visible { outline: 2px solid var(--series); outline-offset: 2px; }
  .status-strip { display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 10px 24px; padding: 10px 32px; border-bottom: 1px solid var(--line); background: var(--bg); font-size: 13px; color: var(--muted); }
  .status-dot { display: inline-block; width: 7px; height: 7px; border-radius: 50%; margin-right: 7px; vertical-align: middle; background: var(--muted); }
  .dot-good { background: var(--good); } .dot-warn { background: var(--warn); }
  .kpis { display: grid; grid-template-columns: repeat(4, 1fr); border-bottom: 1px solid var(--line); }
  .kpi { padding: 20px 24px; border-right: 1px solid var(--line); }
  .kpi:last-child { border-right: none; }
  .kpi-label { font-size: 13px; text-transform: uppercase; letter-spacing: 0.08em; color: var(--muted); margin-bottom: 8px; }
  .kpi-value { font-size: 26px; font-weight: 600; letter-spacing: -0.02em; line-height: 1.15; white-space: nowrap; }
  .kpi-value.compact { font-size: 20px; padding-top: 4px; }
  .kpi-sub { margin-top: 6px; font-size: 13px; color: var(--muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .tone-good { color: var(--good); } .tone-warn { color: var(--warn); } .tone-bad { color: var(--bad); }
  .tone-bg-good { background: var(--good); } .tone-bg-warn { background: var(--warn); } .tone-bg-bad { background: var(--bad); } .tone-bg-neutral { background: var(--series); }
  section { padding: 22px 32px; border-bottom: 1px solid var(--line); }
  section:last-of-type { border-bottom: none; }
  .sec-head { display: flex; justify-content: space-between; align-items: baseline; flex-wrap: wrap; gap: 6px 12px; margin-bottom: 14px; }
  h2 { margin: 0; font-size: 13px; font-weight: 600; text-transform: uppercase; letter-spacing: 0.08em; }
  .sec-note { font-size: 13px; color: var(--muted); }
  .cap-meter { margin-bottom: 18px; }
  .cap-meter-head, .cap-meter-foot { display: flex; justify-content: space-between; flex-wrap: wrap; gap: 4px 12px; font-size: 13px; color: var(--muted); }
  .cap-meter-head strong { color: var(--ink); font-weight: 600; }
  .cap-track { position: relative; height: 10px; background: var(--bg); border: 1px solid var(--line-strong); margin: 7px 0 5px; }
  .cap-fill { height: 100%; }
  .cap-threshold { position: absolute; left: 70%; top: -3px; bottom: -3px; width: 1px; background: var(--ink); opacity: 0.55; }
  .cap-meter-foot { position: relative; font-size: 13px; }
  .cap-70-label { position: absolute; left: 70%; transform: translateX(-50%); white-space: nowrap; }
  .forecast-bar { padding: 9px 14px; border-left: 2px solid var(--series); background: var(--bg); font-size: 14px; margin-bottom: 14px; }
  .chart-wrap { position: relative; width: 100%; }
  .chart-svg { width: 100%; height: auto; display: block; }
  .grid-line { stroke: var(--line); stroke-width: 1; }
  .axis-label, .design-label { fill: var(--muted); font-size: 12px; font-family: ui-monospace, Consolas, monospace; }
  .design-line { stroke: var(--muted); stroke-width: 1; stroke-dasharray: 4 4; }
  .series-line { fill: none; stroke: var(--series); stroke-width: 2; stroke-linejoin: round; }
  .series-line-muted { stroke: var(--series); stroke-width: 1.5; stroke-dasharray: 3 3; opacity: 0.5; }
  .series-area { fill: var(--series-fill); }
  .series-dot { fill: var(--surface); stroke: var(--series); stroke-width: 2; cursor: pointer; }
  .series-dot-thin { fill: var(--series); opacity: 0.85; cursor: pointer; }
  .discharge-band { fill: var(--discharge); }
  .empty-note { padding: 10px 14px; border-left: 2px solid var(--line-strong); background: var(--bg); color: var(--muted); font-size: 14px; }
  .tooltip { position: fixed; pointer-events: none; background: var(--ink); color: var(--surface); padding: 5px 9px; font-size: 13px; display: none; z-index: 99; }
  .spec-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px 24px; }
  .spec-item { display: flex; justify-content: space-between; gap: 12px; padding: 6px 0; border-bottom: 1px solid var(--line); font-size: 14px; }
  .spec-item span:last-child { text-align: right; word-break: break-word; }
  .spec-k { color: var(--muted); }
  .table-wrap { width: 100%; overflow-x: auto; -webkit-overflow-scrolling: touch; }
  table { width: 100%; border-collapse: collapse; font-size: 14px; }
  th { text-align: left; font-size: 13px; font-weight: 600; text-transform: uppercase; letter-spacing: 0.06em; color: var(--muted); padding: 8px 10px 8px 0; border-bottom: 1px solid var(--line-strong); }
  td { padding: 9px 10px 9px 0; border-bottom: 1px solid var(--line); }
  th.num, td.num { text-align: right; }
  .tag { display: inline-block; padding: 1px 6px; border: 1px solid var(--line-strong); font-size: 13px; color: var(--muted); }
  .foot { padding: 15px 32px; border-top: 1px solid var(--line); display: flex; justify-content: space-between; flex-wrap: wrap; gap: 8px 16px; font-size: 13px; color: var(--muted); }
  @media (max-width: 760px) {
    .sheet { margin: 0; border: none; }
    .masthead, .status-strip, section, .foot { padding-left: 18px; padding-right: 18px; }
    .kpis { grid-template-columns: repeat(2, 1fr); }
    .kpi { min-width: 0; padding: 16px; border-bottom: 1px solid var(--line); }
    .kpi:nth-child(2n) { border-right: none; }
    .kpi:nth-last-child(-n+2) { border-bottom: none; }
    .kpi-value { font-size: 22px; white-space: normal; overflow-wrap: anywhere; }
    .kpi-value.compact { font-size: 17px; }
    .spec-grid { grid-template-columns: 1fr; }
  }
  @media print {
    :root, [data-theme="dark"] {
      --bg: #ffffff; --surface: #ffffff; --ink: #141413; --muted: #52524e;
      --line: #d4d4ce; --line-strong: #b0b0a8; --good: #1f6f43; --warn: #855800;
      --bad: #b42318; --series: #1d4ed8; --series-fill: rgba(29, 78, 216, 0.08);
      --discharge: rgba(154, 103, 0, 0.09);
    }
    body { background: #fff; color: #141413; }
    .sheet { margin: 0; border: none; max-width: none; }
    .actions, .tooltip { display: none !important; }
    section, .kpis, .cap-meter, .forecast-bar, .chart-wrap, tr { break-inside: avoid; page-break-inside: avoid; }
    thead { display: table-header-group; }
    .cap-fill, .discharge-band { print-color-adjust: exact; -webkit-print-color-adjust: exact; }
  }
</style>
</head>
<body>
<div class="tooltip mono" id="tip"></div>
<main class="sheet">
  <header class="masthead">
    <div>
      <div class="eyebrow mono">BattGuard / Hardware Battery Ledger</div>
      <h1>__HOST_MODEL__</h1>
      <div class="submeta mono">__OS_INFO__ &middot; Device __DEVICE__ &middot; Generated __GENERATED__</div>
    </div>
    <div class="actions">
      <button class="ctrl" id="themeBtn" type="button">Dark mode</button>
      <button class="ctrl" onclick="window.print()" type="button">Print / PDF</button>
    </div>
  </header>
  <div class="status-strip mono">
    <span><span class="status-dot dot-__WATCHER_TONE__"></span>Game Guard: __WATCHER_TEXT__</span>
    <span>__RUNTIME_EST__</span>
  </div>
  <div class="kpis">
    <div class="kpi"><div class="kpi-label">Battery Health</div><div class="kpi-value mono tone-__HEALTH_TONE__">__HEALTH_VAL__</div><div class="kpi-sub mono">__HEALTH_TAG__ &middot; __FULL_DESIGN_WH__</div></div>
    <div class="kpi"><div class="kpi-label">Current Charge</div><div class="kpi-value mono">__CHARGE_VAL__</div><div class="kpi-sub mono">__POWER_STATE__</div></div>
    <div class="kpi"><div class="kpi-label">Capacity Lost</div><div class="kpi-value mono">__WEAR_VAL__</div><div class="kpi-sub mono">__LOST_WH__ &middot; Cycles: __CYCLES__</div></div>
    <div class="kpi"><div class="kpi-label">Charge Control</div><div class="kpi-value compact mono">__CHARGE_LIMIT__</div><div class="kpi-sub mono">__CHARGE_LIMIT_SUB__ &middot; Boost: __CPU_BOOST__</div></div>
  </div>
  <section>
    <div class="sec-head"><h2>Capacity &amp; Degradation History</h2><span class="sec-note mono" id="cap-readout">__DAYS_LOGGED__</span></div>
    __CAPACITY_BAR__
    <div class="forecast-bar">__FORECAST__</div>
    <div class="chart-wrap">__CAPACITY_SVG__</div>
  </section>
  <section>
    <div class="sec-head"><h2>Recent Charge &amp; Discharge Activity</h2><span class="sec-note mono" id="rec-readout">__RECENT_SRC__</span></div>
    <div class="chart-wrap">__RECENT_SVG__</div>
  </section>
  <section>
    <div class="sec-head"><h2>Monthly Usage &amp; Wear Summary</h2><span class="sec-note mono">Calendar months</span></div>
    __MONTHLY_TABLE__
  </section>
  <section>
    <div class="sec-head"><h2>Notable Capacity Drops</h2><span class="sec-note mono">Period drop &ge; 0.5%</span></div>
    __DROPS_TABLE__
  </section>
  <section>
    <div class="sec-head"><h2>Hardware Specification &amp; Recent Events</h2><span class="sec-note mono">Windows powercfg &amp; WMI</span></div>
    <div class="spec-grid">
      <div class="spec-item"><span class="spec-k">Manufacturer</span><span class="mono">__MFR__</span></div>
      <div class="spec-item"><span class="spec-k">Battery ID</span><span class="mono">__BAT_ID__</span></div>
      <div class="spec-item"><span class="spec-k">Chemistry</span><span class="mono">__TECH__</span></div>
      <div class="spec-item"><span class="spec-k">Design Capacity</span><span class="mono">__DESIGN_WH__</span></div>
      <div class="spec-item"><span class="spec-k">Full Charge Cap.</span><span class="mono">__FULL_WH__</span></div>
      <div class="spec-item"><span class="spec-k">Live Draw / Voltage</span><span class="mono">__DRAW_VOLT__</span></div>
    </div>
    <div style="margin-top:18px;">__EVENTS_TABLE__</div>
  </section>
  <footer class="foot mono">
    <span>BattGuard Offline Report &middot; Zero-overhead Windows telemetry</span>
    <span>__OUT_DISPLAY__</span>
  </footer>
</main>
<script>
(function() {
  const root = document.documentElement;
  const btn = document.getElementById("themeBtn");
  const prefersDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  const saved = localStorage.getItem("bg-report-theme");
  function applyTheme(t) {
    root.setAttribute("data-theme", t);
    btn.textContent = t === "dark" ? "Light mode" : "Dark mode";
    btn.setAttribute("aria-pressed", t === "dark" ? "true" : "false");
  }
  applyTheme(saved || (prefersDark ? "dark" : "light"));
  btn.addEventListener("click", function() { const next = root.getAttribute("data-theme") === "dark" ? "light" : "dark"; localStorage.setItem("bg-report-theme", next); applyTheme(next); });
  const tip = document.getElementById("tip");
  const defaults = {};
  function positionTip(x, y) {
    const tw = tip.offsetWidth || 180;
    const th = tip.offsetHeight || 28;
    const left = Math.max(8, Math.min(x + 12, window.innerWidth - tw - 8));
    const top = (y - th - 10 < 8) ? Math.min(y + 14, window.innerHeight - th - 8) : (y - th - 10);
    tip.style.left = left + "px";
    tip.style.top = Math.max(8, top) + "px";
  }
  document.querySelectorAll("[data-tip]").forEach(function(el) {
    const tid = el.getAttribute("data-target");
    const target = tid ? document.getElementById(tid) : null;
    if (target && !(tid in defaults)) defaults[tid] = target.textContent;
    function show(cx, cy) {
      const txt = el.getAttribute("data-tip");
      tip.textContent = txt;
      tip.style.display = "block";
      if (target) target.textContent = txt;
      if (typeof cx === "number") positionTip(cx, cy);
    }
    function hide() {
      tip.style.display = "none";
      if (target && tid in defaults) target.textContent = defaults[tid];
    }
    el.addEventListener("mouseenter", function(e) { show(e.clientX, e.clientY); });
    el.addEventListener("mousemove", function(e) { positionTip(e.clientX, e.clientY); });
    el.addEventListener("mouseleave", hide);
    el.addEventListener("focus", function() { const r = el.getBoundingClientRect(); show(r.left + r.width / 2, r.top); });
    el.addEventListener("blur", hide);
    el.addEventListener("click", function(e) { show(e.clientX, e.clientY); });
  });
})();
</script>
</body>
</html>
'@

$PowerState = "$(if ($AcOnline) { 'AC Connected' } else { 'On Battery' }) · $StatusText"
$DrawVolt = "$(Format-Metric $DrawW ' W' 1) / $(Format-Metric $VoltV ' V' 2)"
$SafeOutDisplay = $OutPath.Replace($env:USERPROFILE, "%USERPROFILE%")

$Map = @{
    "__HOST_MODEL__"     = Format-HtmlText $HostModel
    "__OS_INFO__"        = Format-HtmlText $OsInfo
    "__DEVICE__"         = Format-HtmlText $BatId
    "__GENERATED__"      = Format-HtmlText $NowStr
    "__WATCHER_TONE__"   = $WatcherTone
    "__WATCHER_TEXT__"   = Format-HtmlText $WatcherText
    "__RUNTIME_EST__"    = Format-HtmlText $RuntimeEst
    "__HEALTH_TONE__"    = $HealthTone
    "__HEALTH_VAL__"     = Format-Metric $HealthPct "%" 1
    "__HEALTH_TAG__"     = $HealthTag
    "__FULL_DESIGN_WH__" = "$(Format-Metric $FullWh '' 1) / $(Format-Metric $DesignWh ' Wh' 1)"
    "__CHARGE_VAL__"     = Format-Metric $ChargePct "%" 0
    "__POWER_STATE__"    = Format-HtmlText $PowerState
    "__WEAR_VAL__"       = if ($null -ne $WearPct) { if ($WearPct -gt 0) { "-$(Format-Metric $WearPct '%' 1)" } else { "0.0%" } } else { "—" }
    "__LOST_WH__"        = if ($null -ne $LostWh) { "$(Format-Metric $LostWh ' Wh lost' 1)" } else { "—" }
    "__CYCLES__"         = if ($null -ne $Cycles) { "$Cycles" } else { "N/A" }
    "__CHARGE_LIMIT__"   = Format-HtmlText $ChargeLimitText
    "__CHARGE_LIMIT_SUB__" = Format-HtmlText $ChargeLimitSub
    "__CPU_BOOST__"      = Format-HtmlText $CpuBoostText
    "__DAYS_LOGGED__"    = "$($DailySorted.Count) period(s) from Windows history"
    "__CAPACITY_BAR__"   = $CapBarHtml
    "__FORECAST__"       = Format-HtmlText $Forecast
    "__CAPACITY_SVG__"   = $CapSvg
    "__RECENT_SRC__"     = Format-HtmlText $RecentSrc
    "__RECENT_SVG__"     = $RecentSvg
    "__MONTHLY_TABLE__"  = $MonthlyHtml
    "__DROPS_TABLE__"    = $DropsHtml
    "__MFR__"            = Format-HtmlText $BatMfr
    "__BAT_ID__"         = Format-HtmlText $BatId
    "__TECH__"           = Format-HtmlText $BatChem
    "__DESIGN_WH__"      = Format-Metric $DesignWh " Wh" 1
    "__FULL_WH__"        = Format-Metric $FullWh " Wh" 1
    "__DRAW_VOLT__"      = Format-HtmlText $DrawVolt
    "__EVENTS_TABLE__"   = $EventsHtml
    "__OUT_DISPLAY__"    = Format-HtmlText $SafeOutDisplay
}

$Pattern = [string]::Join("|", ($Map.Keys | ForEach-Object { [regex]::Escape($_) }))
$Page = [regex]::Replace($Template, $Pattern, { param($m) $Map[$m.Value] })
$TmpOut = "$OutPath.$([guid]::NewGuid().ToString('N')).tmp"
[System.IO.File]::WriteAllText($TmpOut, $Page, (New-Object System.Text.UTF8Encoding($false)))
Move-Item -Path $TmpOut -Destination $OutPath -Force

$Uri = ([System.Uri]$OutPath).AbsoluteUri
Write-Host "=== BattGuard Diagnostic Report ===" -ForegroundColor Cyan
Write-Host "Health:  $(Format-Metric $HealthPct '%' 1)  |  Charge: $(Format-Metric $ChargePct '%' 0) ($StatusText)"
Write-Host "Report:  $OutPath"
Write-Host "Open:    $Uri"

if ($OpenBrowser) {
    Start-Process $OutPath
}
