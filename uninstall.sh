#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID}" -ne 0 ]; then
    echo "Please run as root: sudo bash uninstall.sh"
    exit 1
fi

echo "Uninstalling BattGuard..."

# Restore stock 100% charge threshold and CPU boost before removing CLI
if [ -x /usr/local/bin/battguard ]; then
    /usr/local/bin/battguard apply-limit 100 >/dev/null 2>&1 || true
    /usr/local/bin/battguard set-boost on >/dev/null 2>&1 || true
fi

systemctl disable --now battguard-limit.service >/dev/null 2>&1 || true
rm -f /etc/systemd/system/battguard-limit.service
rm -f /etc/udev/rules.d/99-battguard.rules
rm -f /usr/local/bin/battguard /usr/local/bin/battguard-run /usr/local/bin/battguard-event
rm -f /run/battguard.state /run/battguard.lock /etc/battguard/limit

udevadm control --reload-rules
systemctl daemon-reload

echo "BattGuard has been completely removed and default charging settings restored."

systemctl disable --now battguard-watch.service 2>/dev/null || true
rm -f /etc/systemd/system/battguard-watch.service /usr/local/bin/battguard-watch /run/battguard-allowed.list
systemctl daemon-reload 2>/dev/null || true

# Remove BattGuard report engine & daily logger timer
systemctl disable --now battguard-log.timer 2>/dev/null || true
rm -f /etc/systemd/system/battguard-log.timer /etc/systemd/system/battguard-log.service
rm -rf /usr/local/lib/battguard /var/lib/battguard
systemctl daemon-reload 2>/dev/null || true
