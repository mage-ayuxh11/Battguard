cd ~/battguard
printf '%s\n' \
'from pathlib import Path' \
'readme = """<div align="center">' \
'' \
'  <h1>⚡ BattGuard</h1>' \
'  <p><strong>Zero-overhead laptop battery protector, health checker &amp; automatic game-on-battery guard for Linux &amp; Windows.</strong></p>' \
'' \
'  <p>' \
'    <img src="https://img.shields.io/badge/OS-Linux%20%7C%20Windows-blue?style=for-the-badge" alt="Linux and Windows" />' \
'    <img src="https://img.shields.io/badge/AC%20Overhead-0%25%20CPU%20%2F%20RAM-3fb950?style=for-the-badge" alt="Zero AC Overhead" />' \
'    <img src="https://img.shields.io/github/v/tag/mage-ayuxh11/Battguard?label=Version&style=for-the-badge&color=8957e5" alt="Version" />' \
'    <img src="https://img.shields.io/github/license/mage-ayuxh11/Battguard?style=for-the-badge&color=d29922" alt="MIT License" />' \
'  </p>' \
'' \
'  <p>' \
'    <a href="#-quick-install">Quick Install</a> •' \
'    <a href="#-what-it-does">Features</a> •' \
'    <a href="#-how-battguard-compares">Compare</a> •' \
'    <a href="#-commands--customization">Commands</a> •' \
'    <a href="#-faq">FAQ</a> •' \
'    <a href="https://mage-ayuxh11.github.io/Battguard/">Website</a>' \
'  </p>' \
'' \
'</div>' \
'' \
'---' \
'' \
'<div align="center">' \
'  <table>' \
'    <tr>' \
'      <td align="center" width="42%">' \
'        <img src="assets/popup.png" alt="BattGuard Gaming on Battery Popup" height="270" /><br />' \
'        <sub><b>Automatic Game-on-Battery Prompt</b></sub>' \
'      </td>' \
'      <td align="center" width="58%">' \
'        <img src="assets/status.png" alt="BattGuard Battery Health Report" width="100%" /><br />' \
'        <sub><b>Instant Battery Health &amp; Boost Report</b></sub>' \
'      </td>' \
'    </tr>' \
'  </table>' \
'</div>' \
'' \
'> [!IMPORTANT]' \
'> **0% Background Overhead on AC Power:** BattGuard is driven by native OS hardware events (`udev` on Linux, Kernel-Power Event ID `105` on Windows). The watcher stays completely `inactive` while plugged in and wakes up only when you unplug.' \
'' \
'---' \
'' \
'## 🚀 Quick Install' \
'' \
'### Linux (CachyOS, Arch, Ubuntu, Debian, Fedora, Mint)' \
'```bash' \
'curl -fsSL [https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.sh](https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.sh) | sudo bash' \
'```' \
'' \
'### Windows 10 & 11' \
'**Easiest (No Terminal):** Download `Install-BattGuard.bat` from the [**Releases**](https://github.com/mage-ayuxh11/Battguard/releases) page and double-click it.' \
'' \
'**Or via PowerShell (Run as Administrator):**' \
'```powershell' \
'irm [https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.ps1](https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/install.ps1) | iex' \
'```' \
'' \
'<details>' \
'<summary><strong>🔍 Prefer to inspect the code before running? (Safe 2-Step Install)</strong></summary>' \
'<br />' \
'' \
'**Linux:**' \
'```bash' \
'git clone [https://github.com/mage-ayuxh11/Battguard.git](https://github.com/mage-ayuxh11/Battguard.git)' \
'cd Battguard' \
'less install.sh' \
'sudo bash install.sh' \
'```' \
'' \
'**Windows (Admin PowerShell):**' \
'```powershell' \
'git clone [https://github.com/mage-ayuxh11/Battguard.git](https://github.com/mage-ayuxh11/Battguard.git)' \
'cd Battguard' \
'notepad install.ps1' \
'powershell -ExecutionPolicy Bypass -File .BSLASHinstall.ps1' \
'```' \
'</details>' \
'' \
'---' \
'' \
'## ✨ What It Does' \
'' \
'| Capability | How It Protects Your Laptop |' \
'| :--- | :--- |' \
'| **🎮 Automatic Game Guard** | Detects games launched on battery (Steam, Heroic, Lutris, Wine/Proton, Epic, Riot, GOG, Xbox, emulators) with zero launcher config. Prompts you to **Close Game (Plug In)** or **Play on Battery Anyway** for light GBA/indie titles. |' \
'| **🔋 Instant Unplug Detection** | Reads hardware AC power-line sensors (`ACAD/online` on Linux, `PowerLineStatus` on Windows), triggering protection the second you unplug—even at 100% charge. |' \
'| **🌡️ Auto Profiles & Thermal Cap** | **Linux:** Switches to `power-saver` and disables CPU Turbo Boost on battery; restores `performance` + Turbo Boost on AC.<br />**Windows:** Caps DC CPU max state at 80% and disables DC Turbo Boost to curb heat and voltage sag. |' \
'| **🛡️ 85% Charge Limit (Linux)** | Automatically sets an 85% charge threshold on supported laptops (ThinkPad, ASUS, MSI, Dell, IdeaPad, System76) and respects BIOS battery care on HP laptops. |' \
'| **📊 Battery Health Report** | Run `battguard status` anytime to inspect real battery health %, current charge, cycle count, charge cap, and CPU boost state. |' \
'' \
'---' \
'' \
'## ⚖️ How BattGuard Compares' \
'' \
'| Feature | ⚡ BattGuard | TLP | auto-cpufreq |' \
'| :--- | :---: | :---: | :---: |' \
'| **0% background daemon overhead on AC** | ✅ Yes | ✅ Yes | ❌ Always running |' \
'| **Automatic game-on-battery popup** | ✅ Yes | ❌ No | ❌ No |' \
'| **Cross-platform (Linux + Windows)** | ✅ Both | ❌ Linux only | ❌ Linux only |' \
'| **One-command battery health check** | ✅ `battguard status` | ✅ `tlp-stat -b` | ⚠️ Basic |' \
'| **Zero-config install** | ✅ Yes | ⚠️ Needs tuning | ✅ Yes |' \
'' \
'---' \
'' \
'## 🛠️ Commands & Customization' \
'' \
'| Command / File | Purpose |' \
'| :--- | :--- |' \
'| `battguard status` | Show battery health %, charge %, cycle count, charge limit, and CPU boost |' \
'| `sudo battguard apply-limit 80` | Change Linux charge limit (50–100% on supported hardware) |' \
'| `systemctl is-active battguard-watch.service` | Verify the Linux watcher is `inactive` on AC power |' \
'| `/etc/battguard/games.list` *(Linux)* | Add custom native Linux game or emulator process names (one per line) |' \
'| `C:BSLASHProgramDataBSLASHBattGuardBSLASHgames.txt` *(Windows)* | Add custom Windows `.exe` process names (one per line) |' \
'| `battguard-run %command%` *(Optional)* | Steam Launch Option to prompt *before* a game window even opens |' \
'' \
'---' \
'' \
'## ❓ FAQ' \
'' \
'<details>' \
'<summary><strong>How do I check my laptop battery health on Linux?</strong></summary>' \
'<p>Run <code>battguard status</code> in any terminal. It calculates real battery wear from design capacity vs. full charge capacity and prints cycle count, charge threshold, and CPU boost status.</p>' \
'</details>' \
'' \
'<details>' \
'<summary><strong>What if I want to play lightweight GBA or browser games on battery?</strong></summary>' \
'<p>Click <b>Play on Battery Anyway</b> on the popup. BattGuard allows that game for the rest of your unplugged session without asking again, and normal browser tabs are never blocked.</p>' \
'</details>' \
'' \
'<details>' \
'<summary><strong>Does BattGuard drain battery or use RAM in the background?</strong></summary>' \
'<p>No. While plugged in, the watcher exits completely (0% CPU / 0% RAM). While unplugged, it sleeps between lightweight 2-second checks with idle I/O priority.</p>' \
'</details>' \
'' \
'<details>' \
'<summary><strong>Does the 85% charge limit work on HP, Lenovo, ASUS, and Dell laptops?</strong></summary>' \
'<p>Kernel charge limits apply automatically on ThinkPad, Lenovo IdeaPad, ASUS, MSI, Dell, and System76 laptops. On HP laptops (such as HP Omen/Victus) where battery care is managed by firmware, BattGuard detects BIOS management and handles power profiles, turbo boost, and game protection.</p>' \
'</details>' \
'' \
'---' \
'' \
'## 🗑️ Uninstall' \
'' \
'- **Linux:** `curl -fsSL https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.sh | sudo bash`' \
'- **Windows:** Double-click `Uninstall-BattGuard.bat` or run `irm https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/uninstall.ps1 | iex` in Admin PowerShell.' \
'' \
'---' \
'' \
'<div align="center">' \
'  <sub>MIT Licensed • If BattGuard saved your laptop battery, consider giving it a ⭐ on GitHub!</sub>' \
'</div>' \
'"""' \
'Path("README.md").write_text(readme.replace("BSLASH", chr(92)), encoding="utf-8")' \
'print("POLISHED_README_OK")' \
> /tmp/polish_readme.py
python3 /tmp/polish_readme.py
rm -f /tmp/polish_readme.py
