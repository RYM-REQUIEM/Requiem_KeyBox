#!/system/bin/sh

MODDIR="${0%/*}"
PATH="/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:$PATH"
. "$MODDIR/ext/common.sh"

rk_resetprop_if_match ro.boot.mode recovery unknown
rk_resetprop_if_match ro.bootmode recovery unknown
rk_resetprop_if_match vendor.boot.mode recovery unknown
rk_resetprop_if_diff ro.boot.selinux enforcing
if [ -r /sys/fs/selinux/enforce ] && [ "$(toybox cat /sys/fs/selinux/enforce 2>/dev/null)" = "0" ]; then
    chmod 640 /sys/fs/selinux/enforce 2>/dev/null
    chmod 440 /sys/fs/selinux/policy 2>/dev/null
fi

_w=0
while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ "$_w" -lt 180 ]; do
    sleep 2
    _w=$((_w + 2))
done

rk_resetprop_if_diff ro.secureboot.lockstate locked
rk_resetprop_if_diff ro.boot.flash.locked 1
rk_resetprop_if_diff ro.boot.realme.lockstate 1
rk_resetprop_if_diff ro.boot.vbmeta.device_state locked
rk_resetprop_if_diff vendor.boot.verifiedbootstate green
rk_resetprop_if_diff ro.boot.verifiedbootstate green
rk_resetprop_if_diff ro.boot.veritymode enforcing
rk_resetprop_if_diff vendor.boot.vbmeta.device_state locked
rk_resetprop_if_diff sys.oem_unlock_allowed 0

[ -f "$CFG_FILE" ] || cp -f "$MODDIR/config/config.prop" "$CFG_FILE" 2>/dev/null
[ -f "$SRC_FILE" ] || cp -f "$MODDIR/config/sources.conf" "$SRC_FILE" 2>/dev/null
if [ ! -f "$PIF_FILE" ]; then
    if [ -f "/data/adb/pif.prop" ]; then
        cp -f "/data/adb/pif.prop" "$PIF_FILE" 2>/dev/null
    else
        cp -f "$MODDIR/config/pif.prop" "$PIF_FILE" 2>/dev/null
    fi
    chmod 0644 "$PIF_FILE" 2>/dev/null
fi

if _old=$(rk_daemon_pid 2>/dev/null); then
    kill "$_old" 2>/dev/null
    sleep 1
fi

INTERVAL=$(rk_cfg_get CHECK_INTERVAL_SEC 86400)
BOOT_DELAY=$(rk_cfg_get BOOT_DELAY_SEC 45)

chmod 0755 "$RKCORE" "$MODDIR/ext/engine.sh" "$MODDIR/ext/pif.sh" 2>/dev/null
rk_log "service.sh: launching rkcore daemon (interval=${INTERVAL}s boot_delay=${BOOT_DELAY}s)"
"$RKCORE" daemon "$INTERVAL" "$BOOT_DELAY" "$PID_FILE" "$LOG_FILE" /system/bin/sh "$MODDIR/ext/engine.sh"
