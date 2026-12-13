<div align="center">

<h1>⚡ BattGuard</h1>
<p><strong>Zero-overhead laptop battery protector, offline HTML wear ledger &amp; automatic game-on-battery guard for Linux &amp; Windows.</strong></p>

<p>
  <img src="https://img.shields.io/badge/OS-Linux%20%7C%20Windows-0969da?style=for-the-badge" alt="Linux and Windows" />
  <img src="https://img.shields.io/badge/AC%20Overhead-0%25%20CPU%20%2F%20RAM-2da44e?style=for-the-badge" alt="Zero AC Overhead" />
  <img src="https://img.shields.io/github/v/tag/mage-ayuxh11/Battguard?label=Version&style=for-the-badge&color=8250df" alt="Version" />
  <img src="https://img.shields.io/github/license/mage-ayuxh11/Battguard?style=for-the-badge&color=bf8700" alt="MIT License" />
</p>

<p>
  <a href="#quick-install">Quick Install</a> &bull;
  <a href="#what-it-does">Features</a> &bull;
  <a href="#how-battguard-compares">Compare</a> &bull;
  <a href="#commands--customization">Commands</a> &bull;
  <a href="#faq">FAQ</a> &bull;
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
> **0% Background Overhead on AC Power:** BattGuard is driven by native OS hardware events (`udev` on Linux, Kernel-Power Event ID `105` on Windows). The watcher stays completely `inactive` while plugged in and wakes up only when you unplug.

---

## Quick Install

### Linux (CachyOS, Arch, Ubuntu, Debian, Fedora, Mint)
```bash
curl -fsSL https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.sh | sudo bash
```

### Windows 10 & 11
**Easiest (No Terminal):** Download `Install-BattGuard.bat` from the [**Releases**](https://github.com/mage-ayuxh11/Battguard/releases) page and double-click it.

**Or via PowerShell (Run as Administrator):**
```powershell
irm https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.ps1 | iex
```

<details>
<summary><strong>Prefer to inspect the code before running? (Safe 2-Step Install)</strong></summary>
<br />

**Linux:**
```bash
git clone https://github.com/mage-ayuxh11/Battguard.git
cd Battguard
less install.sh
sudo bash install.sh
```

**Windows (Admin PowerShell):**
```powershell
git clone https://github.com/mage-ayuxh11/Battguard.git
cd Battguard
notepad install.ps1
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
| **🎮 Automatic Game Guard** | Detects games launched on battery with zero launcher config (**Linux:** Steam `AppId=`, Wine/Proton `.exe` via Heroic/Lutris, and `/etc/battguard/games.list`; **Windows:** Steam, Epic, Riot, GOG, Xbox, emulators, and `games.txt`). Prompts you to **Close Game (Plug In)** or **Play on Battery Anyway** for light GBA/indie titles. |
| **🔋 Instant Unplug Detection** | Reads hardware AC power-line sensors (`Mains`/`USB`/`USB_PD` `online` on Linux, `PowerLineStatus` on Windows), triggering protection the second you unplug—even at 100% charge. |
| **🌡️ Auto Profiles & Thermal Cap** | **Linux:** Switches to `power-saver` and disables CPU Turbo Boost on battery; restores `performance`/`balanced` + Turbo Boost on AC.<br />**Windows:** Caps DC CPU max state at 80% and disables DC Turbo Boost to curb heat and voltage sag. |
| **🛡️ 85% Charge Limit (Linux)** | Automatically sets an 85% charge threshold on supported laptops (ThinkPad, ASUS, MSI, Dell, System76), toggles Lenovo IdeaPad Conservation Mode (~60%), and respects BIOS battery care on HP laptops. Custom limits set via `apply-limit` persist across reboots and AC replugs. |
| **📊 Offline HTML Wear Ledger** | Run `battguard report --open` to generate a self-contained HTML diagnostic report with degradation curves, monthly usage tables, and wear forecasts. Parses native `powercfg` XML history on Windows and zero-overhead daily/plug CSV logs on Linux. |
| **⚡ Instant CLI Status** | Run `battguard status` anytime to check battery health %, current charge, cycle count, charge limit, and CPU boost state. |

---

## How BattGuard Compares

| Feature | ⚡ BattGuard | TLP | auto-cpufreq |
| :--- | :---: | :---: | :---: |
| **0% background daemon overhead on AC** | ✅ Yes | ✅ Yes | ❌ Always running |
| **Automatic game-on-battery popup** | ✅ Yes | ❌ No | ❌ No |
| **Cross-platform (Linux + Windows)** | ✅ Both | ❌ Linux only | ❌ Linux only |
| **One-command battery health check** | ✅ `battguard status` | ✅ `tlp-stat -b` | ⚠️ Basic |
| **Offline HTML degradation report** | ✅ `battguard report` | ❌ No | ❌ No |
| **Zero-config install** | ✅ Yes | ⚠️ Needs tuning | ✅ Yes |

---

## Commands & Customization

| Command / File | Purpose |
| :--- | :--- |
| `battguard status` | Show battery health %, charge %, cycle count, charge limit, and CPU boost |
| `battguard report --open` | Generate and open the offline HTML Hardware Battery Ledger (supports `--out <path>` & `--json` on Linux & Windows) |
| `sudo battguard apply-limit 80` | Change and persist Linux charge limit (50–100% on supported hardware) across reboots and AC replugs |
| `sudo battguard set-boost <on\|off>` | Toggle CPU Turbo Boost manually on Linux |
| `systemctl is-active battguard-watch.service` | Verify the Linux watcher is `inactive` on AC power |
| `/etc/battguard/games.list` *(Linux)* | Add custom native Linux game or emulator process names (one per line) |
| `%ProgramData%\BattGuard\games.txt` *(Windows)* | Add custom Windows `.exe` process names (one per line; `C:\ProgramData\BattGuard\games.txt`) |
| `battguard-run [--force] %command%` *(Optional)* | Steam Launch Option to prompt *before* a game window even opens (`--force` bypasses prompt) |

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
<p>No. While plugged in, the watcher exits completely (0% CPU / 0% RAM). While unplugged, it sleeps between lightweight 2-second checks with idle I/O priority.</p>
</details>

<details>
<summary><strong>Does the 85% charge limit work on HP, Lenovo, ASUS, and Dell laptops?</strong></summary>
<p>Kernel charge limits apply automatically on ThinkPad, Lenovo IdeaPad, ASUS, MSI, Dell, and System76 laptops. On HP laptops (such as HP Omen/Victus) where battery care is managed by firmware, BattGuard detects BIOS management and handles power profiles, turbo boost, and game protection.</p>
</details>

---

## Uninstall

- **Linux:** `curl -fsSL https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.sh | sudo bash`
- **Windows:** Double-click `Uninstall-BattGuard.bat` or run `irm https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.ps1 | iex` in Admin PowerShell.

---

<div align="center">
  <sub>MIT Licensed &bull; If BattGuard saved your laptop battery, consider giving it a ⭐ on GitHub!</sub>
</div>
