#!/system/bin/sh

MODDIR="${MODDIR:-/data/adb/modules/requiem_keybox}"
DATA_DIR="/data/adb/requiem_keybox"
CFG_FILE="$DATA_DIR/config.prop"
SRC_FILE="$DATA_DIR/sources.conf"
STATE_FILE="$DATA_DIR/state.prop"
PIF_FILE="$DATA_DIR/pif.prop"
PIF_SCRIPT_ONLY="$DATA_DIR/pif_script_only"
CUSTOM_DIR="$DATA_DIR/custom"
CACHE_DIR="$DATA_DIR/cache"
BACKUP_DIR="$DATA_DIR/backup"
RUN_DIR="$DATA_DIR/run"
LOG_FILE="$DATA_DIR/rk.log"
LOCK_DIR="$RUN_DIR/engine.lock"
PID_FILE="$RUN_DIR/rkd.pid"
PIF_STATE_FILE="$RUN_DIR/pif_inject.state"
REPORT_JSON="$DATA_DIR/last_run.json"
RKCORE="$MODDIR/bin/arm64-v8a/rkcore"

mkdir -p "$DATA_DIR" "$CUSTOM_DIR" "$CACHE_DIR" "$BACKUP_DIR" "$RUN_DIR" 2>/dev/null

[ -f "$MODDIR/ext/state.sh" ] && . "$MODDIR/ext/state.sh"

rk_ts() {
    date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "0000-00-00 00:00:00"
}

rk_epoch() {
    date '+%s' 2>/dev/null || echo "0"
}

rk_log() {
    _msg="[$(rk_ts)] $*"
    if [ -f "$LOG_FILE" ]; then
        _sz=$(wc -c < "$LOG_FILE" 2>/dev/null || echo 0)
        if [ "${_sz:-0}" -gt 262144 ]; then
            tail -n 400 "$LOG_FILE" > "${LOG_FILE}.tmp" 2>/dev/null && mv -f "${LOG_FILE}.tmp" "$LOG_FILE"
        fi
    fi
    printf '%s\n' "$_msg" >> "$LOG_FILE" 2>/dev/null
    [ "${RK_VERBOSE:-0}" = "1" ] && printf '%s\n' "$*"
}

rk_cfg_get() {
    _k="$1"; _def="$2"
    [ -f "$CFG_FILE" ] || { printf '%s\n' "$_def"; return 0; }
    _v=$(awk -v key="$_k" '
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        {
            p = index($0, "=")
            if (p > 1 && substr($0, 1, p - 1) == key) {
                v = substr($0, p + 1)
                sub(/\r$/, "", v)
                print v
                found = 1
                exit
            }
        }
        END { if (!found) exit 1 }
    ' "$CFG_FILE" 2>/dev/null)
    if [ $? -eq 0 ] && [ -n "$_v" ]; then
        printf '%s\n' "$_v"
    else
        printf '%s\n' "$_def"
    fi
}

rk_cfg_set() {
    _k="$1"; _v="$2"
    [ -f "$CFG_FILE" ] || cp -f "$MODDIR/config/config.prop" "$CFG_FILE" 2>/dev/null || : > "$CFG_FILE"
    _tmp="${CFG_FILE}.$$.tmp"
    awk -v key="$_k" -v val="$_v" '
        BEGIN { done = 0 }
        {
            p = index($0, "=")
            if (!done && p > 1 && substr($0, 1, p - 1) == key) {
                print key "=" val
                done = 1
                next
            }
            print $0
        }
        END { if (!done) print key "=" val }
    ' "$CFG_FILE" > "$_tmp" && mv -f "$_tmp" "$CFG_FILE" || rm -f "$_tmp" 2>/dev/null
}

rk_lock() {
    _wait=0
    while ! mkdir "$LOCK_DIR" 2>/dev/null; do
        if [ -f "$LOCK_DIR/pid" ]; then
            _opid=$(cat "$LOCK_DIR/pid" 2>/dev/null)
            if [ -n "$_opid" ] && ! kill -0 "$_opid" 2>/dev/null; then
                rm -rf "$LOCK_DIR" 2>/dev/null
                continue
            fi
        fi
        _wait=$((_wait + 1))
        [ "$_wait" -ge 30 ] && return 1
        sleep 1
    done
    printf '%s\n' "$$" > "$LOCK_DIR/pid"
    return 0
}

rk_unlock() {
    rm -rf "$LOCK_DIR" 2>/dev/null
}

rk_fmt_ttl() {
    _h="${1:-0}"
    if [ "$_h" -le 0 ]; then
        echo "0h"
    elif [ "$_h" -ge 48 ]; then
        echo "$((_h / 24))d $((_h % 24))h"
    else
        echo "${_h}h"
    fi
}

rk_update_prop() {
    _tag="$1"
    _prop="$MODDIR/module.prop"
    [ -f "$_prop" ] || return 0
    _base=$(state_get module base_desc "")
    if [ -z "$_base" ]; then
        _base=$(awk '/^description=/ { sub(/\r$/, ""); sub(/^description=/, ""); sub(/^\[[^\]]+\][[:space:]]*/, ""); print; exit }' "$_prop")
        [ -n "$_base" ] && state_set module base_desc "$_base"
    fi
    [ -z "$_base" ] && _base="All-in-One native keybox & Zygisk PIF engine."
    _new="description=[${_tag}] ${_base}"
    _tmp="${_prop}.$$.tmp"
    awk -v nl="$_new" '/^description=/ { print nl; next } { print }' "$_prop" > "$_tmp" && mv -f "$_tmp" "$_prop" || rm -f "$_tmp" 2>/dev/null
}

rk_daemon_pid() {
    [ -f "$PID_FILE" ] || return 1
    _p=$(cat "$PID_FILE" 2>/dev/null | tr -cd '0-9')
    [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || return 1
    printf '%s\n' "$_p"
    return 0
}

rk_daemon_rss_kb() {
    _p=$(rk_daemon_pid 2>/dev/null) || { echo 0; return 1; }
    awk '/^VmRSS:/ { print $2; exit }' "/proc/${_p}/status" 2>/dev/null || echo 0
}

rk_resetprop_if_diff() {
    _name="$1"
    _exp="$2"
    command -v resetprop >/dev/null 2>&1 || return 0
    _cur=$(resetprop "$_name" 2>/dev/null)
    [ -z "$_cur" ] || [ "$_cur" = "$_exp" ] || resetprop -n "$_name" "$_exp" 2>/dev/null
}

rk_resetprop_if_match() {
    _name="$1"
    _sub="$2"
    _val="$3"
    command -v resetprop >/dev/null 2>&1 || return 0
    _cur=$(resetprop "$_name" 2>/dev/null)
    case "$_cur" in
        *"$_sub"*) resetprop -n "$_name" "$_val" 2>/dev/null ;;
    esac
}
