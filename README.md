# BattGuard — Zero-Overhead Laptop Battery Protector

**BattGuard** is a lightweight, event-driven battery protection tool for **Linux** and **Windows**. Run **one command once** and forget about it—zero background overhead while plugged in, and automatic game protection the moment you unplug.

## What It Does Automatically

1. **Automatic Game-on-Battery Guard (No Manual Setup Required):** Automatically detects when you launch a game while unplugged (Steam, Heroic, Lutris, Wine/Proton, Epic, Riot, GOG, Xbox, emulators, and custom titles) and pops up an interactive prompt:
   - **Close Game (Plug In)** *(Default)* — Closes the game to protect your battery from high-current wear and voltage drops.
   - **Play on Battery Anyway** — Lets lightweight games (like GBA emulators or indie games) run uninterrupted for the rest of that unplugged session.
2. **0% CPU & RAM Overhead on AC Power:** Driven by native OS hardware events (`udev` on Linux, Kernel-Power Event ID `105` on Windows). The game watcher only starts when you unplug and exits completely (`inactive`) as soon as you plug back in.
3. **Instant Unplug Detection Even at 100%:** Checks hardware AC power-line sensors (`ACAD/online` on Linux, `PowerLineStatus` on Windows) so protection activates immediately when you disconnect your charger—even while your battery still reports 100%.
4. **Automatic Power Profiles & Thermal Protection:**
   - **Linux:** Switches to **Power Saver** and disables **CPU Turbo Boost** on battery; restores **Performance** (with `balanced` fallback) and re-enables CPU Turbo Boost when plugged in.
   - **Windows:** Caps DC CPU max state at 80%, disables DC Turbo Boost, and prevents deep discharges and Modern Standby "hot bag" drain.
5. **85% Charge Cap (Linux):** Automatically sets an 85% charge limit on supported Linux laptops (ThinkPad, ASUS, MSI, Dell, Lenovo IdeaPad, System76) and respects BIOS-managed charge optimizers on HP laptops.

---

## One-Line Installation

### Linux (CachyOS, Arch, Ubuntu, Debian, Fedora, Mint)
```bash
curl -fsSL [https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.sh](https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.sh) | sudo bash
```

### Windows 10 & 11 (Run PowerShell as Administrator)
```powershell
irm [https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.ps1](https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.ps1) | iex
```

---

## Customizing Detected Games

Steam, Wine/Proton `.exe` games, and major PC game folders are detected automatically. To add native Linux games, extra emulators, or custom executables, add one process name per line to:

- **Linux:** `/etc/battguard/games.list`
- **Windows:** `C:\ProgramData\BattGuard\games.txt`

---

## Optional: Pre-Launch Wrapper (`battguard-run`)

Automatic detection already catches games with zero launcher configuration. If you prefer blocking a game *before* its window even opens, you can optionally wrap it with `battguard-run`:

- **Steam (Linux & Windows):** Game **Properties** -> **Launch Options** -> `battguard-run %command%`
- **Lutris / Heroic (Linux):** Add `/usr/local/bin/battguard-run` as the **Wrapper / Command Prefix**
- **CLI Override:** `battguard-run --force <command>` skips the battery prompt.

---

## Useful Commands

- `battguard status` — View battery health %, current charge, cycle count (Linux), charge threshold status, and CPU boost state.
- `sudo battguard apply-limit 80` — Change your Linux charge limit to any value between 50% and 100% (supported hardware).
- `systemctl is-active battguard-watch.service` — Verify the Linux watcher is `inactive` on AC and `active` only while unplugged.
- `battguard-run <app>` — Prompt before launching any heavy app or game on battery.

---

## Uninstall

### Linux
```bash
curl -fsSL [https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.sh](https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.sh) | sudo bash
```

### Windows (Run PowerShell as Administrator)
```powershell
irm [https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.ps1](https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.ps1) | iex
```

---

## License
MIT License — see [LICENSE](LICENSE).
