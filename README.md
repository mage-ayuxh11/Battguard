# BattGuard — Zero-Overhead Laptop Battery Protector & Health Checker

**BattGuard** is an open-source, event-driven laptop battery protector for **Linux** and **Windows**. It runs with **0% CPU and RAM overhead while plugged in**, checks battery health in one command, switches power profiles automatically, and catches accidental gaming on battery before it wears out your cells.

![BattGuard Gaming on Battery Popup](assets/popup.png)
![BattGuard Battery Health Report](assets/status.png)

---

## What It Does Automatically

1. **Automatic Game-on-Battery Protection (No Manual Setup):** Detects game launches while unplugged (Steam, Heroic, Lutris, Wine/Proton, Epic, Riot, GOG, Xbox, emulators, and custom titles) and asks before allowing them to drain your battery:
   - **Close Game (Plug In)** *(Default)* — Closes the game so you can plug in your adapter first.
   - **Play on Battery Anyway** — Lets lightweight games (GBA emulators, indies, browser games) run uninterrupted for that session.
2. **0% Idle Overhead on AC Power:** Triggered by native OS events (`udev` on Linux, Kernel-Power Event ID `105` on Windows). The watcher stays completely `inactive` while plugged in.
3. **Instant Unplug Detection Even at 100%:** Reads hardware AC power-line status (`ACAD/online` on Linux, `PowerLineStatus` on Windows) so protection works immediately when you disconnect your charger.
4. **Automatic Power Profiles & Thermal Protection:**
   - **Linux:** Switches to `power-saver` and disables CPU Turbo Boost on battery; restores `performance` and re-enables Turbo Boost on AC.
   - **Windows:** Caps DC CPU max state at 80%, disables DC Turbo Boost, and protects against deep discharge.
5. **85% Battery Charge Limit (Linux):** Automatically applies an 85% charge cap on supported Linux laptops (ThinkPad, ASUS, MSI, Dell, Lenovo IdeaPad, System76) and respects BIOS charge limits on HP laptops.

---

## How BattGuard Compares

| Feature | BattGuard | TLP | auto-cpufreq |
| :--- | :---: | :---: | :---: |
| **0% background daemon overhead on AC** | Yes | Yes | No (daemon runs continuously) |
| **Automatic game-on-battery popup** | Yes | No | No |
| **Cross-platform (Linux + Windows)** | Yes | Linux only | Linux only |
| **Battery health & cycle report** | Yes (`battguard status`) | Yes (`tlp-stat -b`) | Basic |
| **One-command setup** | Yes | Requires config tuning | Yes |

---

## Installation

### Linux (CachyOS, Arch, Ubuntu, Debian, Fedora, Mint)
```bash
curl -fsSL [https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.sh](https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.sh) | sudo bash
```

### Windows 10 & 11
**Option A — Double-Click Installer (Easiest):** Download `Install-BattGuard.bat` from the [Releases](https://github.com/mage-ayuxh11/Battguard/releases) page and double-click it.

**Option B — PowerShell (Run as Administrator):**
```powershell
irm [https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.ps1](https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.ps1) | iex
```

<details>
<summary><strong>Prefer to inspect the script before running? (2-Step Safe Install)</strong></summary>

**Linux:**
```bash
git clone [https://github.com/mage-ayuxh11/Battguard.git](https://github.com/mage-ayuxh11/Battguard.git)
cd Battguard
less install.sh   # inspect the full source code
sudo bash install.sh
```

**Windows (Admin PowerShell):**
```powershell
git clone [https://github.com/mage-ayuxh11/Battguard.git](https://github.com/mage-ayuxh11/Battguard.git)
cd Battguard
notepad install.ps1
powershell -ExecutionPolicy Bypass -File .\install.ps1
```
</details>

---

## Customizing Detected Games

Add any extra native game, emulator, or app process name (one per line) to:
- **Linux:** `/etc/battguard/games.list`
- **Windows:** `C:\ProgramData\BattGuard\games.txt`

Optional pre-launch wrapper: set `battguard-run %command%` in Steam Launch Options to prompt before the game window opens.

---

## Useful Commands

- `battguard status` — Check laptop battery health %, current charge, cycle count, charge cap, and CPU boost.
- `sudo battguard apply-limit 80` — Change your Linux charge limit (50–100% on supported hardware).
- `systemctl is-active battguard-watch.service` — Confirm the watcher is `inactive` on AC power.

---

## Frequently Asked Questions (FAQ)

### How do I check my laptop battery health on Linux?
Run `battguard status` in any terminal. It calculates real battery health from design capacity vs. full charge capacity and displays your cycle count, charge threshold, and CPU boost status.

### How do I stop games from running on battery power?
Once BattGuard is installed, it automatically detects when you launch a game while unplugged and shows a warning popup. Click **Close Game (Plug In)** to stop it immediately.

### What if I want to play lightweight GBA or browser games on battery?
Click **Play on Battery Anyway** on the popup. BattGuard allows that game for the rest of your unplugged session without asking again, and browser tabs are not blocked by default.

### Does BattGuard slow down my laptop or drain battery in the background?
No. While plugged into AC power, BattGuard uses 0% CPU and 0% RAM because the watcher service is stopped by hardware power events.

### Does the 85% charge limit work on HP, Lenovo, ASUS, and Dell laptops?
Linux kernel charge limits work automatically on ThinkPad, Lenovo IdeaPad, ASUS, MSI, Dell, and System76 laptops. On HP laptops (such as HP Omen/Victus) where battery care is controlled by firmware, BattGuard detects BIOS management and focuses on power profiles, turbo boost, and game protection.

---

## Uninstall

- **Linux:** `curl -fsSL https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.sh | sudo bash`
- **Windows:** Double-click `Uninstall-BattGuard.bat` or run `irm https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.ps1 | iex` in Admin PowerShell.

## License
MIT License — see [LICENSE](LICENSE).
