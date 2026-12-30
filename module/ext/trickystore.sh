#!/system/bin/sh

TRICKY_DIR="/data/adb/tricky_store"
TRICKY_KB="$TRICKY_DIR/keybox.xml"

tricky_installed() {
    [ -d "$TRICKY_DIR" ] || [ -d /data/adb/modules/tricky_store ]
}

tricky_deploy_xml() {
    _src_xml="$1"
    [ -s "$_src_xml" ] || return 1
    mkdir -p "$TRICKY_DIR" 2>/dev/null || return 1

    if [ -f "$TRICKY_KB" ]; then
        if [ ! -f "$BACKUP_DIR/tricky_keybox.orig.xml" ]; then
            cp -f "$TRICKY_KB" "$BACKUP_DIR/tricky_keybox.orig.xml" 2>/dev/null
        fi
        cp -f "$TRICKY_KB" "$TRICKY_DIR/keybox.xml.bak" 2>/dev/null
    fi

    _tmp="${TRICKY_KB}.$$.tmp"
    cp -f "$_src_xml" "$_tmp" || return 1
    chmod 0600 "$_tmp" 2>/dev/null
    mv -f "$_tmp" "$TRICKY_KB" || { rm -f "$_tmp"; return 1; }
    rk_log "TrickyStore: atomic deploy -> $TRICKY_KB"
    return 0
}
