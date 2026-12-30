#!/system/bin/sh

MODDIR="${MODDIR:-/data/adb/modules/requiem_keybox}"
. "$MODDIR/ext/common.sh"
. "$MODDIR/ext/teesim.sh"
. "$MODDIR/ext/trickystore.sh"

JOB_PID_FILE="$RUN_DIR/webui_job.pid"
JOB_META_FILE="$RUN_DIR/webui_job.meta"

job_is_busy() {
    if [ -f "$JOB_PID_FILE" ]; then
        _jp=$(cat "$JOB_PID_FILE" 2>/dev/null | tr -cd '0-9')
        if [ -n "$_jp" ] && kill -0 "$_jp" 2>/dev/null; then
            return 0
        fi
        rm -f "$JOB_PID_FILE" "$JOB_META_FILE" 2>/dev/null
    fi
    if [ -f "$LOCK_DIR/pid" ]; then
        _lp=$(cat "$LOCK_DIR/pid" 2>/dev/null | tr -cd '0-9')
        if [ -n "$_lp" ] && kill -0 "$_lp" 2>/dev/null; then
            return 0
        fi
    fi
    return 1
}

spawn_async_script() {
    _mode="$1"
    _script="$2"
    _a1="${3:-}"
    _a2="${4:-}"
    _a3="${5:-}"
    if job_is_busy; then
        printf '{"started":0,"busy":1,"mode":"%s"}\n' "$_mode"
        return 0
    fi
    _now=$(rk_epoch)
    printf '%s|%s\n' "$_mode" "$_now" > "$JOB_META_FILE"
    sh -c '
        printf "%s\n" "$$" > "$1"
        RK_VERBOSE=0 sh "$2" "$3" "$4" "$5" >/dev/null 2>&1
        rm -f "$1" "$6" 2>/dev/null
    ' _ "$JOB_PID_FILE" "$_script" "$_a1" "$_a2" "$_a3" "$JOB_META_FILE" </dev/null >/dev/null 2>&1 &
    printf '%s\n' "$!" > "$JOB_PID_FILE"
    printf '{"started":1,"busy":1,"mode":"%s","startedAt":%s}\n' "$_mode" "$_now"
}

CMD="${1:-status}"
shift 2>/dev/null || true

case "$CMD" in
    status)
        sh "$MODDIR/ext/engine.sh" json
        ;;
    poll)
        _busy=0
        _jmode=""
        _jstart=0
        if job_is_busy; then
            _busy=1
            if [ -f "$JOB_META_FILE" ]; then
                _meta=$(cat "$JOB_META_FILE" 2>/dev/null)
                _jmode=$(printf '%s' "$_meta" | cut -d'|' -f1)
                _jstart=$(printf '%s' "$_meta" | cut -d'|' -f2 | tr -cd '0-9')
                [ -n "$_jstart" ] || _jstart=0
            else
                _jmode="engine"
            fi
        fi
        _now=$(rk_epoch)
        _rep=$(sh "$MODDIR/ext/engine.sh" json 2>/dev/null)
        [ -n "$_rep" ] || _rep='{}'
        printf '{"busy":%s,"mode":"%s","startedAt":%s,"now":%s,"report":%s}\n' "$_busy" "$_jmode" "$_jstart" "$_now" "$_rep"
        ;;
    start-run)
        spawn_async_script "manual" "$MODDIR/ext/engine.sh" "manual"
        ;;
    start-force)
        spawn_async_script "force" "$MODDIR/ext/engine.sh" "force"
        ;;
    start-apply)
        _ck="$1"; _cl="${2:-$1}"
        [ -n "$_ck" ] || { echo '{"error":"missing_candidate"}'; exit 1; }
        spawn_async_script "apply" "$MODDIR/ext/engine.sh" "apply" "$_ck" "$_cl"
        ;;
    start-pif-fetch)
        _prod="${1:-}"
        spawn_async_script "pif_fetch" "$MODDIR/ext/pif.sh" "fetch" "$_prod"
        ;;
    pif-sync)
        sh "$MODDIR/ext/pif.sh" sync-teesim >/dev/null 2>&1
        sh "$MODDIR/ext/engine.sh" json
        ;;
    pif-set)
        _k="$1"; _v="$2"
        if sh "$MODDIR/ext/pif.sh" set "$_k" "$_v" >/dev/null 2>&1; then
            sh "$MODDIR/ext/engine.sh" json
        else
            echo '{"error":"invalid_pif_key"}'
            exit 1
        fi
        ;;
    pif-profile)
        _fp="$1"; _mfr="$2"; _mod="$3"; _pat="$4"; _sdk="$5"
        if sh "$MODDIR/ext/pif.sh" set-profile "$_fp" "$_mfr" "$_mod" "$_pat" "$_sdk" >/dev/null 2>&1; then
            sh "$MODDIR/ext/engine.sh" json
        else
            echo '{"error":"pif_profile_failed"}'
            exit 1
        fi
        ;;
    pif-models)
        sh "$MODDIR/ext/pif.sh" list-models
        ;;
    profiles)
        if teesim_installed; then
            teesim_list_profiles "*"
        fi
        ;;
    targets-list)
        tricky_list_targets
        ;;
    targets-sync)
        tricky_sync_targets >/dev/null 2>&1
        tricky_list_targets
        ;;
    targets-add)
        tricky_add_target "${1:-}" >/dev/null 2>&1
        tricky_list_targets
        ;;
    targets-del)
        tricky_del_target "${1:-}" >/dev/null 2>&1
        tricky_list_targets
        ;;
    reset-health)
        if [ -f "$STATE_FILE" ]; then
            _tmp="${STATE_FILE}.$$.tmp"
            awk '/^\[src_health\]/{skip=1;next} /^\[/{skip=0} !skip{print}' "$STATE_FILE" > "$_tmp" && mv -f "$_tmp" "$STATE_FILE" || rm -f "$_tmp" 2>/dev/null
        fi
        rk_log "Source health circuit-breaker reset from WebUI"
        sh "$MODDIR/ext/engine.sh" json
        ;;
    run)
        RK_VERBOSE=0 sh "$MODDIR/ext/engine.sh" manual >/dev/null 2>&1
        sh "$MODDIR/ext/engine.sh" json
        ;;
    force)
        RK_VERBOSE=0 sh "$MODDIR/ext/engine.sh" force >/dev/null 2>&1
        sh "$MODDIR/ext/engine.sh" json
        ;;
    set)
        _k="$1"; _v="$2"
        case "$_k" in
            CHECK_INTERVAL_SEC|MIN_TTL_HOURS|STRONG_ONLY|TEESIM_PROFILE|SYNC_TRICKYSTORE|PURGE_REVOKED_KEYS|ENABLE_TAKR_RADAR|PIF_AUTO_SYNC_PATCH|PIF_AUTO_UPDATE_DAYS|PIF_MAX_AGE_DAYS|PIF_PREFERRED_PRODUCT|SRC_FAIL_THRESHOLD|SRC_COOLDOWN_SEC)
                rk_cfg_set "$_k" "$_v"
                if [ "$_k" = "CHECK_INTERVAL_SEC" ]; then
                    if _p=$(rk_daemon_pid 2>/dev/null); then
                        kill "$_p" 2>/dev/null
                        sleep 1
                    fi
                    sh "$MODDIR/service.sh" </dev/null >/dev/null 2>&1 &
                fi
                sh "$MODDIR/ext/engine.sh" json
                ;;
            *)
                echo '{"error":"invalid_key"}'
                exit 1
                ;;
        esac
        ;;
    logs)
        _flt="${1:-all}"
        if [ -f "$LOG_FILE" ]; then
            case "$_flt" in
                pif) grep -i 'PIF' "$LOG_FILE" 2>/dev/null | tail -n 140 ;;
                keybox) grep -iv 'PIF:' "$LOG_FILE" 2>/dev/null | tail -n 140 ;;
                *) tail -n 140 "$LOG_FILE" ;;
            esac
        else
            echo "(no logs yet)"
        fi
        ;;
    clear-logs)
        : > "$LOG_FILE"
        rk_log "Log cleared from WebUI"
        tail -n 20 "$LOG_FILE"
        ;;
    *)
        echo '{"error":"unknown_cmd"}'
        exit 1
        ;;
esac
