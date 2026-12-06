# BattGuard — Zero-Overhead Laptop Battery Protector

**BattGuard** is a lightweight, event-driven battery protection tool for **Linux** and **Windows**. Run **one command once** and forget about it—no background daemons, no CPU polling, and zero bloat.

## What It Does Automatically

1. **Blocks Accidental Gaming on Battery:** Use `battguard-run %command%` in Steam, Lutris, or Heroic on both Linux and Windows to block launches when unplugged (with a `--force` override if you actually want to play on battery).
2. **Instant Mid-Game Unplug Alerts:** Uses native OS hardware events (`udev` on Linux, Kernel-Power Event ID `105` on Windows) to alert you the moment your charger disconnects—using 0% CPU while idle.
3. **Stops Battery Heat & Current Spikes:** Automatically switches to Power Saver and disables CPU Turbo Boost when unplugged on Linux, and caps DC CPU state at 80% + disables DC Turbo Boost on Windows.
4. **85% Charge Cap (Linux) & Deep-Discharge Guard (Windows):** Automatically sets an 85% charge limit on supported Linux laptops (ThinkPad, ASUS, MSI, Dell, Lenovo IdeaPad, System76) and prevents deep discharges + Modern Standby "hot bag" drain on Windows.

---

## One-Line Installation

### Linux (CachyOS, Arch, Ubuntu, Debian, Fedora, Mint)
```bash
curl -fsSL https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.sh | sudo bash
```

### Windows 10 & 11 (Run PowerShell as Administrator)
```powershell
irm https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.ps1 | iex
```

---

## Protect Games from Launching on Battery

### Steam (Linux & Windows)
Right-click any game -> **Properties** -> **Launch Options** and set:
```bash
battguard-run %command%
```

### Lutris / Heroic Games Launcher (Linux)
Add `battguard-run` as the **Command Prefix / Wrapper** in game settings.

If you ever *want* to launch a game on battery, run:
```bash
battguard-run --force <command>
```

---

## Useful Commands

* `battguard status` — View battery health %, current charge, cycle count (Linux), and charge threshold status.
* `sudo battguard apply-limit 80` — Change your Linux charge limit to any value between 50% and 100% (supported hardware).
* `battguard-run <app>` — Launch any game or heavy app only when AC power is connected.

On Windows, you can add or edit monitored game process names anytime in:
`C:\ProgramData\BattGuard\games.txt`

---

## Uninstall

### Linux
```bash
curl -fsSL https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.sh | sudo bash
```

### Windows (Run PowerShell as Administrator)
```powershell
irm https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.ps1 | iex
```

---

## License
MIT License — see [LICENSE](LICENSE).
