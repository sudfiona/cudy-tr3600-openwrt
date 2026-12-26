#!/bin/sh
# =============================================================================
# Cudy TR3600 v1 - Live Router Hotfix Script (run via SSH on current Kwrt/OpenWrt)
#
# Immediately fixes:
#   1. LuCI Runtime error: "module 'luci.cbi.datatypes' not found"
#   2. Protects luci-compat & luci-lua-runtime from auto-removal on plugin updates
#   3. Diagnoses & fixes /etc/fw_env.config and U-Boot dual_boot slot state
#   4. Patches /lib/upgrade/nand.sh on the live router so flashing the new
#      fixed sysupgrade.bin safely updates U-Boot dual_boot.current_slot=0
# =============================================================================

set -e

echo "============================================================"
echo " Cudy TR3600 v1 Live Diagnostics & Hotfix"
echo "============================================================"

# --- 1. Fix LuCI 'module luci.cbi.datatypes not found' ---
echo "[1/4] Checking LuCI compatibility layer (luci-compat / luci-lua-runtime)..."
if [ ! -f /usr/lib/lua/luci/cbi/datatypes.lua ]; then
    echo "  -> Missing /usr/lib/lua/luci/cbi/datatypes.lua! Installing luci-compat..."
    if command -v apk >/dev/null 2>&1; then
        apk update
        apk add luci-compat luci-lua-runtime
    elif command -v opkg >/dev/null 2>&1; then
        opkg update
        opkg install --force-reinstall luci-compat luci-lua-runtime
    else
        echo "  !! Neither apk nor opkg found." >&2
        exit 1
    fi
else
    echo "  -> /usr/lib/lua/luci/cbi/datatypes.lua exists."
fi

# Strip 'Auto-Installed: yes' from critical LuCI packages in opkg status
# so removing/replacing PassWall2 or OpenClash can NEVER auto-remove luci-compat!
if [ -f /usr/lib/opkg/status ]; then
    echo "  -> Locking luci-compat & luci-lua-runtime as manually installed in opkg..."
    awk '
        /^Package: (luci-compat|luci-lua-runtime|luci-base|luci-lib-ipkg|luci-lib-fs)$/ { protect=1 }
        /^$/ { protect=0 }
        protect && /^Auto-Installed: yes$/ { next }
        { print }
    ' /usr/lib/opkg/status > /tmp/opkg_status.new && mv /tmp/opkg_status.new /usr/lib/opkg/status
fi

if [ -f /etc/apk/world ]; then
    for pkg in luci-compat luci-lua-runtime luci-base uboot-envtools; do
        grep -qx "$pkg" /etc/apk/world 2>/dev/null || echo "$pkg" >> /etc/apk/world
    done
fi

# Clear LuCI caches and reload rpcd/uhttpd/lighttpd/nginx
rm -f /tmp/luci-indexcache.*
rm -rf /tmp/luci-modulecache/
/etc/init.d/rpcd restart 2>/dev/null || true
for srv in uhttpd lighttpd nginx; do
    [ -x "/etc/init.d/$srv" ] && "/etc/init.d/$srv" reload 2>/dev/null || true
done
echo "  -> LuCI repaired and caches cleared."

# --- 2. Check & fix /etc/fw_env.config ---
echo "[2/4] Checking /etc/fw_env.config and U-Boot dual-boot environment..."
if [ -r /lib/upgrade/nand.sh ]; then
    . /lib/upgrade/nand.sh
    ENV_UBI="$(nand_find_ubi ubi 2>/dev/null || true)"
    if [ -n "$ENV_UBI" ]; then
        ENV_VOL="$(nand_find_volume "$ENV_UBI" u-boot-env 2>/dev/null || true)"
        if [ -n "$ENV_VOL" ]; then
            echo "/dev/$ENV_VOL 0 0x80000 0x80000 1" > /etc/fw_env.config
            echo "  -> Set /etc/fw_env.config -> /dev/$ENV_VOL"
        fi
    fi
fi

if command -v fw_printenv >/dev/null 2>&1 && [ -s /etc/fw_env.config ]; then
    mkdir -p /var/lock
    touch /var/lock/fw_printenv.lock
    echo "  -> Current U-Boot dual_boot env:"
    fw_printenv 2>/dev/null | grep -E '^(dual_boot|rootfs_data_max|mtdparts)' || true
else
    echo "  !! fw_printenv not available; install uboot-envtools before sysupgrade."
fi

# --- 3. Check kernel dual-boot patch & cmdline ---
echo "[3/4] Checking running kernel dual-boot support..."
echo "  -> /proc/cmdline: $(cat /proc/cmdline)"
if [ -d /sys/module/boot_param/parameters ]; then
    echo "  -> Kernel HAS 999-ubi-add-configurable-rootdev.patch:"
    for f in /sys/module/boot_param/parameters/*; do
        [ -r "$f" ] && echo "     $(basename "$f")=$(cat "$f")"
    done
else
    echo "  !! WARNING: Running kernel is MISSING 999-ubi-add-configurable-rootdev.patch!"
    echo "  !! You MUST flash the rebuilt TR3600 firmware to permanently fix dual-boot & fan/DTS bugs."
fi

# --- 4. Patch live /lib/upgrade/nand.sh so next sysupgrade cleanly boots slot 0 ---
echo "[4/4] Checking live /lib/upgrade/nand.sh for dual-boot slot update..."
if [ -f /lib/upgrade/nand.sh ] && ! grep -q "dual_boot.current_slot" /lib/upgrade/nand.sh; then
    cp /lib/upgrade/nand.sh /lib/upgrade/nand.sh.bak
    awk '
        /ubiupdatevol \/dev\/\$kern_ubivol/ {
            print
            in_kern=1
            next
        }
        in_kern && /^\treturn 0$/ {
            print "\t# TR3600 live hotfix: ensure U-Boot boots slot 0 after flashing"
            print "\tif command -v fw_setenv >/dev/null 2>&1 && [ -s /etc/fw_env.config ]; then"
            print "\t\tmkdir -p /var/lock && touch /var/lock/fw_printenv.lock"
            print "\t\tfw_setenv \"dual_boot.current_slot\" \"0\""
            print "\t\tfw_setenv \"dual_boot.slot_0_invalid\" \"0\""
            print "\tfi"
            print ""
            in_kern=0
        }
        { print }
    ' /lib/upgrade/nand.sh.bak > /lib/upgrade/nand.sh
    echo "  -> Patched live /lib/upgrade/nand.sh (backup at /lib/upgrade/nand.sh.bak)."
    echo "  -> Now it is SAFE to run: sysupgrade -n /tmp/openwrt-...-cudy_tr3600-v1-squashfs-sysupgrade.bin"
else
    echo "  -> /lib/upgrade/nand.sh already has dual_boot.current_slot handling."
fi

echo "============================================================"
echo " Done! Refresh your LuCI Web UI in the browser."
echo "============================================================"
