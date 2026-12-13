#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID}" -ne 0 ]; then
    echo "Please run as root: sudo bash install.sh"
    exit 1
fi

echo "Installing BattGuard (Zero-Overhead Battery Guard)..."

# 1. Main CLI & status tool (/usr/local/bin/battguard)
cat << 'EOF' > /usr/local/bin/battguard
#!/usr/bin/env bash
set -u

get_battery_path() {
    local bat
    bat=$(ls -d /sys/class/power_supply/BAT* /sys/class/power_supply/macsmc-battery 2>/dev/null | head -n 1 || true)
    if [ -n "$bat" ]; then
        echo "$bat"
        return
    fi
    for ps in /sys/class/power_supply/*; do
        [ -d "$ps" ] || continue
        if [ "$(cat "$ps/type" 2>/dev/null || true)" = "Battery" ]; then
            echo "$ps"
            return
        fi
    done
}

get_conservation_path() {
    ls -d /sys/bus/platform/drivers/ideapad_acpi/*/conservation_mode 2>/dev/null | head -n 1 || true
}

get_ac_online() {
    local ps type online
    for ps in /sys/class/power_supply/*; do
        [ -f "$ps/online" ] || continue
        type=$(cat "$ps/type" 2>/dev/null || true)
        if [ "$type" = "Mains" ] || [ "$type" = "USB" ] || [ "$type" = "USB_PD" ]; then
            online=$(cat "$ps/online" 2>/dev/null || echo "0")
            if [ "$online" = "1" ]; then
                echo "1"
                return
            fi
        fi
    done
    echo "0"
}

BAT_PATH=$(get_battery_path)
IDEAPAD_CONSERVATION=$(get_conservation_path)
LIMIT_CONF="/etc/battguard/limit"

case "${1:-status}" in
    status)
        if [ -z "$BAT_PATH" ]; then
            echo "No battery detected on this system."
            exit 0
        fi

        STATUS=$(cat "$BAT_PATH/status" 2>/dev/null || echo "Unknown")
        CAPACITY=$(cat "$BAT_PATH/capacity" 2>/dev/null || echo "0")
        CYCLES=$(cat "$BAT_PATH/cycle_count" 2>/dev/null || echo "N/A")
        [ "$CYCLES" = "0" ] && CYCLES="N/A"

        if [ -f "$BAT_PATH/energy_full" ] && [ -f "$BAT_PATH/energy_full_design" ]; then
            FULL=$(cat "$BAT_PATH/energy_full" 2>/dev/null || echo 0)
            DESIGN=$(cat "$BAT_PATH/energy_full_design" 2>/dev/null || echo 0)
        elif [ -f "$BAT_PATH/charge_full" ] && [ -f "$BAT_PATH/charge_full_design" ]; then
            FULL=$(cat "$BAT_PATH/charge_full" 2>/dev/null || echo 0)
            DESIGN=$(cat "$BAT_PATH/charge_full_design" 2>/dev/null || echo 0)
        else
            FULL=0
            DESIGN=0
        fi

        HEALTH="N/A"
        if [ "$DESIGN" -gt 0 ] 2>/dev/null; then
            HEALTH=$(LC_ALL=C awk "BEGIN {printf \"%.1f%%\", ($FULL/$DESIGN)*100}")
        fi

        if [ -f "$BAT_PATH/charge_control_end_threshold" ]; then
            LIMIT_INFO="$(cat "$BAT_PATH/charge_control_end_threshold" 2>/dev/null || echo "?")%"
        elif [ -f "$BAT_PATH/charge_stop_threshold" ]; then
            LIMIT_INFO="$(cat "$BAT_PATH/charge_stop_threshold" 2>/dev/null || echo "?")%"
        elif [ -n "$IDEAPAD_CONSERVATION" ] && [ -f "$IDEAPAD_CONSERVATION" ]; then
            MODE=$(cat "$IDEAPAD_CONSERVATION" 2>/dev/null || echo "0")
            [ "$MODE" = "1" ] && LIMIT_INFO="Conservation Mode ON (~60%)" || LIMIT_INFO="Conservation Mode OFF (100%)"
        else
            VENDOR=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || echo "Generic")
            LIMIT_INFO="Managed by BIOS ($VENDOR)"
        fi

        BOOST_INFO="N/A"
        if [ -f /sys/devices/system/cpu/intel_pstate/no_turbo ]; then
            [ "$(cat /sys/devices/system/cpu/intel_pstate/no_turbo)" = "1" ] && BOOST_INFO="Disabled" || BOOST_INFO="Enabled"
        elif [ -f /sys/devices/system/cpu/cpufreq/boost ]; then
            [ "$(cat /sys/devices/system/cpu/cpufreq/boost)" = "0" ] && BOOST_INFO="Disabled" || BOOST_INFO="Enabled"
        fi

        echo "=== BattGuard Battery Report ==="
        echo "Device:         $(basename "$BAT_PATH")"
        echo "Power Status:   $STATUS"
        echo "Current Charge: ${CAPACITY}%"
        echo "Battery Health: $HEALTH"
        echo "Cycle Count:    $CYCLES"
        echo "Charge Limit:   $LIMIT_INFO"
        echo "CPU Boost:      $BOOST_INFO"
        ;;

    report)
      shift
      if ! command -v python3 >/dev/null 2>&1; then
        echo "BattGuard: python3 is required for battguard report." >&2
        exit 1
      fi
      exec python3 /usr/local/lib/battguard/report.py "$@" 
      ;;
    apply-limit)
        LIMIT="${2:-85}"
        if ! [[ "$LIMIT" =~ ^[0-9]+$ ]] || [ "$LIMIT" -lt 50 ] || [ "$LIMIT" -gt 100 ]; then
            echo "Limit must be a number between 50 and 100." >&2
            exit 1
        fi

        if [ -n "$BAT_PATH" ] && [ -f "$BAT_PATH/charge_control_end_threshold" ]; then
            if [ ! -w "$BAT_PATH/charge_control_end_threshold" ]; then
                echo "Permission denied writing charge threshold. Run with sudo: sudo battguard apply-limit $LIMIT" >&2
                exit 1
            fi
            if [ -f "$BAT_PATH/charge_control_start_threshold" ]; then
                START=$(cat "$BAT_PATH/charge_control_start_threshold" 2>/dev/null || echo "0")
                if [ "$START" -ge "$LIMIT" ] 2>/dev/null; then
                    echo "$((LIMIT - 5))" > "$BAT_PATH/charge_control_start_threshold" 2>/dev/null || true
                fi
            fi
            if echo "$LIMIT" > "$BAT_PATH/charge_control_end_threshold" 2>/dev/null; then
                mkdir -p /etc/battguard 2>/dev/null || true
                echo "$LIMIT" > "$LIMIT_CONF" 2>/dev/null || true
                echo "Charge threshold set to ${LIMIT}%."
            else
                echo "Failed to set charge threshold to ${LIMIT}%." >&2
                exit 1
            fi
        elif [ -n "$BAT_PATH" ] && [ -f "$BAT_PATH/charge_stop_threshold" ]; then
            if [ ! -w "$BAT_PATH/charge_stop_threshold" ]; then
                echo "Permission denied writing charge threshold. Run with sudo: sudo battguard apply-limit $LIMIT" >&2
                exit 1
            fi
            if echo "$LIMIT" > "$BAT_PATH/charge_stop_threshold" 2>/dev/null; then
                mkdir -p /etc/battguard 2>/dev/null || true
                echo "$LIMIT" > "$LIMIT_CONF" 2>/dev/null || true
                echo "Charge threshold set to ${LIMIT}%."
            else
                echo "Failed to set charge threshold to ${LIMIT}%." >&2
                exit 1
            fi
        elif [ -n "$IDEAPAD_CONSERVATION" ] && [ -f "$IDEAPAD_CONSERVATION" ]; then
            if [ ! -w "$IDEAPAD_CONSERVATION" ]; then
                echo "Permission denied writing Conservation Mode. Run with sudo: sudo battguard apply-limit $LIMIT" >&2
                exit 1
            fi
            if [ "$LIMIT" -lt 100 ]; then
                if echo 1 > "$IDEAPAD_CONSERVATION" 2>/dev/null; then
                    mkdir -p /etc/battguard 2>/dev/null || true
                    echo "$LIMIT" > "$LIMIT_CONF" 2>/dev/null || true
                    echo "Lenovo Conservation Mode enabled (~60% cap)."
                else
                    echo "Failed to enable Lenovo Conservation Mode." >&2
                    exit 1
                fi
            else
                if echo 0 > "$IDEAPAD_CONSERVATION" 2>/dev/null; then
                    mkdir -p /etc/battguard 2>/dev/null || true
                    echo "100" > "$LIMIT_CONF" 2>/dev/null || true
                    echo "Lenovo Conservation Mode disabled (100%)."
                else
                    echo "Failed to disable Lenovo Conservation Mode." >&2
                    exit 1
                fi
            fi
        else
            echo "No supported kernel charge-threshold sysfs interface found (BIOS-managed)."
        fi
        ;;

    set-boost)
        STATE="${2:-on}"
        if [ "$STATE" != "on" ] && [ "$STATE" != "off" ]; then
            echo "Usage: battguard set-boost <on|off>" >&2
            exit 1
        fi
        BOOST_INTEL="/sys/devices/system/cpu/intel_pstate/no_turbo"
        BOOST_CPUFREQ="/sys/devices/system/cpu/cpufreq/boost"
        if [ -f "$BOOST_INTEL" ] && [ ! -w "$BOOST_INTEL" ] && [ "$(id -u)" -ne 0 ]; then
            echo "Permission denied writing CPU boost state. Run with sudo." >&2
            exit 1
        fi
        if [ -f "$BOOST_CPUFREQ" ] && [ ! -w "$BOOST_CPUFREQ" ] && [ "$(id -u)" -ne 0 ]; then
            echo "Permission denied writing CPU boost state. Run with sudo." >&2
            exit 1
        fi
        if [ "$STATE" = "off" ]; then
            [ -w "$BOOST_INTEL" ] && echo 1 > "$BOOST_INTEL" 2>/dev/null || true
            [ -w "$BOOST_CPUFREQ" ] && echo 0 > "$BOOST_CPUFREQ" 2>/dev/null || true
        else
            [ -w "$BOOST_INTEL" ] && echo 0 > "$BOOST_INTEL" 2>/dev/null || true
            [ -w "$BOOST_CPUFREQ" ] && echo 1 > "$BOOST_CPUFREQ" 2>/dev/null || true
        fi
        ;;

    *)
        echo "Usage: battguard [status | report [--open] [--out PATH] [--json] | apply-limit <50-100> | set-boost <on|off>]"
        ;;
esac
EOF
chmod +x /usr/local/bin/battguard

# 2. Game-on-Battery Blocker (/usr/local/bin/battguard-run)
cat << 'EOF' > /usr/local/bin/battguard-run
#!/usr/bin/env bash
set -u

FORCE=0
if [ "${1:-}" = "--force" ]; then
    FORCE=1
    shift
fi

if [ "$#" -eq 0 ]; then
    echo "Usage: battguard-run [--force] <command>"
    exit 1
fi

BAT_PATH=$(ls -d /sys/class/power_supply/BAT* /sys/class/power_supply/macsmc-battery 2>/dev/null | head -n 1 || true)
if [ -z "$BAT_PATH" ]; then
    for ps in /sys/class/power_supply/*; do
        [ -d "$ps" ] || continue
        if [ "$(cat "$ps/type" 2>/dev/null || true)" = "Battery" ]; then
            BAT_PATH="$ps"
            break
        fi
    done
fi

# Desktop PC or no battery detected: always allow launch
if [ -z "$BAT_PATH" ] || [ "$FORCE" -eq 1 ]; then
    exec "$@"
fi

STATUS=$(cat "$BAT_PATH/status" 2>/dev/null || echo "Unknown")
ON_BATT=0
if [ "$STATUS" = "Discharging" ]; then
    ON_BATT=1
else
    FOUND_AC=0
    AC_ONLINE=0
    for ps in /sys/class/power_supply/*; do
        [ -f "$ps/online" ] || continue
        ptype=$(cat "$ps/type" 2>/dev/null || true)
        if [ "$ptype" = "Mains" ] || [ "$ptype" = "USB" ] || [ "$ptype" = "USB_PD" ]; then
            FOUND_AC=1
            if [ "$(cat "$ps/online" 2>/dev/null || echo 0)" = "1" ]; then
                AC_ONLINE=1
                break
            fi
        fi
    done
    [ "$FOUND_AC" -eq 1 ] && [ "$AC_ONLINE" -eq 0 ] && ON_BATT=1
fi
if [ "$ON_BATT" -eq 1 ]; then
    MSG="AC Charger is UNPLUGGED! Plug in your power adapter first to prevent battery wear and voltage drops.

Do you want to play on battery anyway?"
    ALLOW=0
    PROMPTED=0
    if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
        if command -v kdialog >/dev/null 2>&1; then
            PROMPTED=1
            kdialog --title "BattGuard: On Battery" --warningyesno "$MSG" --yes-label "Play on Battery Anyway" --no-label "Cancel (Plug In)" >/dev/null 2>&1 && ALLOW=1
        elif command -v zenity >/dev/null 2>&1; then
            PROMPTED=1
            zenity --question --title="BattGuard: On Battery" --text="$MSG" --ok-label="Play on Battery Anyway" --cancel-label="Cancel (Plug In)" --default-cancel >/dev/null 2>&1 && ALLOW=1
        elif command -v notify-send >/dev/null 2>&1; then
            notify-send -u critical -i battery-caution "BattGuard: Launch Blocked" "Charger unplugged! Use 'battguard-run --force <cmd>' to play on battery." 2>/dev/null || true
        fi
    fi
    if [ "$PROMPTED" -eq 0 ] && [ -t 0 ]; then
        printf "[BattGuard] Charger unplugged. Play on battery anyway? [y/N]: " >&2
        read -r ANS
        case "$ANS" in [yY]|[yY][eE][sS]) ALLOW=1 ;; esac
    fi
    if [ "$ALLOW" -eq 0 ]; then
        echo "[BattGuard] Launch cancelled while on battery." >&2
        exit 1
    fi
fi

exec "$@"
EOF
chmod +x /usr/local/bin/battguard-run

# 3. Event-Driven Power Handler (Triggered ONLY on AC plug/unplug)
cat << 'EOF' > /usr/local/bin/battguard-event
#!/usr/bin/env bash
set -u

STATE_FILE="/run/battguard.state"
LOCK_FILE="/run/battguard.lock"
LIMIT_CONF="/etc/battguard/limit"

exec 9>"$LOCK_FILE"
flock 9

read_ac_state() {
    local ac_online="0" found_ac=0 ps type bat_path status
    for ps in /sys/class/power_supply/*; do
        [ -f "$ps/online" ] || continue
        type=$(cat "$ps/type" 2>/dev/null || true)
        if [ "$type" = "Mains" ] || [ "$type" = "USB" ] || [ "$type" = "USB_PD" ]; then
            found_ac=1
            if [ "$(cat "$ps/online" 2>/dev/null || echo 0)" = "1" ]; then
                ac_online="1"
                break
            fi
        fi
    done

    if [ "$found_ac" -eq 0 ]; then
        bat_path=$(ls -d /sys/class/power_supply/BAT* /sys/class/power_supply/macsmc-battery 2>/dev/null | head -n 1 || true)
        if [ -z "$bat_path" ]; then
            for ps in /sys/class/power_supply/*; do
                [ -d "$ps" ] || continue
                if [ "$(cat "$ps/type" 2>/dev/null || true)" = "Battery" ]; then
                    bat_path="$ps"
                    break
                fi
            done
        fi
        [ -z "$bat_path" ] && return 1
        status=$(cat "$bat_path/status" 2>/dev/null || echo "")
        [ "$status" = "Discharging" ] && ac_online="0" || ac_online="1"
    fi

    [ "$ac_online" = "1" ] && echo "ac" || echo "battery"
}

NEW_STATE=$(read_ac_state) || exit 0

# Debounce: exit immediately if state did not actually change
PREV_STATE=$(cat "$STATE_FILE" 2>/dev/null || echo "")
if [ "$NEW_STATE" = "$PREV_STATE" ]; then
    exit 0
fi
sleep 1
NEW_STATE=$(read_ac_state) || exit 0
if [ "$NEW_STATE" = "$PREV_STATE" ]; then
    exit 0
fi
printf '%s\n' "$NEW_STATE" > "${STATE_FILE}.tmp" && mv -f "${STATE_FILE}.tmp" "$STATE_FILE"

# Wayland & X11 safe desktop notifications
send_alert() {
    local urgency="$1" icon="$2" title="$3" body="$4"
    command -v notify-send >/dev/null 2>&1 || return 0

    for dir in /run/user/*; do
        [ -S "$dir/bus" ] || continue
        local uid user
        uid=$(basename "$dir")
        [[ "$uid" =~ ^[0-9]+$ ]] && [ "$uid" -ge 1000 ] || continue
        user=$(id -nu "$uid" 2>/dev/null || true)
        [ -n "$user" ] || continue
        runuser -u "$user" -- env XDG_RUNTIME_DIR="$dir" DBUS_SESSION_BUS_ADDRESS="unix:path=$dir/bus" \
            notify-send -u "$urgency" -i "$icon" "$title" "$body" >/dev/null 2>&1 &
    done
}

if [ "$NEW_STATE" = "battery" ]; then
    command -v powerprofilesctl >/dev/null 2>&1 && powerprofilesctl set power-saver >/dev/null 2>&1 || true
    systemctl start --no-block battguard-watch.service 2>/dev/null || true
    /usr/local/bin/battguard set-boost off >/dev/null 2>&1 || true
    python3 /usr/local/lib/battguard/report.py --log ac-unplug >/dev/null 2>&1 || true
    send_alert "critical" "battery-caution" "Charger Disconnected" "Power Saver enabled and CPU boost paused. Plug in before gaming."
else
    command -v powerprofilesctl >/dev/null 2>&1 && { powerprofilesctl set performance || powerprofilesctl set balanced; } >/dev/null 2>&1 || true
    systemctl stop --no-block battguard-watch.service 2>/dev/null || true
    /usr/local/bin/battguard set-boost on >/dev/null 2>&1 || true
    LIMIT=$(cat "$LIMIT_CONF" 2>/dev/null || echo "85")
    [[ "$LIMIT" =~ ^[0-9]+$ ]] && [ "$LIMIT" -ge 50 ] && [ "$LIMIT" -le 100 ] || LIMIT="85"
    /usr/local/bin/battguard apply-limit "$LIMIT" >/dev/null 2>&1 || true
    python3 /usr/local/lib/battguard/report.py --log ac-plug >/dev/null 2>&1 || true
    send_alert "normal" "battery-good-charging" "Charger Connected" "Performance profile and CPU boost restored."
fi
EOF
chmod +x /usr/local/bin/battguard-event

# 4. Kernel udev Rule (Triggers only on AC/USB power online changes)
cat << 'EOF' > /etc/udev/rules.d/99-battguard.rules
SUBSYSTEM=="power_supply", ACTION=="change", ENV{POWER_SUPPLY_ONLINE}=="0|1", RUN+="/usr/bin/systemd-run --no-block /usr/local/bin/battguard-event"
EOF

# 5. Persist charge limit across reboots (for supported hardware)
cat << 'EOF' > /etc/systemd/system/battguard-limit.service
[Unit]
Description=Apply BattGuard Charge Threshold
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'LIMIT=$(cat /etc/battguard/limit 2>/dev/null || echo 85); exec /usr/local/bin/battguard apply-limit "$LIMIT"'

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now battguard-limit.service >/dev/null 2>&1 || true
udevadm control --reload-rules


mkdir -p /etc/battguard
if [ ! -f /etc/battguard/games.list ]; then
cat << "BGEOF" > /etc/battguard/games.list
mgba
mgba-qt
retroarch
pcsx2
rpcs3
dolphin-emu
ryujinx
ppsspp
minecraft
prismlauncher
cs2
dota2
BGEOF
fi
cat << "BGEOF" > /usr/local/bin/battguard-watch
#!/usr/bin/env python3
import os, shutil, signal, subprocess, time
from pathlib import Path
GAMES_LIST = Path("/etc/battguard/games.list")
ALLOW_FILE = Path("/run/battguard-allowed.list")
IGNORE_EXE = {
    "services.exe", "winedevice.exe", "plugplay.exe", "svchost.exe",
    "rpcss.exe", "explorer.exe", "conhost.exe", "tabtip.exe", "start.exe",
    "winemenubuilder.exe", "wineboot.exe", "rundll32.exe", "msiexec.exe",
    "steam.exe", "steamwebhelper.exe", "epicgameslauncher.exe",
    "eosoverlayrenderer-win64-shipping.exe", "eosoverlayrenderer-win32-shipping.exe",
    "crashreportclient.exe", "launcher.exe", "hyp.exe", "zfgamebrowser.exe",
}
def on_battery():
    ps_root = Path("/sys/class/power_supply")
    if ps_root.is_dir():
        found_ac = False
        for ps in sorted(ps_root.iterdir()):
            online, ptype = ps / "online", ps / "type"
            if online.is_file() and ptype.is_file():
                if ptype.read_text(errors="ignore").strip() in ("Mains", "USB", "USB_PD"):
                    found_ac = True
                    if online.read_text(errors="ignore").strip() == "1":
                        return False
        if found_ac:
            return True
        for ps in sorted(ps_root.iterdir()):
            if ps.name.startswith("BAT") or ps.name == "macsmc-battery" or ((ps / "type").is_file() and (ps / "type").read_text(errors="ignore").strip() == "Battery"):
                st = ps / "status"
                if st.is_file():
                    return st.read_text(errors="ignore").strip() == "Discharging"
    return False
def load_custom():
    if not GAMES_LIST.is_file(): return set()
    return {ln.strip().lower() for ln in GAMES_LIST.read_text(errors="ignore").splitlines() if ln.strip() and not ln.strip().startswith("#")}
def scan_games():
    custom = load_custom()
    found = []
    for entry in os.listdir("/proc"):
        if not entry.isdigit(): continue
        pid = int(entry)
        try:
            raw = Path(f"/proc/{pid}/cmdline").read_bytes()
            if not raw: continue
            parts = [p.decode("utf-8", "ignore") for p in raw.split(bytes([0])) if p]
            cmdline = " ".join(parts)
            comm = Path(f"/proc/{pid}/comm").read_text(errors="ignore").strip()
        except OSError: continue
        if "SteamLaunch" in cmdline and "AppId=" in cmdline:
            appid = next((t for t in parts if t.startswith("AppId=")), "Steam")
            found.append((pid, f"steam:{appid}", f"Steam Game ({appid})"))
            continue
        exe_name = None
        for token in parts:
            tc = token.replace(chr(92), "/").strip().strip(chr(34))
            if tc.lower().endswith(".exe"):
                base = os.path.basename(tc)
                if base.lower() not in IGNORE_EXE and not base.lower().startswith("crashreport"):
                    exe_name = base
                    break
        if exe_name:
            found.append((pid, f"exe:{exe_name.lower()}", exe_name))
            continue
        if comm and comm.lower() in custom:
            found.append((pid, f"bin:{comm.lower()}", comm))
    return found
def kill_tree(root_pid, sig):
    children = {}
    for entry in os.listdir("/proc"):
        if not entry.isdigit(): continue
        try:
            stat = Path(f"/proc/{entry}/stat").read_text(errors="ignore")
            ppid = int(stat[stat.rfind(")") + 2:].split()[1])
            children.setdefault(ppid, []).append(int(entry))
        except Exception: continue
    order = []
    def walk(p):
        for c in children.get(p, []): walk(c)
        order.append(p)
    walk(root_pid)
    for p in order:
        try: os.kill(p, sig)
        except OSError: pass
def find_xauthority(runtime_dir, uname):
    for candidate in (runtime_dir / "Xauthority", runtime_dir / "gdm" / "Xauthority", Path(os.path.expanduser(f"~{uname}")) / ".Xauthority"):
        if candidate.is_file():
            return str(candidate)
    for pattern in ("xauth_*", ".mutter-Xwaylandauth.*"):
        for hit in sorted(runtime_dir.glob(pattern)):
            if hit.is_file():
                return str(hit)
    return ""
def prompt_user(game_name):
    nl = chr(10)
    msg = f"AC Charger is UNPLUGGED! ({game_name}){nl}{nl}Plug in your adapter first to protect your battery.{nl}{nl}Do you want to play on battery anyway?"
    run_user = Path("/run/user")
    if not run_user.is_dir(): return True
    zenity_bin = shutil.which("zenity")
    kdialog_bin = shutil.which("kdialog")
    notify_bin = shutil.which("notify-send")
    for d in sorted(run_user.iterdir()):
        if not d.name.isdigit() or int(d.name) < 1000: continue
        try: uname = subprocess.check_output(["id", "-nu", d.name], text=True).strip()
        except Exception: continue
        wdisp = next((s.name for s in sorted(d.glob("wayland-*")) if not s.name.endswith(".lock")), "")
        xdir = Path("/tmp/.X11-unix")
        xdisp = next((":" + s.name[1:] for s in sorted(xdir.glob("X*"))), "") if xdir.is_dir() else ""
        if not wdisp and not xdisp: continue
        env_args = [f"XDG_RUNTIME_DIR={d}", f"DBUS_SESSION_BUS_ADDRESS=unix:path={d}/bus"]
        if wdisp: env_args.append(f"WAYLAND_DISPLAY={wdisp}")
        if xdisp:
            env_args.append(f"DISPLAY={xdisp}")
            xauth = find_xauthority(d, uname)
            if xauth: env_args.append(f"XAUTHORITY={xauth}")
        if zenity_bin:
            cmd = ["runuser", "-u", uname, "--", "env", *env_args, zenity_bin, "--question", "--title=BattGuard: Gaming on Battery", f"--text={msg}", "--ok-label=Play on Battery Anyway", "--cancel-label=Close Game (Plug In)", "--default-cancel"]
            rc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode
            if rc in (0, 1, 5): return rc == 0
        if kdialog_bin:
            cmd = ["runuser", "-u", uname, "--", "env", *env_args, kdialog_bin, "--title", "BattGuard: Gaming on Battery", "--warningyesno", msg, "--yes-label", "Play on Battery Anyway", "--no-label", "Close Game (Plug In)"]
            rc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode
            if rc in (0, 1): return rc == 0
        if notify_bin:
            cmd = ["runuser", "-u", uname, "--", "env", *env_args, notify_bin, "-u", "critical", "-i", "battery-caution", "BattGuard: Gaming on Battery", f"{game_name} is running on battery! Install zenity or kdialog for interactive prompts."]
            subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return True
    return True
def main():
    allowed = set()
    ALLOW_FILE.write_text("")
    while on_battery():
        unhandled = [(pid, k, n) for pid, k, n in scan_games() if k not in allowed]
        if unhandled:
            pid, key, name = unhandled[0]
            if prompt_user(name):
                allowed.add(key)
                ALLOW_FILE.write_text(chr(10).join(sorted(allowed)))
            else:
                targets = [gpid for gpid, gk, _ in unhandled if gk == key]
                for gpid in targets: kill_tree(gpid, signal.SIGTERM)
                time.sleep(2)
                for gpid in targets: kill_tree(gpid, signal.SIGKILL)
        time.sleep(2)
if __name__ == "__main__": main()
BGEOF
chmod +x /usr/local/bin/battguard-watch
cat << "BGEOF" > /etc/systemd/system/battguard-watch.service
[Unit]
Description=BattGuard Battery-Only Game Watcher
After=graphical.target
[Service]
Type=simple
ExecStart=/usr/local/bin/battguard-watch
Restart=no
Nice=19
IOSchedulingClass=idle
[Install]
WantedBy=multi-user.target
BGEOF
systemctl daemon-reload 2>/dev/null || true
systemctl disable --now battguard-watch.service 2>/dev/null || true
systemctl daemon-reload 2>/dev/null || true

echo "BattGuard installed successfully. Zero background CPU/RAM overhead."

# 6. Offline HTML Battery Report & Zero-Overhead Daily Logger
mkdir -p /usr/local/lib/battguard /var/lib/battguard
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || pwd)" 
if [ -f "$SCRIPT_DIR/battguard-report.py" ]; then
  cp "$SCRIPT_DIR/battguard-report.py" /usr/local/lib/battguard/report.py
elif [ -f "./battguard-report.py" ]; then
  cp "./battguard-report.py" /usr/local/lib/battguard/report.py
else
  curl -fsSL https://raw.githubusercontent.com/mage-ayuxh11/Battguard/main/battguard-report.py -o /usr/local/lib/battguard/report.py
fi
chmod +x /usr/local/lib/battguard/report.py

cat << 'EOF' > /etc/systemd/system/battguard-log.service
[Unit]
Description=BattGuard Daily Battery Health Snapshot

[Service]
Type=oneshot
ExecStart=/usr/bin/python3 /usr/local/lib/battguard/report.py --log daily
EOF

cat << 'EOF' > /etc/systemd/system/battguard-log.timer
[Unit]
Description=BattGuard Daily Battery Health Timer

[Timer]
OnCalendar=daily
RandomizedDelaySec=10m
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload 2>/dev/null || true
systemctl enable --now battguard-log.timer 2>/dev/null || true
rm -f /run/battguard.state
/usr/local/bin/battguard-event >/dev/null 2>&1 || true
python3 /usr/local/lib/battguard/report.py --log install >/dev/null 2>&1 || true

/usr/local/bin/battguard status
echo ""
echo "Run 'battguard report --open' anytime to view your offline HTML battery ledger."
