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
    $hexValues = @()
    foreach ($ln in $out) {
        if ($ln -match "0x([0-9a-fA-F]+)\s*$") {
            $hexValues += [Convert]::ToInt32($Matches[1], 16)
        }
    }
    if ($hexValues.Count -ge 2) {
        return $hexValues[$hexValues.Count - 1]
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
