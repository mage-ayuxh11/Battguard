#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_FILE="$ROOT_DIR/SHA256SUMS"

CHECK_ONLY=0
if [ "${1:-}" = "--check" ]; then
    CHECK_ONLY=1
elif [ "$#" -gt 0 ]; then
    echo "Usage: $0 [--check]" >&2
    exit 1
fi

sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1"
    else
        shasum -a 256 "$1"
    fi
}

collect_files() {
    (
        cd "$ROOT_DIR"
        find \
            Install-BattGuard.bat \
            Uninstall-BattGuard.bat \
            install.ps1 \
            install.sh \
            uninstall.ps1 \
            uninstall.sh \
            linux \
            windows \
            -type f \
            ! -path '*/__pycache__/*' \
            ! -name '*.pyc' \
            ! -name '*.pyo' | LC_ALL=C sort
    )
}

generate_sums() {
    local rel
    (
        cd "$ROOT_DIR"
        while IFS= read -r rel; do
            [ -n "$rel" ] || continue
            sha256_file "$rel"
        done < <(collect_files)
    )
}

if [ "$CHECK_ONLY" -eq 1 ]; then
    if [ ! -f "$OUT_FILE" ]; then
        echo "SHA256SUMS not found at $OUT_FILE" >&2
        exit 1
    fi
    TMP_SUMS="$(mktemp)"
    trap 'rm -f "$TMP_SUMS"' EXIT
    generate_sums > "$TMP_SUMS"
    if ! diff -u "$OUT_FILE" "$TMP_SUMS"; then
        echo "SHA256SUMS is out of date. Run scripts/gen-checksums.sh." >&2
        exit 1
    fi
    (
        cd "$ROOT_DIR"
        if command -v sha256sum >/dev/null 2>&1; then
            sha256sum -c "$OUT_FILE"
        else
            shasum -a 256 -c "$OUT_FILE"
        fi
    )
    exit 0
fi

generate_sums > "$OUT_FILE"
echo "Generated $OUT_FILE ($(wc -l < "$OUT_FILE") entries)."
