#!/system/bin/sh

MODDIR="${0%/*}"
PATH="/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:$PATH"
. "$MODDIR/ext/common.sh"

if [ ! -f "$PIF_FILE" ]; then
    if [ -f "/data/adb/pif.prop" ]; then
        cp -f "/data/adb/pif.prop" "$PIF_FILE" 2>/dev/null
    elif [ -f "$MODDIR/config/pif.prop" ]; then
        cp -f "$MODDIR/config/pif.prop" "$PIF_FILE" 2>/dev/null
    fi
    chmod 0644 "$PIF_FILE" 2>/dev/null
fi

rk_resetprop_if_diff ro.boot.warranty_bit 0
rk_resetprop_if_diff ro.vendor.boot.warranty_bit 0
rk_resetprop_if_diff ro.vendor.warranty_bit 0
rk_resetprop_if_diff ro.warranty_bit 0
rk_resetprop_if_diff ro.boot.realmebootstate green
rk_resetprop_if_diff ro.is_ever_orange 0

if command -v resetprop >/dev/null 2>&1; then
    for _prop in $(resetprop 2>/dev/null | grep -oE 'ro\.[^]=]*\.build\.tags'); do
        rk_resetprop_if_diff "$_prop" release-keys
    done
    for _prop in $(resetprop 2>/dev/null | grep -oE 'ro\.[^]=]*\.build\.type'); do
        rk_resetprop_if_diff "$_prop" user
    done
fi

rk_resetprop_if_diff ro.adb.secure 1
rk_resetprop_if_diff ro.debuggable 0
rk_resetprop_if_diff ro.force.debuggable 0
rk_resetprop_if_diff ro.secure 1

if command -v resetprop >/dev/null 2>&1; then
    if resetprop 2>/dev/null | grep -qE 'ro\.aospa\.version|net\.pixelos\.version|ro\.afterlife\.version' || [ -f /data/system/gms_certified_props.json ]; then
        rk_resetprop_if_diff persist.sys.pihooks.first_api_level ""
        rk_resetprop_if_diff persist.sys.pihooks.security_patch ""
    fi
    if resetprop 2>/dev/null | grep -qE 'persist\.sys\.pihooks|persist\.sys\.entryhooks|persist\.sys\.pixelprops' || [ -f /data/system/gms_certified_props.json ]; then
        for _kv in \
            "persist.sys.pihooks.disable.gms_props=true" \
            "persist.sys.pihooks.disable.gms_key_attestation_block=true" \
            "persist.sys.entryhooks_enabled=false" \
            "persist.sys.pixelprops.gms=false" \
            "persist.sys.pixelprops.gapps=false" \
            "persist.sys.pixelprops.google=false" \
            "persist.sys.pixelprops.pi=false" \
            "persist.sys.pp.gms=false" \
            "persist.sys.pp.vending=false"; do
            _pk="${_kv%%=*}"
            _pv="${_kv#*=}"
            resetprop -n -p "$_pk" "$_pv" 2>/dev/null
        done
    fi
    if [ -f /data/system/gms_certified_props.json ] && [ "$(resetprop persist.sys.spoof.gms 2>/dev/null)" != "false" ]; then
        resetprop persist.sys.spoof.gms false 2>/dev/null
    fi
    resetprop -c >/dev/null 2>&1 || true
fi
