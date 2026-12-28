#!/usr/bin/env bash
set -euo pipefail

PURGE=0
for arg in "$@"; do
    case "$arg" in
        --purge)
            PURGE=1
            ;;
        --help|-h)
            echo "Usage: sudo bash uninstall.sh [--purge]"
            echo ""
            echo "Options:"
            echo "  --purge   Also delete custom games list (/etc/battguard/games.list) and"
            echo "            logged battery wear history (/var/lib/battguard)."
            echo "            By default, both are preserved across uninstalls."
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Run with --help for usage." >&2
            exit 1
            ;;
    esac
done

if [ "${EUID}" -ne 0 ]; then
    echo "Please run as root: sudo bash uninstall.sh" >&2
    exit 1
fi

echo "Uninstalling BattGuard..."

BG_MODE=$(cat /etc/battguard/mode 2>/dev/null || echo "full")
PREINSTALL_ENV="/etc/battguard/preinstall.env"

read_env_key() {
    local key="$1" file="$2"
    grep -E "^${key}=" "$file" 2>/dev/null | head -n 1 | cut -d'=' -f2- || true
}

# Restore recorded pre-install threshold/boost (or safe defaults for v2.0.0 upgrades)
if [ "$BG_MODE" != "game-guard-only" ]; then
    if [ -f "$PREINSTALL_ENV" ]; then
        PRE_LIMIT=$(read_env_key "PRE_LIMIT" "$PREINSTALL_ENV")
        PRE_INTEL=$(read_env_key "PRE_INTEL_NO_TURBO" "$PREINSTALL_ENV")
        PRE_BOOST=$(read_env_key "PRE_CPUFREQ_BOOST" "$PREINSTALL_ENV")

        if [[ "$PRE_LIMIT" =~ ^[0-9]+$ ]] && [ "$PRE_LIMIT" -ge 50 ] && [ "$PRE_LIMIT" -le 100 ] && [ -x /usr/local/bin/battguard ]; then
            /usr/local/bin/battguard apply-limit "$PRE_LIMIT" >/dev/null 2>&1 || true
        fi
        if [ "$PRE_INTEL" = "0" ] || [ "$PRE_INTEL" = "1" ]; then
            [ -w /sys/devices/system/cpu/intel_pstate/no_turbo ] && printf '%s\n' "$PRE_INTEL" > /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null || true
        fi
        if [ "$PRE_BOOST" = "0" ] || [ "$PRE_BOOST" = "1" ]; then
            [ -w /sys/devices/system/cpu/cpufreq/boost ] && printf '%s\n' "$PRE_BOOST" > /sys/devices/system/cpu/cpufreq/boost 2>/dev/null || true
        fi
    elif [ -x /usr/local/bin/battguard ]; then
        /usr/local/bin/battguard apply-limit 100 >/dev/null 2>&1 || true
        /usr/local/bin/battguard set-boost on >/dev/null 2>&1 || true
    fi
fi

systemctl disable --now battguard-boot.service >/dev/null 2>&1 || true
systemctl disable --now battguard-limit.service >/dev/null 2>&1 || true
systemctl disable --now battguard-watch.service >/dev/null 2>&1 || true
systemctl disable --now battguard-log.timer >/dev/null 2>&1 || true

rm -f /etc/systemd/system/battguard-boot.service
rm -f /etc/systemd/system/battguard-limit.service
rm -f /etc/systemd/system/battguard-watch.service
rm -f /etc/systemd/system/battguard-log.service
rm -f /etc/systemd/system/battguard-log.timer
rm -f /etc/udev/rules.d/99-battguard.rules
rm -f /usr/local/bin/battguard /usr/local/bin/battguard-run /usr/local/bin/battguard-event /usr/local/bin/battguard-watch
rm -f /run/battguard.state /run/battguard.lock /run/battguard-prev-profile /run/battguard-prev-boost
rm -f /etc/battguard/limit /etc/battguard/mode /etc/battguard/preinstall.env
rm -rf /usr/local/lib/battguard

if [ "$PURGE" -eq 1 ]; then
    rm -f /etc/battguard/games.list
    rm -rf /var/lib/battguard
else
    echo "Preserved /etc/battguard/games.list and /var/lib/battguard (pass --purge to delete)."
fi
rmdir /etc/battguard 2>/dev/null || true

udevadm control --reload-rules 2>/dev/null || true
systemctl daemon-reload 2>/dev/null || true

echo "BattGuard has been completely removed."
