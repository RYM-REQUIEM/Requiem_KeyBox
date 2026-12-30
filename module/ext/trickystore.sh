#!/system/bin/sh

TRICKY_DIR="/data/adb/tricky_store"
TRICKY_KB="$TRICKY_DIR/keybox.xml"
TRICKY_TARGET="$TRICKY_DIR/target.txt"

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

tricky_list_targets() {
    [ -f "$TRICKY_TARGET" ] || return 0
    awk '
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        { sub(/\r$/, ""); gsub(/^[[:space:]]+|[[:space:]]+$/, ""); if ($0 != "") print $0 }
    ' "$TRICKY_TARGET" 2>/dev/null
}

tricky_sync_targets() {
    mkdir -p "$TRICKY_DIR" 2>/dev/null || return 1
    _tmp="${TRICKY_TARGET}.$$.tmp"
    : > "$_tmp"
    if [ -f "$TRICKY_TARGET" ]; then
        tricky_list_targets > "$_tmp"
    fi
    for _base in com.google.android.gms com.google.android.gsf com.android.vending; do
        if ! grep -qE "^${_base}([!?])?$" "$_tmp" 2>/dev/null; then
            printf '%s\n' "$_base" >> "$_tmp"
        fi
    done
    awk '!seen[$0]++' "$_tmp" > "${_tmp}.u" && mv -f "${_tmp}.u" "$TRICKY_TARGET" && chmod 0644 "$TRICKY_TARGET"
    _rc=$?
    rm -f "$_tmp" "${_tmp}.u" 2>/dev/null
    [ "$_rc" -eq 0 ] && rk_log "TrickyStore: synced core targets in $TRICKY_TARGET"
    return "$_rc"
}

tricky_add_target() {
    _pkg=$(printf '%s' "$1" | tr -cd 'A-Za-z0-9._!?-')
    [ -n "$_pkg" ] || return 1
    _bare=$(printf '%s' "$_pkg" | sed 's/[!?]$//')
    mkdir -p "$TRICKY_DIR" 2>/dev/null || return 1
    _tmp="${TRICKY_TARGET}.$$.tmp"
    if [ -f "$TRICKY_TARGET" ]; then
        tricky_list_targets | grep -vE "^${_bare}([!?])?$" > "$_tmp" 2>/dev/null || true
    else
        : > "$_tmp"
    fi
    printf '%s\n' "$_pkg" >> "$_tmp"
    chmod 0644 "$_tmp" 2>/dev/null
    mv -f "$_tmp" "$TRICKY_TARGET" || { rm -f "$_tmp"; return 1; }
    rk_log "TrickyStore: target added -> $_pkg"
    return 0
}

tricky_del_target() {
    _pkg=$(printf '%s' "$1" | tr -cd 'A-Za-z0-9._!?-')
    [ -n "$_pkg" ] || return 1
    [ -f "$TRICKY_TARGET" ] || return 0
    _bare=$(printf '%s' "$_pkg" | sed 's/[!?]$//')
    _tmp="${TRICKY_TARGET}.$$.tmp"
    tricky_list_targets | grep -vE "^${_bare}([!?])?$" > "$_tmp" 2>/dev/null || true
    chmod 0644 "$_tmp" 2>/dev/null
    mv -f "$_tmp" "$TRICKY_TARGET" || { rm -f "$_tmp"; return 1; }
    rk_log "TrickyStore: target removed -> $_bare"
    return 0
}
