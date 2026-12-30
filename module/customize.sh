#!/system/bin/sh

SKIPUNZIP=0
DATA_DIR="/data/adb/requiem_keybox"

ui_print "========================================="
ui_print "   RequiemKeybox v2.1.0 (All-in-One)"
ui_print "   Keybox + Native Zygisk PIF [INJECT]"
ui_print "========================================="

ARCH=$(uname -m)
case "$ARCH" in
    aarch64|arm64) ;;
    *) abort "! Unsupported architecture: $ARCH (arm64-v8a required)" ;;
esac

mkdir -p "$DATA_DIR/custom" "$DATA_DIR/cache" "$DATA_DIR/backup" "$DATA_DIR/run"

if [ ! -f "$DATA_DIR/config.prop" ]; then
    cp -f "$MODPATH/config/config.prop" "$DATA_DIR/config.prop"
    ui_print "- Installed default config: $DATA_DIR/config.prop"
else
    for _line in "PIF_AUTO_SYNC_PATCH=1" "PIF_AUTO_UPDATE_DAYS=14" "PIF_MAX_AGE_DAYS=42" "PIF_PREFERRED_PRODUCT=" "SRC_FAIL_THRESHOLD=3" "SRC_COOLDOWN_SEC=86400"; do
        _k="${_line%%=*}"
        grep -q "^${_k}=" "$DATA_DIR/config.prop" 2>/dev/null || printf '\n%s\n' "$_line" >> "$DATA_DIR/config.prop"
    done
    ui_print "- Preserved & upgraded config: $DATA_DIR/config.prop"
fi

if [ ! -f "$DATA_DIR/sources.conf" ]; then
    cp -f "$MODPATH/config/sources.conf" "$DATA_DIR/sources.conf"
    ui_print "- Installed default sources: $DATA_DIR/sources.conf"
else
    while IFS='|' read -r _sid _sdec _surl _sen; do
        case "$_sid" in ''|'#'*) continue ;; esac
        if ! grep -q "^${_sid}|" "$DATA_DIR/sources.conf" 2>/dev/null; then
            printf '%s|%s|%s|%s\n' "$_sid" "$_sdec" "$_surl" "$_sen" >> "$DATA_DIR/sources.conf"
            ui_print "- Added new source to sources.conf: $_sid"
        fi
    done < "$MODPATH/config/sources.conf"
    ui_print "- Preserved & upgraded sources: $DATA_DIR/sources.conf"
fi

if [ ! -f "$DATA_DIR/pif.prop" ]; then
    if [ -f "/data/adb/pif.prop" ]; then
        cp -f "/data/adb/pif.prop" "$DATA_DIR/pif.prop"
        cp -f "/data/adb/pif.prop" "$DATA_DIR/backup/pif.prop.migrated"
        ui_print "- Migrated existing /data/adb/pif.prop -> $DATA_DIR/pif.prop"
    else
        cp -f "$MODPATH/config/pif.prop" "$DATA_DIR/pif.prop"
        ui_print "- Installed default PIF profile: $DATA_DIR/pif.prop"
    fi
    chmod 0644 "$DATA_DIR/pif.prop"
else
    ui_print "- Preserved existing PIF profile: $DATA_DIR/pif.prop"
fi

for _old_pif in /data/adb/modules/playintegrityfix /data/adb/modules/playintegrityfork; do
    if [ -d "$_old_pif" ] && [ ! -f "$_old_pif/disable" ] && [ ! -f "$_old_pif/remove" ]; then
        touch "$_old_pif/disable" 2>/dev/null
        ui_print "! Disabled conflicting standalone module: $(basename "$_old_pif")"
    fi
done

BACKENDS=""
if [ -f /data/adb/teesim/config.json ]; then
    BACKENDS="TEESimulator v4"
    [ ! -f "$DATA_DIR/backup/teesim_config.orig.json" ] && \
        cp -f /data/adb/teesim/config.json "$DATA_DIR/backup/teesim_config.orig.json"
fi
if [ -d /data/adb/tricky_store ] || [ -d /data/adb/modules/tricky_store ]; then
    [ -n "$BACKENDS" ] && BACKENDS="${BACKENDS} + TrickyStore OSS" || BACKENDS="TrickyStore OSS"
    [ -f /data/adb/tricky_store/keybox.xml ] && [ ! -f "$DATA_DIR/backup/tricky_keybox.orig.xml" ] && \
        cp -f /data/adb/tricky_store/keybox.xml "$DATA_DIR/backup/tricky_keybox.orig.xml"
fi

if [ -n "$BACKENDS" ]; then
    ui_print "- Detected backends: $BACKENDS"
else
    ui_print "! Warning: TEESimulator / TrickyStore not detected yet."
fi

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/bin/arm64-v8a/rkcore" 0 0 0755
set_perm "$MODPATH/zygisk/arm64-v8a.so" 0 0 0644
set_perm "$MODPATH/post-fs-data.sh" 0 0 0755
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
set_perm "$MODPATH/webroot/api.sh" 0 0 0755
for _f in "$MODPATH"/ext/*.sh; do
    [ -f "$_f" ] && set_perm "$_f" 0 0 0755
done

_ver=$("$MODPATH/bin/arm64-v8a/rkcore" version 2>/dev/null)
if [ -n "$_ver" ]; then
    ui_print "- Native rkcore engine verified: v${_ver}"
else
    abort "! Failed to execute native rkcore binary"
fi

[ -s "$MODPATH/zygisk/arm64-v8a.so" ] && ui_print "- Native Zygisk PIF injector ready (arm64-v8a)"
ui_print "- Reboot once to activate integrated Zygisk PIF injector."
