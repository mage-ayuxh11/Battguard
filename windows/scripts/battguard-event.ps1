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
