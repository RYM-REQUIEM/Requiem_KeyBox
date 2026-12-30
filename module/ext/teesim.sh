#!/system/bin/sh

TEESIM_DIR="/data/adb/teesim"
TEESIM_CFG="$TEESIM_DIR/config.json"
TEESIM_SOCK="$TEESIM_DIR/admin.sock"
TEESIM_TOKEN="$TEESIM_DIR/admin.token"
TEESIM_UDS="$TEESIM_DIR/teesim-uds"

teesim_installed() {
    [ -f "$TEESIM_CFG" ] && [ -d "$TEESIM_DIR" ]
}

teesim_uds_ready() {
    [ -x "$TEESIM_UDS" ] && [ -S "$TEESIM_SOCK" ] && [ -r "$TEESIM_TOKEN" ]
}

teesim_uds_call() {
    _method="$1"
    _path="$2"
    _out="$3"
    teesim_uds_ready || return 1
    _tok=$(cat "$TEESIM_TOKEN" 2>/dev/null | tr -d '\r\n')
    [ -n "$_tok" ] || return 1
    _bb=$(rk_find_busybox 2>/dev/null)
    _to=$(rk_timeout_prefix "$_bb")
    if [ -n "$_to" ]; then
        $_to 25 "$TEESIM_UDS" "$TEESIM_SOCK" "$_method" "$_path" "$_tok" > "$_out" 2>/dev/null
    else
        "$TEESIM_UDS" "$TEESIM_SOCK" "$_method" "$_path" "$_tok" > "$_out" 2>/dev/null
    fi
    [ $? -eq 0 ] && [ -s "$_out" ]
}

teesim_list_profiles() {
    teesim_installed || return 1
    "$RKCORE" teesim-get "$TEESIM_CFG" "${1:-*}" 2>/dev/null
}

teesim_active_keybox_path() {
    _prof="${1:-$(rk_cfg_get TEESIM_PROFILE '*')}"
    _line=$(teesim_list_profiles "$_prof" | head -n 1)
    [ -n "$_line" ] || return 1
    _kb=$(printf '%s' "$_line" | cut -d'|' -f2)
    [ -n "$_kb" ] || return 1
    printf '%s/%s\n' "$TEESIM_DIR" "$_kb"
}

teesim_verify_xml() {
    _xml="$1"
    _refresh="${2:-1}"
    teesim_uds_ready || return 1
    [ -s "$_xml" ] || return 1

    _probe="_rk_probe_$$.xml"
    _probe_path="$TEESIM_DIR/$_probe"
    _resp="$RUN_DIR/ts_inspect_$$.json"
    rm -f "$_probe_path" "$_resp" 2>/dev/null

    cp -f "$_xml" "$_probe_path" 2>/dev/null || return 1
    chmod 0644 "$_probe_path" 2>/dev/null

    _q="/keybox/inspect?name=${_probe}"
    [ "$_refresh" = "1" ] && _q="${_q}&refresh=1"
    _rc=1
    if teesim_uds_call GET "$_q" "$_resp"; then
        "$RKCORE" teesim-parse-inspect "$_resp"
        _rc=$?
    fi
    rm -f "$_probe_path" "$_resp" 2>/dev/null
    return "$_rc"
}

teesim_deploy_xml() {
    _src_xml="$1"
    _prof="${2:-$(rk_cfg_get TEESIM_PROFILE '*')}"
    _kb_name="${3:-$(rk_cfg_get TEESIM_KEYBOX_NAME rk_active.xml)}"
    teesim_installed || return 1
    [ -s "$_src_xml" ] || return 1

    if [ ! -f "$BACKUP_DIR/teesim_config.orig.json" ]; then
        cp -f "$TEESIM_CFG" "$BACKUP_DIR/teesim_config.orig.json" 2>/dev/null
    fi
    cp -f "$TEESIM_CFG" "$BACKUP_DIR/teesim_config.last.json" 2>/dev/null

    _cur_kb=$(teesim_active_keybox_path "$_prof" 2>/dev/null)
    if [ -n "$_cur_kb" ] && [ -f "$_cur_kb" ] && [ ! -f "$BACKUP_DIR/teesim_keybox.orig.xml" ]; then
        cp -f "$_cur_kb" "$BACKUP_DIR/teesim_keybox.orig.xml" 2>/dev/null
    fi

    _dst="$TEESIM_DIR/$_kb_name"
    _tmp="${_dst}.$$.tmp"
    cp -f "$_src_xml" "$_tmp" || return 1
    chmod 0644 "$_tmp" 2>/dev/null
    mv -f "$_tmp" "$_dst" || { rm -f "$_tmp"; return 1; }

    _upd=$("$RKCORE" teesim-set "$TEESIM_CFG" "$_prof" "$_kb_name" 2>/dev/null)
    if [ $? -ne 0 ]; then
        rk_log "ERR: teesim-set failed for profile=$_prof"
        return 1
    fi
    rk_log "TEESimulator: deployed $_kb_name ($_upd)"

    if teesim_uds_ready; then
        _res="$RUN_DIR/ts_rescan_$$.json"
        if teesim_uds_call POST "/rescan" "$_res"; then
            rk_log "TEESimulator: live POST /rescan OK"
        else
            rk_log "WARN: TEESimulator POST /rescan failed"
        fi
        rm -f "$_res" 2>/dev/null

        if [ "$(rk_cfg_get PURGE_REVOKED_KEYS 1)" = "1" ]; then
            teesim_purge_dead_keys
        fi
    fi
    return 0
}

teesim_purge_dead_keys() {
    teesim_uds_ready || return 0
    _db="$RUN_DIR/ts_keysdb_$$.json"
    _del="$RUN_DIR/ts_del_$$.json"
    if teesim_uds_call GET "/keys/db?refresh=1" "$_db"; then
        _ids=$("$RKCORE" teesim-revoked-keys "$_db" 2>/dev/null)
        if [ -n "$_ids" ]; then
            if teesim_uds_call POST "/keys/db/delete?ids=${_ids}" "$_del"; then
                rk_log "TEESimulator: purged dead keystore2 key IDs=$_ids"
            fi
        fi
    fi
    rm -f "$_db" "$_del" 2>/dev/null
}
