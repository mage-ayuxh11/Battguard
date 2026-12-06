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
    ls -d /sys/class/power_supply/BAT* /sys/class/power_supply/macsmc-battery 2>/dev/null | head -n 1 || true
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
IDEAPAD_CONSERVATION="/sys/bus/platform/drivers/ideapad_acpi/VPC2004:00/conservation_mode"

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
            FULL=$(cat "$BAT_PATH/energy_full")
            DESIGN=$(cat "$BAT_PATH/energy_full_design")
        elif [ -f "$BAT_PATH/charge_full" ] && [ -f "$BAT_PATH/charge_full_design" ]; then
            FULL=$(cat "$BAT_PATH/charge_full")
            DESIGN=$(cat "$BAT_PATH/charge_full_design")
        else
            FULL=0
            DESIGN=0
        fi

        HEALTH="N/A"
        if [ "$DESIGN" -gt 0 ] 2>/dev/null; then
            HEALTH=$(awk "BEGIN {printf \"%.1f%%\", ($FULL/$DESIGN)*100}")
        fi

        if [ -f "$BAT_PATH/charge_control_end_threshold" ]; then
            LIMIT_INFO="$(cat "$BAT_PATH/charge_control_end_threshold")%"
        elif [ -f "$BAT_PATH/charge_stop_threshold" ]; then
            LIMIT_INFO="$(cat "$BAT_PATH/charge_stop_threshold")%"
        elif [ -f "$IDEAPAD_CONSERVATION" ]; then
            MODE=$(cat "$IDEAPAD_CONSERVATION" 2>/dev/null || echo "0")
            [ "$MODE" = "1" ] && LIMIT_INFO="Conservation Mode ON (~60-80%)" || LIMIT_INFO="Conservation Mode OFF (100%)"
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

    apply-limit)
        LIMIT="${2:-85}"
        if ! [[ "$LIMIT" =~ ^[0-9]+$ ]] || [ "$LIMIT" -lt 50 ] || [ "$LIMIT" -gt 100 ]; then
            echo "Limit must be a number between 50 and 100."
            exit 1
        fi

        if [ -n "$BAT_PATH" ] && [ -f "$BAT_PATH/charge_control_end_threshold" ]; then
            if [ -f "$BAT_PATH/charge_control_start_threshold" ]; then
                START=$(cat "$BAT_PATH/charge_control_start_threshold" 2>/dev/null || echo "0")
                if [ "$START" -ge "$LIMIT" ] 2>/dev/null; then
                    echo "$((LIMIT - 5))" > "$BAT_PATH/charge_control_start_threshold" 2>/dev/null || true
                fi
            fi
            echo "$LIMIT" > "$BAT_PATH/charge_control_end_threshold" 2>/dev/null && \
                echo "Charge threshold set to ${LIMIT}%."
        elif [ -n "$BAT_PATH" ] && [ -f "$BAT_PATH/charge_stop_threshold" ]; then
            echo "$LIMIT" > "$BAT_PATH/charge_stop_threshold" 2>/dev/null && \
                echo "Charge threshold set to ${LIMIT}%."
        elif [ -f "$IDEAPAD_CONSERVATION" ]; then
            if [ "$LIMIT" -lt 100 ]; then
                echo 1 > "$IDEAPAD_CONSERVATION" 2>/dev/null && echo "Lenovo Conservation Mode enabled."
            else
                echo 0 > "$IDEAPAD_CONSERVATION" 2>/dev/null && echo "Lenovo Conservation Mode disabled."
            fi
        fi
        ;;

    set-boost)
        STATE="${2:-on}"
        if [ "$STATE" = "off" ]; then
            [ -w /sys/devices/system/cpu/intel_pstate/no_turbo ] && echo 1 > /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null || true
            [ -w /sys/devices/system/cpu/cpufreq/boost ] && echo 0 > /sys/devices/system/cpu/cpufreq/boost 2>/dev/null || true
        else
            [ -w /sys/devices/system/cpu/intel_pstate/no_turbo ] && echo 0 > /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null || true
            [ -w /sys/devices/system/cpu/cpufreq/boost ] && echo 1 > /sys/devices/system/cpu/cpufreq/boost 2>/dev/null || true
        fi
        ;;

    *)
        echo "Usage: battguard [status | apply-limit <50-100> | set-boost <on|off>]"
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

# Desktop PC or no battery detected: always allow launch
if [ -z "$BAT_PATH" ] || [ "$FORCE" -eq 1 ]; then
    exec "$@"
fi

STATUS=$(cat "$BAT_PATH/status" 2>/dev/null || echo "Unknown")
ON_BATT=0
if [ "$STATUS" = "Discharging" ]; then
    ON_BATT=1
else
    for ps in /sys/class/power_supply/*; do
        [ -f "$ps/online" ] || continue
        ptype=$(cat "$ps/type" 2>/dev/null || true)
        if [ "$ptype" = "Mains" ] || [ "$ptype" = "USB" ] || [ "$ptype" = "USB_PD" ]; then
            [ "$(cat "$ps/online" 2>/dev/null || echo 1)" = "0" ] && ON_BATT=1
            break
        fi
    done
fi
if [ "$ON_BATT" -eq 1 ]; then
    MSG="AC Charger is UNPLUGGED! Plug in your power adapter first to prevent battery wear and voltage drops.

Do you want to play on battery anyway?"
    ALLOW=0
    if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
        if command -v kdialog >/dev/null 2>&1; then
            kdialog --title "BattGuard: On Battery" --warningyesno "$MSG" --yes-label "Play on Battery Anyway" --no-label "Cancel (Plug In)" >/dev/null 2>&1 && ALLOW=1
        elif command -v zenity >/dev/null 2>&1; then
            zenity --question --title="BattGuard: On Battery" --text="$MSG" --ok-label="Play on Battery Anyway" --cancel-label="Cancel (Plug In)" --default-cancel >/dev/null 2>&1 && ALLOW=1
        elif command -v notify-send >/dev/null 2>&1; then
            notify-send -u critical -i battery-caution "BattGuard: Launch Blocked" "Charger unplugged! Use 'battguard-run --force <cmd>' to play on battery." 2>/dev/null || true
        fi
    elif [ -t 0 ]; then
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

# Determine AC state from Mains/USB power supply entries
AC_ONLINE="0"
FOUND_AC=0
for ps in /sys/class/power_supply/*; do
    [ -f "$ps/online" ] || continue
    type=$(cat "$ps/type" 2>/dev/null || true)
    if [ "$type" = "Mains" ] || [ "$type" = "USB" ] || [ "$type" = "USB_PD" ]; then
        FOUND_AC=1
        if [ "$(cat "$ps/online" 2>/dev/null || echo 0)" = "1" ]; then
            AC_ONLINE="1"
            break
        fi
    fi
done

if [ "$FOUND_AC" -eq 0 ]; then
    BAT_PATH=$(ls -d /sys/class/power_supply/BAT* 2>/dev/null | head -n 1 || true)
    [ -z "$BAT_PATH" ] && exit 0
    STATUS=$(cat "$BAT_PATH/status" 2>/dev/null || echo "")
    [ "$STATUS" = "Discharging" ] && AC_ONLINE="0" || AC_ONLINE="1"
fi

NEW_STATE="battery"
[ "$AC_ONLINE" = "1" ] && NEW_STATE="ac"

# Debounce: exit immediately if state did not actually change
PREV_STATE=$(cat "$STATE_FILE" 2>/dev/null || echo "")
if [ "$NEW_STATE" = "$PREV_STATE" ]; then
    exit 0
fi
echo "$NEW_STATE" > "$STATE_FILE"
sleep 1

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
        runuser -u "$user" -- env DBUS_SESSION_BUS_ADDRESS="unix:path=$dir/bus" \
            notify-send -u "$urgency" -i "$icon" "$title" "$body" >/dev/null 2>&1 &
    done
}

if [ "$NEW_STATE" = "battery" ]; then
    command -v powerprofilesctl >/dev/null 2>&1 && powerprofilesctl set power-saver >/dev/null 2>&1 || true
    /usr/local/bin/battguard set-boost off >/dev/null 2>&1 || true
    send_alert "critical" "battery-caution" "Charger Disconnected" "Power Saver enabled and CPU boost paused. Plug in before gaming."
else
    command -v powerprofilesctl >/dev/null 2>&1 && { powerprofilesctl set performance || powerprofilesctl set balanced; } >/dev/null 2>&1 || true
    /usr/local/bin/battguard set-boost on >/dev/null 2>&1 || true
    /usr/local/bin/battguard apply-limit 85 >/dev/null 2>&1 || true
    send_alert "normal" "battery-good-charging" "Charger Connected" "Performance profile and CPU boost restored."
fi
EOF
chmod +x /usr/local/bin/battguard-event

# 4. Kernel udev Rule (Triggers only on AC/USB power online changes)
cat << 'EOF' > /etc/udev/rules.d/99-battguard.rules
SUBSYSTEM=="power_supply", ACTION=="change", ENV{POWER_SUPPLY_ONLINE}=="0|1", RUN+="/usr/bin/systemd-run --no-block /usr/local/bin/battguard-event"
EOF

# 5. Persist 85% charge limit across reboots (for supported hardware)
cat << 'EOF' > /etc/systemd/system/battguard-limit.service
[Unit]
Description=Apply BattGuard 85% Charge Threshold
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/battguard apply-limit 85

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now battguard-limit.service >/dev/null 2>&1 || true
udevadm control --reload-rules

# Apply initial state cleanly
/usr/local/bin/battguard-event >/dev/null 2>&1 || true

echo "BattGuard installed successfully. Zero background CPU/RAM overhead."
/usr/local/bin/battguard status
