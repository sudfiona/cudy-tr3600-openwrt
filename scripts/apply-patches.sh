#!/usr/bin/env bash
set -euo pipefail

# Apply all Cudy TR3600 v1 hardware, kernel dual-boot, and sysupgrade patches
# onto a freshly cloned OpenWrt 25.12 source tree.
#
# Usage: ./scripts/apply-patches.sh /path/to/openwrt

OPENWRT_DIR="${1:-openwrt}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ ! -d "$OPENWRT_DIR/target/linux/mediatek" ]; then
    echo "ERROR: '$OPENWRT_DIR' does not look like an OpenWrt source tree." >&2
    exit 1
fi

echo "==> Applying TR3600 v1 patches to $OPENWRT_DIR"
for patch in "$PROJECT_DIR"/patches/*.patch; do
    echo "  -> $(basename "$patch")"
    git -C "$OPENWRT_DIR" apply --check "$patch"
    git -C "$OPENWRT_DIR" apply "$patch"
done

echo "==> Installing custom rootfs overlay (files/)"
mkdir -p "$OPENWRT_DIR/files"
cp -a "$PROJECT_DIR/files/." "$OPENWRT_DIR/files/"
chmod 0755 "$OPENWRT_DIR/files/etc/uci-defaults/"* 2>/dev/null || true

echo "==> All patches and overlay files applied cleanly!"
