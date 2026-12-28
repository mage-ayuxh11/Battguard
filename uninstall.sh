#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID}" -ne 0 ]; then
    echo "Please run as root: sudo bash uninstall.sh" >&2
    exit 1
fi

echo "Uninstalling BattGuard..."

BG_MODE=$(cat /etc/battguard/mode 2>/dev/null || echo "full")

# Restore stock 100% charge threshold and CPU boost only if BattGuard managed them
if [ "$BG_MODE" != "game-guard-only" ] && [ -x /usr/local/bin/battguard ]; then
    /usr/local/bin/battguard apply-limit 100 >/dev/null 2>&1 || true
    /usr/local/bin/battguard set-boost on >/dev/null 2>&1 || true
fi

systemctl disable --now battguard-limit.service >/dev/null 2>&1 || true
systemctl disable --now battguard-watch.service >/dev/null 2>&1 || true
systemctl disable --now battguard-log.timer >/dev/null 2>&1 || true

rm -f /etc/systemd/system/battguard-limit.service
rm -f /etc/systemd/system/battguard-watch.service
rm -f /etc/systemd/system/battguard-log.service
rm -f /etc/systemd/system/battguard-log.timer
rm -f /etc/udev/rules.d/99-battguard.rules
rm -f /usr/local/bin/battguard /usr/local/bin/battguard-run /usr/local/bin/battguard-event /usr/local/bin/battguard-watch
rm -f /run/battguard.state /run/battguard.lock /run/battguard-allowed.list
rm -f /etc/battguard/limit /etc/battguard/mode /etc/battguard/games.list
rmdir /etc/battguard 2>/dev/null || true
rm -rf /usr/local/lib/battguard /var/lib/battguard

udevadm control --reload-rules 2>/dev/null || true
systemctl daemon-reload 2>/dev/null || true

echo "BattGuard has been completely removed."
