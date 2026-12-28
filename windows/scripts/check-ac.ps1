. "$env:ProgramData\BattGuard\notify.ps1"
$Batteries = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)
if ($Batteries.Count -eq 0) { exit 0 }

# BatteryStatus 1 = Discharging (On Battery)
Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
$PowerLine = [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus
$IsDischarging = @($Batteries | Where-Object { $_.BatteryStatus -eq 1 }).Count -gt 0
if ($PowerLine -eq "Offline" -or $IsDischarging) {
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
        $Choice = [System.Windows.Forms.MessageBox]::Show(
            $owner,
            "AC Charger is UNPLUGGED! Plug in your adapter first to protect your battery.`n`nDo you want to play on battery anyway?",
            "BattGuard: On Battery Power",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning,
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2
        )
        if ($Choice -ne [System.Windows.Forms.DialogResult]::Yes) { exit 1 }
    } finally {
        $owner.Close()
        $owner.Dispose()
    }
}
exit 0
