#!/usr/bin/env bash
set -euo pipefail

GAME_GUARD_ONLY=0
for arg in "$@"; do
    case "$arg" in
        --game-guard-only)
            GAME_GUARD_ONLY=1
            ;;
        --help|-h)
            echo "Usage: sudo bash install.sh [--game-guard-only]"
            echo ""
            echo "Options:"
            echo "  --game-guard-only   Install game-on-battery guard & HTML ledger without"
            echo "                      modifying charge thresholds, CPU boost, or power profiles."
            echo ""
            echo "Environment:"
            echo "  BATTGUARD_REF       Git ref/tag to fetch when run standalone (default: v2.0.2)"
            echo "  BATTGUARD_REPO      GitHub owner/repo (default: mage-ayuxh11/Battguard)"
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
    echo "Please run as root: sudo bash install.sh" >&2
    exit 1
fi

BATTGUARD_REPO="${BATTGUARD_REPO:-mage-ayuxh11/Battguard}"
BATTGUARD_REF="${BATTGUARD_REF:-v2.0.2}"
RAW_BASE="https://raw.githubusercontent.com/${BATTGUARD_REPO}/${BATTGUARD_REF}"

LINUX_FILES=(
    "linux/bin/battguard"
    "linux/bin/battguard-run"
    "linux/bin/battguard-event"
    "linux/bin/battguard-watch"
    "linux/bin/battguard-report.py"
    "linux/config/games.list"
    "linux/udev/99-battguard.rules"
    "linux/systemd/battguard-boot.service"
    "linux/systemd/battguard-limit.service"
    "linux/systemd/battguard-watch.service"
    "linux/systemd/battguard-log.service"
    "linux/systemd/battguard-log.timer"
)

STAGE_DIR=""
cleanup() {
    if [ -n "$STAGE_DIR" ] && [ -d "$STAGE_DIR" ]; then
        rm -rf "$STAGE_DIR"
    fi
}
trap cleanup EXIT

SRC_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if [ -f "$SCRIPT_DIR/linux/bin/battguard" ] && [ -f "$SCRIPT_DIR/linux/bin/battguard-report.py" ]; then
        SRC_DIR="$SCRIPT_DIR"
    fi
fi

verify_sha256_list() {
    local stage="$1"
    local check_file="$2"
    (
        cd "$stage"
        if command -v sha256sum >/dev/null 2>&1; then
            sha256sum -c "$check_file"
        elif command -v shasum >/dev/null 2>&1; then
            shasum -a 256 -c "$check_file"
        else
            echo "Error: sha256sum or shasum is required to verify release downloads." >&2
            exit 1
        fi
    )
}

snapshot_preinstall_state() {
    local env_file="/etc/battguard/preinstall.env"
    [ -f "$env_file" ] && return 0

    local pre_limit="" pre_intel="" pre_boost="" bat ps cons_path cons_val candidate
    bat=""
    for candidate in /sys/class/power_supply/BAT* /sys/class/power_supply/macsmc-battery; do
        if [ -d "$candidate" ]; then
            [ -f "$candidate/scope" ] && [ "$(tr -d '[:space:]' < "$candidate/scope" 2>/dev/null || true)" = "Device" ] && continue
            bat="$candidate"
            break
        fi
    done
    if [ -z "$bat" ]; then
        for ps in /sys/class/power_supply/*; do
            [ -d "$ps" ] || continue
            [ -f "$ps/scope" ] && [ "$(tr -d '[:space:]' < "$ps/scope" 2>/dev/null || true)" = "Device" ] && continue
            if [ "$(cat "$ps/type" 2>/dev/null || true)" = "Battery" ]; then
                bat="$ps"
                break
            fi
        done
    fi

    if [ -n "$bat" ]; then
        if [ -r "$bat/charge_control_end_threshold" ]; then
            pre_limit=$(cat "$bat/charge_control_end_threshold" 2>/dev/null || true)
        elif [ -r "$bat/charge_stop_threshold" ]; then
            pre_limit=$(cat "$bat/charge_stop_threshold" 2>/dev/null || true)
        fi
    fi
    if [ -z "$pre_limit" ]; then
        for cons_path in /sys/bus/platform/drivers/ideapad_acpi/*/conservation_mode; do
            if [ -r "$cons_path" ]; then
                cons_val=$(cat "$cons_path" 2>/dev/null || true)
                [ "$cons_val" = "1" ] && pre_limit="60"
                [ "$cons_val" = "0" ] && pre_limit="100"
                break
            fi
        done
    fi

    if [ -r /sys/devices/system/cpu/intel_pstate/no_turbo ]; then
        pre_intel=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null || true)
    fi
    if [ -r /sys/devices/system/cpu/cpufreq/boost ]; then
        pre_boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null || true)
    fi

    {
        printf 'PRE_LIMIT=%s\n' "$pre_limit"
        printf 'PRE_INTEL_NO_TURBO=%s\n' "$pre_intel"
        printf 'PRE_CPUFREQ_BOOST=%s\n' "$pre_boost"
    } > "$env_file"
    chmod 0644 "$env_file"
}

if [ -z "$SRC_DIR" ]; then
    echo "Fetching BattGuard (${BATTGUARD_REF}) with SHA256 verification..."
    STAGE_DIR="$(mktemp -d)"
    curl -fsSL "${RAW_BASE}/SHA256SUMS" -o "$STAGE_DIR/SHA256SUMS"
    VERIFY_LIST="$STAGE_DIR/verify.sums"
    : > "$VERIFY_LIST"

    for rel in "${LINUX_FILES[@]}"; do
        mkdir -p "$STAGE_DIR/$(dirname "$rel")"
        curl -fsSL "${RAW_BASE}/${rel}" -o "$STAGE_DIR/${rel}"
        line=$(grep -E "^[0-9a-fA-F]{64}[[:space:]]+${rel//./\\.}$" "$STAGE_DIR/SHA256SUMS" || true)
        if [ -z "$line" ]; then
            echo "Checksum entry missing for ${rel} in SHA256SUMS." >&2
            exit 1
        fi
        printf '%s\n' "$line" >> "$VERIFY_LIST"
    done

    verify_sha256_list "$STAGE_DIR" "$VERIFY_LIST"
    SRC_DIR="$STAGE_DIR"
fi

# Detect active power managers and print coexistence guidance
ACTIVE_PM=()
if command -v systemctl >/dev/null 2>&1; then
    for pm in tlp tuned auto-cpufreq asusd; do
        if systemctl is-active --quiet "$pm" 2>/dev/null; then
            ACTIVE_PM+=("$pm")
        fi
    done
fi
if [ "${#ACTIVE_PM[@]}" -gt 0 ]; then
    echo "Notice: Active power manager(s) detected: ${ACTIVE_PM[*]}"
    if [ "$GAME_GUARD_ONLY" -eq 0 ]; then
        echo "  Tip: To let ${ACTIVE_PM[0]} manage charge thresholds and CPU profiles without conflict,"
        echo "       re-run with '--game-guard-only' (keeps game-on-battery guard & HTML ledger)."
    else
        echo "  Running in --game-guard-only mode: charge limits and CPU profiles left untouched."
    fi
fi

echo "Installing BattGuard (0% CPU/RAM idle on AC)..."

install -d /etc/battguard /usr/local/bin /usr/local/lib/battguard /var/lib/battguard
if [ "$GAME_GUARD_ONLY" -eq 0 ]; then
    snapshot_preinstall_state
fi

install -m 0755 "$SRC_DIR/linux/bin/battguard" /usr/local/bin/battguard
install -m 0755 "$SRC_DIR/linux/bin/battguard-run" /usr/local/bin/battguard-run
install -m 0755 "$SRC_DIR/linux/bin/battguard-event" /usr/local/bin/battguard-event
install -m 0755 "$SRC_DIR/linux/bin/battguard-watch" /usr/local/bin/battguard-watch
install -m 0755 "$SRC_DIR/linux/bin/battguard-report.py" /usr/local/lib/battguard/report.py

if [ ! -f /etc/battguard/games.list ]; then
    install -m 0644 "$SRC_DIR/linux/config/games.list" /etc/battguard/games.list
fi

if [ "$GAME_GUARD_ONLY" -eq 1 ]; then
    printf 'game-guard-only\n' > /etc/battguard/mode
else
    printf 'full\n' > /etc/battguard/mode
fi
chmod 0644 /etc/battguard/mode

install -m 0644 "$SRC_DIR/linux/udev/99-battguard.rules" /etc/udev/rules.d/99-battguard.rules
install -m 0644 "$SRC_DIR/linux/systemd/battguard-boot.service" /etc/systemd/system/battguard-boot.service
install -m 0644 "$SRC_DIR/linux/systemd/battguard-watch.service" /etc/systemd/system/battguard-watch.service
install -m 0644 "$SRC_DIR/linux/systemd/battguard-log.service" /etc/systemd/system/battguard-log.service
install -m 0644 "$SRC_DIR/linux/systemd/battguard-log.timer" /etc/systemd/system/battguard-log.timer

if [ "$GAME_GUARD_ONLY" -eq 1 ]; then
    systemctl disable --now battguard-limit.service >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/battguard-limit.service
else
    # Warn clearly if IdeaPad conservation_mode (~60%) is the only writable charge control
    HAS_STD_THRESHOLD=0
    for ps in /sys/class/power_supply/*; do
        [ -d "$ps" ] || continue
        [ -f "$ps/scope" ] && [ "$(tr -d '[:space:]' < "$ps/scope" 2>/dev/null || true)" = "Device" ] && continue
        if [ -w "$ps/charge_control_end_threshold" ] || [ -w "$ps/charge_stop_threshold" ]; then
            HAS_STD_THRESHOLD=1
            break
        fi
    done
    if [ "$HAS_STD_THRESHOLD" -eq 0 ]; then
        for cons_path in /sys/bus/platform/drivers/ideapad_acpi/*/conservation_mode; do
            if [ -w "$cons_path" ]; then
                echo "Notice: Lenovo IdeaPad hardware only supports Conservation Mode (~60% cap, not 85%)."
                if [ ! -f /etc/battguard/limit ]; then
                    if [ -t 0 ]; then
                        printf "Enable 60%% (Lenovo Conservation Mode)? [Y/n]: "
                        read -r CONS_ANS || CONS_ANS=""
                        case "$CONS_ANS" in
                            [nN]|[nN][oO])
                                printf '100\n' > /etc/battguard/limit
                                echo "  Keeping 100% (Conservation Mode disabled)."
                                ;;
                            *)
                                printf '60\n' > /etc/battguard/limit
                                echo "  Recording 60% (Lenovo Conservation Mode)."
                                ;;
                        esac
                    else
                        printf '60\n' > /etc/battguard/limit
                        echo "  Recording 60% (Lenovo Conservation Mode); run 'sudo battguard apply-limit 100' to disable."
                    fi
                fi
                break
            fi
        done
    fi
    install -m 0644 "$SRC_DIR/linux/systemd/battguard-limit.service" /etc/systemd/system/battguard-limit.service
fi

systemctl daemon-reload 2>/dev/null || true
systemctl disable --now battguard-watch.service 2>/dev/null || true
systemctl enable battguard-boot.service >/dev/null 2>&1 || true
systemctl enable --now battguard-log.timer 2>/dev/null || true
if [ "$GAME_GUARD_ONLY" -eq 0 ]; then
    systemctl enable --now battguard-limit.service >/dev/null 2>&1 || true
fi
udevadm control --reload-rules 2>/dev/null || true

rm -f /run/battguard.state
/usr/local/bin/battguard-event >/dev/null 2>&1 || true
python3 /usr/local/lib/battguard/report.py --log install >/dev/null 2>&1 || true

/usr/local/bin/battguard status
echo ""
echo "BattGuard installed successfully (0% CPU/RAM on AC power; 3s watcher only while unplugged)."
echo "Run 'battguard report --open' anytime to view your offline HTML battery ledger."
