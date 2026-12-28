<div align="center">

<h1>⚡ BattGuard</h1>
<p><strong>Event-driven laptop battery protector, offline HTML wear ledger &amp; automatic game-on-battery guard for Linux &amp; Windows.</strong></p>

<p>
  <img src="https://img.shields.io/badge/OS-Linux%20%7C%20Windows-0969da?style=for-the-badge" alt="Linux and Windows" />
  <img src="https://img.shields.io/badge/AC%20Overhead-0%25%20CPU%20%2F%20RAM-2da44e?style=for-the-badge" alt="Zero AC Overhead" />
  <img src="https://img.shields.io/github/v/tag/mage-ayuxh11/Battguard?label=Version&style=for-the-badge&color=8250df" alt="Version" />
  <img src="https://img.shields.io/github/license/mage-ayuxh11/Battguard?style=for-the-badge&color=bf8700" alt="MIT License" />
</p>

<p>
  <a href="#quick-install">Quick Install</a> &bull;
  <a href="#what-it-does">Features</a> &bull;
  <a href="#coexistence--scope-tlp-tuned-powerdevil-oem-apps">Coexistence &amp; Scope</a> &bull;
  <a href="#privilege-model--security">Security</a> &bull;
  <a href="#commands--customization">Commands</a> &bull;
  <a href="https://mage-ayuxh11.github.io/Battguard/">Website</a>
</p>

</div>

---

<div align="center">
  <table>
    <tr>
      <td align="center" width="42%">
        <img src="assets/popup.png" alt="BattGuard Gaming on Battery Popup" height="270" /><br />
        <sub><b>Automatic Game-on-Battery Prompt</b></sub>
      </td>
      <td align="center" width="58%">
        <img src="assets/status.png" alt="BattGuard Battery Health Report" width="100%" /><br />
        <sub><b>Instant Battery Health &amp; Boost Report</b></sub>
      </td>
    </tr>
  </table>
</div>

<div align="center">
  <img src="assets/report.png" alt="BattGuard Offline HTML Battery Diagnostic Ledger" width="82%" /><br />
  <sub><b>Offline HTML Hardware Battery Ledger (<code>battguard report --open</code>)</b></sub>
</div>

> [!IMPORTANT]
> **Runtime Overhead:** 0% CPU/RAM idle on AC (event-driven `udev` / Event `105` + daily log timer); lightweight 3s `/proc` watcher only while unplugged.

---

## Quick Install (`v2.0.2`)

Both standalone installers fetch files from the pinned `v2.0.2` release tag and verify download integrity/corruption against `SHA256SUMS` before installing (note: `SHA256SUMS` checks download integrity rather than cryptographic code signing).

### Linux (CachyOS, Arch, Ubuntu, Debian, Fedora, Mint)
```bash
curl -fsSL https://raw.githubusercontent.com/mage-ayuxh11/Battguard/v2.0.2/install.sh | sudo bash
```

**Game-Guard-Only Mode** *(recommended if you already use TLP, tuned, auto-cpufreq, or asusctl)*:
```bash
curl -fsSL https://raw.githubusercontent.com/mage-ayuxh11/Battguard/v2.0.2/install.sh | sudo bash -s -- --game-guard-only
```

### Windows 10 & 11
**Easiest (No Terminal):** Download `Install-BattGuard.bat` from the [**v2.0.2 Release**](https://github.com/mage-ayuxh11/Battguard/releases/tag/v2.0.2) and double-click it.

**Or via PowerShell (Run as Administrator):**
```powershell
irm https://raw.githubusercontent.com/mage-ayuxh11/Battguard/v2.0.2/install.ps1 | iex
```

> [!NOTE]
> **Windows SmartScreen Transparency:** `Install-BattGuard.bat`, `Uninstall-BattGuard.bat`, and the PowerShell scripts are **unsigned** open-source scripts (no commercial EV code-signing certificate). Windows Defender SmartScreen may show *"Windows protected your PC"* on downloaded `.bat` files — click **More info → Run anyway** after inspecting the source, or verify hashes manually using `SHA256SUMS`.

<details>
<summary><strong>Prefer to inspect and verify SHA256SUMS locally before running?</strong></summary>
<br />

**Linux:**
```bash
git clone --branch v2.0.2 --depth 1 https://github.com/mage-ayuxh11/Battguard.git
cd Battguard
sha256sum -c SHA256SUMS
sudo bash install.sh          # or: sudo bash install.sh --game-guard-only
```

**Windows (Admin PowerShell):**
```powershell
git clone --branch v2.0.2 --depth 1 https://github.com/mage-ayuxh11/Battguard.git
cd Battguard
Get-FileHash .\install.ps1 -Algorithm SHA256
# Compare against SHA256SUMS, then run:
powershell -ExecutionPolicy Bypass -File .\install.ps1
```
</details>

### View Your Battery Ledger (Linux & Windows)

After installing, generate and open your offline HTML battery wear report anytime:

```bash
battguard report --open
```

---

## What It Does

| Capability | How It Protects Your Laptop |
| :--- | :--- |
| **🎮 Automatic Game Guard** | Detects games launched on battery with zero launcher config (**Linux:** Steam `AppId=`, Wine/Proton/Nadare/Heroic/Lutris `.exe` binaries even with trailing flags, `/proc/<pid>/exe`, and `/etc/battguard/games.list`; **Windows:** Steam, Epic, Riot, GOG, Xbox, emulators, and `games.txt`). Opens a centered modal/topmost prompt to **Close Game (Plug In)** or **Play on Battery Anyway** without freezing exclusive-fullscreen windows. |
| **🔋 Instant Unplug Detection** | Reads hardware AC power-line sensors (`Mains`/`USB`/`USB_PD` `online` on Linux, `PowerLineStatus` on Windows), triggering protection the second you unplug—even at 100% charge. |
| **🌡️ Auto Profiles & Thermal Cap** | **Linux (full mode):** Switches to `power-saver` and disables CPU Turbo Boost on battery; restores `performance`/`balanced` + Turbo Boost on AC.<br />**Windows:** Snapshots your original active scheme DC settings to `power-backup.json`, then caps DC CPU max state at 80% and disables DC Turbo Boost to curb heat and voltage sag. |
| **🛡️ 85% Charge Limit (Linux)** | In full mode, sets an 85% charge threshold on supported laptops (ThinkPad, ASUS, MSI, Dell, System76), toggles Lenovo IdeaPad Conservation Mode (~60%), and detects HP BIOS management. Skipped automatically when installed with `--game-guard-only`. |
| **📊 Offline HTML Wear Ledger** | Run `battguard report --open` to generate a single-column Hardware Battery Ledger with capacity curves, monthly usage tables, and wear forecasts gated behind 30+ days of logged data (with a 2–5% BMS recalibration & temperature caveat). Supports `--json` with identical top-level and `meta` schema keys on Linux & Windows. |
| **⚡ Instant CLI Status** | Run `battguard status` anytime to check battery health %, current charge, cycle count, charge limit, and CPU boost state. |

---

## Coexistence & Scope (TLP, tuned, PowerDevil, OEM Apps)

BattGuard is **not** a replacement for comprehensive Linux power-tuning daemons (`tlp`, `tuned`, `auto-cpufreq`, `asusctl`) or KDE PowerDevil / OEM Windows suites (Lenovo Vantage, G-Helper, Dell Power Manager):

- **What full power managers own:** PCIe ASPM, USB autosuspend, SATA/NVMe link power, governor/EPP curves, fan curves, and OEM charge thresholds.
- **What BattGuard owns uniquely:** Event-driven **game-on-battery interception** (`battguard-watch` / `BattGuard-Watch`), pre-launch Steam wrapper (`battguard-run`), and the **offline HTML Hardware Battery Ledger** (`battguard report`).
- **Linux `--game-guard-only` mode:** During installation, `install.sh` checks for active `tlp`, `tuned`, `auto-cpufreq`, and `asusd` services. Passing `--game-guard-only` writes `game-guard-only` to `/etc/battguard/mode`, disables `battguard-limit.service`, and keeps `battguard-event` from calling `powerprofilesctl`, `set-boost`, or `apply-limit`—giving you pure game-on-battery protection and wear logging with zero sysfs conflicts.
- **Windows OEM coexistence:** BattGuard tunes standard Windows `powercfg` DC processor/battery indices (and restores your exact pre-install snapshot on uninstall) while leaving vendor BIOS/EC charge-limit apps (Vantage, G-Helper, MyASUS, Dell Power Manager) in full control of charge caps.

---

## Privilege Model & Security

- **Integrity-verified standalone installs:** Both `install.sh` and `install.ps1` download `SHA256SUMS` from the pinned release ref (`BATTGUARD_REF`, default `v2.0.2`) and verify download integrity/corruption before copying to system paths (not cryptographic code signing; inspect scripts locally when in doubt).
- **Linux:** Root (`sudo`) is required during install/uninstall for `/etc/udev/rules.d`, `/etc/systemd/system`, `/usr/local/bin`, and writing kernel sysfs thresholds. `battguard-watch` drops to the logged-in desktop session via `runuser` for GUI dialogs (`zenity --modal`, `kdialog`, `notify-send`).
- **Windows:** Admin elevation is required during install/uninstall for Machine `PATH`, Task Scheduler registration, and backing up/updating `powercfg` DC values. `BattGuard-Watch` runs at **`-RunLevel Limited`** (standard user privilege; sufficient to prompt and close user-owned games), and `icacls` restricts write permissions on `%ProgramData%\BattGuard` to `SYSTEM` and `Administrators` (standard users have read/execute only).

---

## Repository Structure

```text
├── install.sh / uninstall.sh         # Thin Linux installer & uninstaller (SHA256 integrity-verified)
├── install.ps1 / uninstall.ps1       # Thin Windows installer & uninstaller (SHA256 integrity-verified + backup restore)
├── Install-BattGuard.bat             # Double-click Windows v2.0.2 launcher
├── Uninstall-BattGuard.bat           # Double-click Windows v2.0.2 uninstaller
├── SHA256SUMS                        # Release file checksums (generated by scripts/gen-checksums.sh)
├── linux/
│   ├── bin/                          # battguard, battguard-run, battguard-event, battguard-watch, battguard-report.py
│   ├── config/games.list             # Custom Linux native game names
│   ├── systemd/                      # battguard-limit, battguard-watch, battguard-log.{service,timer}
│   └── udev/99-battguard.rules       # AC/USB online change rule
├── windows/
│   ├── bin/                          # battguard.cmd, battguard-run.cmd
│   ├── config/games.txt              # Custom Windows game process names
│   └── scripts/                      # watch-games.ps1, check-ac.ps1, battguard-event.ps1, status.ps1, notify.ps1, battguard-report.ps1
├── scripts/gen-checksums.sh          # Deterministic SHA256SUMS generator & --check verifier
├── tests/test_battguard.py           # Cross-platform unittest/pytest suite
└── docs/index.html                   # GitHub Pages landing page
```

---

## Commands & Customization

| Command / File | Purpose |
| :--- | :--- |
| `battguard status` | Show battery health %, charge %, cycle count, charge limit, CPU boost, and install mode |
| `battguard report --open` | Generate and open the offline HTML Hardware Battery Ledger (supports `--out <path>` & `--json` on Linux & Windows) |
| `sudo battguard apply-limit 80` | Change and persist Linux charge limit (50–100% on supported hardware) across reboots and AC replugs |
| `sudo battguard set-boost <on\|off>` | Toggle CPU Turbo Boost manually on Linux |
| `systemctl is-active battguard-watch.service` | Verify the Linux watcher is `inactive` on AC power |
| `/etc/battguard/games.list` *(Linux)* | Add custom native Linux game or emulator process names (one per line) |
| `%ProgramData%\BattGuard\games.txt` *(Windows)* | Add custom Windows `.exe` process names (one per line; `C:\ProgramData\BattGuard\games.txt`) |
| `battguard-run [--force] %command%` *(Optional)* | Steam Launch Option to prompt *before* a game window initializes (`--force` bypasses prompt) |

---

## FAQ

<details>
<summary><strong>How do I check my laptop battery health on Linux?</strong></summary>
<p>Run <code>battguard status</code> in any terminal. It calculates real battery wear from design capacity vs. full charge capacity and prints cycle count, charge threshold, and CPU boost status.</p>
</details>

<details>
<summary><strong>What if I want to play lightweight GBA or browser games on battery?</strong></summary>
<p>Click <b>Play on Battery Anyway</b> on the popup. BattGuard allows that game for the rest of your unplugged session without asking again, and normal browser tabs are never blocked.</p>
</details>

<details>
<summary><strong>Does BattGuard drain battery or use RAM in the background?</strong></summary>
<p>No. 0% CPU/RAM on AC power; lightweight 3s <code>/proc</code> watcher only while unplugged (with idle CPU/I/O priority).</p>
</details>

<details>
<summary><strong>Why does the wear forecast wait for 30+ days of data?</strong></summary>
<p>Short-term battery capacity readings naturally fluctuate by 2–5% due to BMS recalibration and ambient temperature. Gating linear projections behind 30+ days avoids misleading wear slopes from a few days of noise.</p>
</details>

---

## Uninstall

- **Linux:** `curl -fsSL https://raw.githubusercontent.com/mage-ayuxh11/Battguard/v2.0.2/uninstall.sh | sudo bash` *(preserves `/etc/battguard/games.list` and `/var/lib/battguard` wear history by default; add `-s -- --purge` to delete them)*
- **Windows:** Double-click `Uninstall-BattGuard.bat` or run `irm https://raw.githubusercontent.com/mage-ayuxh11/Battguard/v2.0.2/uninstall.ps1 | iex` in Admin PowerShell (restores your original `power-backup.json` DC settings).

---

<div align="center">
  <sub>MIT Licensed &bull; If BattGuard saved your laptop battery, consider giving it a ⭐ on GitHub!</sub>
</div>
