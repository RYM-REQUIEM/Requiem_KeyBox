#!/system/bin/sh

MODDIR="${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}"
. "$MODDIR/ext/common.sh"
. "$MODDIR/ext/net.sh"
. "$MODDIR/ext/teesim.sh"
. "$MODDIR/ext/trickystore.sh"

MODE="${1:-auto}"
ARG1="${2:-}"
ARG2="${3:-}"
FORCE=0
[ "$MODE" = "force" ] && FORCE=1
CAND_DIR="$CACHE_DIR/candidates"

if [ ! -x "$RKCORE" ]; then
    chmod 0755 "$RKCORE" 2>/dev/null
fi
if [ ! -x "$RKCORE" ]; then
    echo "ERR: missing $RKCORE" >&2
    exit 1
fi

WORK="$RUN_DIR/work_$$"
cleanup_work() {
    rm -rf "$WORK" 2>/dev/null
    rk_unlock
}

get_primary_keybox() {
    if teesim_installed; then
        _p=$(teesim_active_keybox_path 2>/dev/null)
        if [ -n "$_p" ] && [ -f "$_p" ]; then
            printf '%s\n' "$_p"
            return 0
        fi
    fi
    if [ -f "$TRICKY_KB" ]; then
        printf '%s\n' "$TRICKY_KB"
        return 0
    fi
    return 1
}

eval_candidate() {
    _file="$1"
    _crl="$2"
    _bonus="${3:-0}"
    _strong_only="${4:-1}"

    EV_SCORE=0
    EV_VERDICT="BROKEN"
    EV_TTL_H=0
    EV_ROOT="none"
    EV_DEV=""
    EV_SHA=""
    EV_UDS_OK=0
    EV_REV=0
    EV_EXP=0

    [ -s "$_file" ] || return 1

    _kv=$("$RKCORE" inspect "$_file" "$_crl" 2>/dev/null) || return 1
    eval "$_kv"

    EV_VERDICT="$RK_VERDICT"
    EV_SCORE="$RK_SCORE"
    EV_TTL_H="$RK_TTL_HOURS"
    EV_ROOT="$RK_ROOT"
    EV_DEV="$RK_DEVICE_ID"
    EV_SHA="$RK_SHA256"
    EV_REV="$RK_REVOKED"
    EV_EXP="$RK_EXPIRED"

    if [ "$EV_SCORE" -le 0 ]; then
        return 0
    fi
    if [ "$_strong_only" = "1" ] && [ "$EV_VERDICT" != "STRONG" ]; then
        EV_SCORE=0
        return 0
    fi

    if teesim_uds_ready; then
        _ts_kv=$(teesim_verify_xml "$_file" 1 2>/dev/null)
        if [ $? -eq 0 ] && [ -n "$_ts_kv" ]; then
            eval "$_ts_kv"
            if [ "${TS_OK:-0}" != "1" ] || [ "${TS_KEYS:-0}" -le 0 ]; then
                EV_VERDICT="BROKEN"; EV_SCORE=0; return 0
            fi
            if [ "${TS_REVOKED:-0}" = "1" ]; then
                EV_VERDICT="REVOKED"; EV_REV=1; EV_SCORE=0; return 0
            fi
            if [ "${TS_EXPIRED:-0}" = "1" ]; then
                EV_VERDICT="EXPIRED"; EV_EXP=1; EV_SCORE=0; return 0
            fi
            if [ "${TS_CHAIN_OK:-0}" != "1" ] || [ "${TS_MATCH_LEAF:-0}" != "1" ]; then
                EV_VERDICT="INVALID_SIG"; EV_SCORE=0; return 0
            fi
            if [ "$_strong_only" = "1" ] && [ "${TS_GOOGLE:-0}" != "1" ]; then
                EV_VERDICT="SOFT"; EV_SCORE=0; return 0
            fi
            if [ "${TS_GOOGLE:-0}" = "1" ]; then
                EV_VERDICT="STRONG"
                EV_UDS_OK=1
                EV_SCORE=$((EV_SCORE + 2000))
                if [ "${TS_VB_VERDICT:-NONE}" = "APPROVED" ]; then
                    EV_SCORE=$((EV_SCORE + 800))
                elif [ "${TS_VB_VERDICT:-NONE}" = "NOT_APPROVED" ]; then
                    EV_SCORE=$((EV_SCORE - 500))
                fi
            fi
        fi
    fi

    [ "$EV_SCORE" -gt 0 ] && EV_SCORE=$((EV_SCORE + _bonus))
    return 0
}

run_takr_radar() {
    [ "$(rk_cfg_get ENABLE_TAKR_RADAR 1)" = "1" ] || return 0
    _tf="$CACHE_DIR/takr.json"
    if rk_fetch "$TAKR_API_URL" "${_tf}.tmp" 15; then
        mv -f "${_tf}.tmp" "$_tf"
        _tkv=$("$RKCORE" takr-summary "$_tf" 2>/dev/null)
        if [ -n "$_tkv" ]; then
            eval "$_tkv"
            state_set_many takr \
                total="${TAKR_TOTAL:-0}" \
                valid="${TAKR_VALID:-0}" \
                hw="${TAKR_HW:-0}" \
                best_id="${TAKR_BEST_ID:-0}" \
                best_ttl_h="${TAKR_BEST_TTL_H:-0}" \
                updated_at="$(rk_epoch)"
            rk_log "TAKR radar: valid=${TAKR_VALID:-0} hw=${TAKR_HW:-0} top=#${TAKR_BEST_ID:-0} ($(rk_fmt_ttl "${TAKR_BEST_TTL_H:-0}"))"
        fi
    else
        rm -f "${_tf}.tmp" 2>/dev/null
    fi
}

format_json_report() {
    _action="$1"
    _cur_verdict="$2"
    _cur_score="$3"
    _cur_ttl="$4"
    _cur_src="$5"
    _cur_dev="$6"
    _cur_root="$7"
    _cur_uds="$8"
    _cand_json="$9"
    shift 9
    _cur_sha="${1:-}"
    _ts_override="${2:-}"

    _dpid=$(rk_daemon_pid 2>/dev/null || echo 0)
    _drss=$(rk_daemon_rss_kb 2>/dev/null || echo 0)
    _ts_inst=0; teesim_installed && _ts_inst=1
    _ts_uds=0; teesim_uds_ready && _ts_uds=1
    _tr_inst=0; tricky_installed && _tr_inst=1
    _interval=$(rk_cfg_get CHECK_INTERVAL_SEC 86400)
    _min_ttl=$(rk_cfg_get MIN_TTL_HOURS 36)
    _strong=$(rk_cfg_get STRONG_ONLY 1)
    _prof=$(rk_cfg_get TEESIM_PROFILE '*')
    _sync_ts=$(rk_cfg_get SYNC_TRICKYSTORE 1)
    _purge=$(rk_cfg_get PURGE_REVOKED_KEYS 1)
    _pif_sync=$(rk_cfg_get PIF_AUTO_SYNC_PATCH 1)
    _pif_days=$(rk_cfg_get PIF_AUTO_UPDATE_DAYS 14)
    _pif_pref=$(rk_cfg_get PIF_PREFERRED_PRODUCT '')
    _takr_v=$(state_get takr valid 0)
    _takr_hw=$(state_get takr hw 0)
    _takr_id=$(state_get takr best_id 0)
    _takr_ttl=$(state_get takr best_ttl_h 0)
    _crl_src=$(state_get crl source none)
    _now="${_ts_override:-$(rk_epoch)}"
    _short_sha=$(printf '%s' "$_cur_sha" | cut -c1-12)

    _esc_dev=$(printf '%s' "$_cur_dev" | tr -d '\r\n' | sed 's/\\/\\\\/g; s/"/\\"/g')
    _esc_src=$(printf '%s' "$_cur_src" | tr -d '\r\n' | sed 's/\\/\\\\/g; s/"/\\"/g')
    _esc_prof=$(printf '%s' "$_prof" | tr -d '\r\n' | sed 's/\\/\\\\/g; s/"/\\"/g')
    _esc_pref=$(printf '%s' "$_pif_pref" | tr -d '\r\n' | sed 's/\\/\\\\/g; s/"/\\"/g')
    _pif_json=$(sh "$MODDIR/ext/pif.sh" json 2>/dev/null)
    [ -n "$_pif_json" ] || _pif_json='{}'
    cat <<EOF
{
  "version": "2.1.0",
  "updatedAt": ${_now},
  "lastAction": "${_action}",
  "daemonPid": ${_dpid},
  "daemonRssKb": ${_drss:-0},
  "backends": {
    "teesim": ${_ts_inst},
    "teesimUds": ${_ts_uds},
    "trickystore": ${_tr_inst}
  },
  "config": {
    "intervalSec": ${_interval},
    "minTtlHours": ${_min_ttl},
    "strongOnly": ${_strong},
    "teesimProfile": "${_esc_prof}",
    "syncTrickystore": ${_sync_ts},
    "purgeRevoked": ${_purge},
    "pifAutoSync": ${_pif_sync:-1},
    "pifAutoUpdateDays": ${_pif_days:-14},
    "pifPreferredProduct": "${_esc_pref}"
  },
  "active": {
    "verdict": "${_cur_verdict}",
    "score": ${_cur_score},
    "ttlHours": ${_cur_ttl},
    "source": "${_esc_src}",
    "deviceId": "${_esc_dev}",
    "root": "${_cur_root}",
    "sha": "${_short_sha}",
    "udsVerified": ${_cur_uds},
    "crlSource": "${_crl_src}"
  },
  "takr": {
    "valid": ${_takr_v},
    "hw": ${_takr_hw},
    "bestId": ${_takr_id},
    "bestTtlHours": ${_takr_ttl}
  },
  "pif": ${_pif_json},
  "candidates": [${_cand_json}]
}
EOF
}

write_json_report() {
    _tmp="${REPORT_JSON}.$$.tmp"
    format_json_report "$@" > "$_tmp" && mv -f "$_tmp" "$REPORT_JSON" || rm -f "$_tmp" 2>/dev/null
}

get_prev_candidates_json() {
    if [ -s "$REPORT_JSON" ]; then
        sed -n 's/^[[:space:]]*"candidates":[[:space:]]*\[\(.*\)\][[:space:]]*$/\1/p' "$REPORT_JSON" | head -n 1
    fi
}

emit_live_json() {
    if [ -s "$REPORT_JSON" ]; then
        _prev_cands=$(get_prev_candidates_json)
        _act=$(state_get active last_action "init")
        _ver=$(state_get active verdict "UNKNOWN")
        _sc=$(state_get active score "0")
        _ttl=$(state_get active ttl_h "0")
        _src=$(state_get active source "existing")
        _dev=$(state_get active device_id "")
        if [ -z "$_dev" ]; then
            _dev=$(sed -n 's/^[[:space:]]*"deviceId":[[:space:]]*"\(.*\)",$/\1/p' "$REPORT_JSON" | head -n 1)
        fi
        _rt=$(state_get active root "none")
        _uds=$(state_get active uds_verified "0")
        _sha=$(state_get active sha256 "")
        _ts=$(state_get active checked_at "")
        format_json_report "$_act" "$_ver" "$_sc" "$_ttl" "$_src" "$_dev" "$_rt" "$_uds" "$_prev_cands" "$_sha" "$_ts"
    else
        _kb=$(get_primary_keybox 2>/dev/null)
        _crl="$CACHE_DIR/crl.json"
        [ -s "$_crl" ] || _crl="/data/adb/teesim/attestation_status.json"
        [ -s "$_crl" ] || _crl=""
        if [ -n "$_kb" ]; then
            eval_candidate "$_kb" "$_crl" 0 0
            state_set_many active \
                verdict="$EV_VERDICT" score="$EV_SCORE" ttl_h="$EV_TTL_H" \
                source="$(state_get active source existing)" device_id="$EV_DEV" \
                root="$EV_ROOT" sha256="$EV_SHA" uds_verified="$EV_UDS_OK" \
                checked_at="$(rk_epoch)" last_action="init"
            write_json_report "init" "$EV_VERDICT" "$EV_SCORE" "$EV_TTL_H" "$(state_get active source existing)" "$EV_DEV" "$EV_ROOT" "$EV_UDS_OK" "" "$EV_SHA"
        else
            write_json_report "init" "MISSING" 0 0 "none" "" "none" 0 "" ""
        fi
        cat "$REPORT_JSON"
    fi
}

case "$MODE" in
    status)
        _kb=$(get_primary_keybox 2>/dev/null)
        _crl="$CACHE_DIR/crl.json"
        [ -s "$_crl" ] || _crl="/data/adb/teesim/attestation_status.json"
        [ -s "$_crl" ] || _crl=""
        echo "=== RequiemKeybox Status ==="
        echo "Daemon PID: $(rk_daemon_pid 2>/dev/null || echo stopped)"
        echo "Primary KB: ${_kb:-none}"
        if [ -n "$_kb" ]; then
            "$RKCORE" inspect "$_kb" "$_crl"
        fi
        if teesim_installed; then
            echo "--- TEESimulator Profiles ---"
            teesim_list_profiles "*"
        fi
        exit 0
        ;;
    json)
        emit_live_json
        exit 0
        ;;
    takr)
        run_takr_radar
        exit 0
        ;;
    apply)
        _safe_key=$(printf '%s' "$ARG1" | tr -cd 'A-Za-z0-9._-')
        _src_label="${ARG2:-$_safe_key}"
        _cand_xml="$CAND_DIR/${_safe_key}.xml"
        if [ -z "$_safe_key" ] || [ "$_safe_key" != "$ARG1" ] || [ ! -s "$_cand_xml" ]; then
            rk_log "ERR: manual apply failed — cached candidate '$ARG1' not found"
            exit 1
        fi
        if ! rk_lock; then
            rk_log "Another engine run is active; skipping manual apply ($_src_label)."
            exit 0
        fi
        trap cleanup_work EXIT INT TERM
        mkdir -p "$WORK" || exit 1
        STRONG_ONLY=$(rk_cfg_get STRONG_ONLY 1)
        SYNC_TRICKY=$(rk_cfg_get SYNC_TRICKYSTORE 1)
        TEESIM_PROF=$(rk_cfg_get TEESIM_PROFILE '*')
        TEESIM_KB_NAME=$(rk_cfg_get TEESIM_KEYBOX_NAME rk_active.xml)
        CRL_PATH=$(rk_ensure_crl 0 2>/dev/null || echo "")
        rk_log "=== Manual switch requested -> [$_src_label] ==="
        eval_candidate "$_cand_xml" "$CRL_PATH" 0 "$STRONG_ONLY"
        if [ "$EV_SCORE" -le 0 ]; then
            rk_log "ERR: manual switch rejected — [$_src_label] failed live check (verdict=$EV_VERDICT)"
            exit 1
        fi
        DEPLOYED=""
        if teesim_installed; then
            if teesim_deploy_xml "$_cand_xml" "$TEESIM_PROF" "$TEESIM_KB_NAME"; then
                DEPLOYED="TEESim"
            fi
        fi
        if [ "$SYNC_TRICKY" = "1" ] && tricky_installed; then
            if tricky_deploy_xml "$_cand_xml"; then
                [ -n "$DEPLOYED" ] && DEPLOYED="${DEPLOYED}+Tricky" || DEPLOYED="Tricky"
            fi
        fi
        if [ -z "$DEPLOYED" ]; then
            rk_log "ERR: neither TEESimulator nor TrickyStore detected for manual switch!"
            exit 1
        fi
        _prev_cands=$(get_prev_candidates_json)
        state_set_many active \
            verdict="$EV_VERDICT" score="$EV_SCORE" ttl_h="$EV_TTL_H" \
            source="$_src_label" device_id="$EV_DEV" root="$EV_ROOT" \
            sha256="$EV_SHA" uds_verified="$EV_UDS_OK" targets="$DEPLOYED" \
            rotated_at="$(rk_epoch)" checked_at="$(rk_epoch)" last_action="manual_switch"
        rk_update_prop "${EV_VERDICT} $(rk_fmt_ttl "$EV_TTL_H") | ${_src_label} (${DEPLOYED})"
        write_json_report "manual_switch" "$EV_VERDICT" "$EV_SCORE" "$EV_TTL_H" "$_src_label" "$EV_DEV" "$EV_ROOT" "$EV_UDS_OK" "$_prev_cands" "$EV_SHA"
        rk_log "=== Manual switch complete -> $DEPLOYED ($_src_label, score=$EV_SCORE, TTL $(rk_fmt_ttl "$EV_TTL_H")) ==="
        exit 0
        ;;
esac

if ! rk_lock; then
    rk_log "Another engine run is active; skipping ($MODE)."
    exit 0
fi
trap cleanup_work EXIT INT TERM
mkdir -p "$WORK" || exit 1

if [ "$MODE" = "boot" ]; then
    rk_wait_net 60 || rk_log "WARN: network not confirmed after 60s; proceeding with cache/retry"
fi

if [ "$MODE" = "boot" ] || [ "$MODE" = "scheduled" ]; then
    sh "$MODDIR/ext/pif.sh" auto-update 2>/dev/null || true
fi

MIN_TTL=$(rk_cfg_get MIN_TTL_HOURS 36)
STRONG_ONLY=$(rk_cfg_get STRONG_ONLY 1)
SPECTER_MAX=$(rk_cfg_get SPECTER_MAX_CANDIDATES 5)
SYNC_TRICKY=$(rk_cfg_get SYNC_TRICKYSTORE 1)
TEESIM_PROF=$(rk_cfg_get TEESIM_PROFILE '*')
TEESIM_KB_NAME=$(rk_cfg_get TEESIM_KEYBOX_NAME rk_active.xml)

rk_log "=== RequiemKeybox cycle start (mode=$MODE force=$FORCE strong_only=$STRONG_ONLY min_ttl=${MIN_TTL}h) ==="

CRL_PATH=$(rk_ensure_crl "$FORCE" 2>/dev/null || echo "")
if [ -n "$CRL_PATH" ]; then
    rk_log "CRL ready: $CRL_PATH (source=$(state_get crl source unknown))"
else
    rk_log "WARN: Google CRL unavailable; relying on local X.509 & TEESimulator UDS"
fi

CUR_KB=$(get_primary_keybox 2>/dev/null || echo "")
CUR_SCORE=0
CUR_VERDICT="MISSING"
CUR_TTL=0
CUR_ROOT="none"
CUR_DEV=""
CUR_SHA=""
CUR_UDS=0

if [ -n "$CUR_KB" ] && [ -s "$CUR_KB" ]; then
    eval_candidate "$CUR_KB" "$CRL_PATH" 0 "$STRONG_ONLY"
    CUR_SCORE="$EV_SCORE"
    CUR_VERDICT="$EV_VERDICT"
    CUR_TTL="$EV_TTL_H"
    CUR_ROOT="$EV_ROOT"
    CUR_DEV="$EV_DEV"
    CUR_SHA="$EV_SHA"
    CUR_UDS="$EV_UDS_OK"
    rk_log "Current keybox ($CUR_KB): verdict=$CUR_VERDICT score=$CUR_SCORE ttl=$(rk_fmt_ttl "$CUR_TTL") root=$CUR_ROOT uds=$CUR_UDS"
else
    rk_log "Current keybox: none installed"
fi

run_takr_radar

if [ "$FORCE" != "1" ] && [ "$CUR_VERDICT" = "STRONG" ] && [ "$CUR_SCORE" -ge 10000 ] && [ "$CUR_TTL" -ge "$MIN_TTL" ]; then
    _src=$(state_get active source "existing")
    _tgt=$(state_get active targets "")
    if [ -z "$_tgt" ]; then
        teesim_installed && _tgt="TEESim"
        if [ "$SYNC_TRICKY" = "1" ] && tricky_installed; then
            [ -n "$_tgt" ] && _tgt="${_tgt}+Tricky" || _tgt="Tricky"
        fi
        [ -z "$_tgt" ] && _tgt="none"
    fi
    rk_log "Current keybox is healthy ($CUR_VERDICT, $(rk_fmt_ttl "$CUR_TTL") >= ${MIN_TTL}h). Keeping intact."
    state_set_many active \
        verdict="$CUR_VERDICT" score="$CUR_SCORE" ttl_h="$CUR_TTL" \
        device_id="$CUR_DEV" root="$CUR_ROOT" sha256="$CUR_SHA" uds_verified="$CUR_UDS" \
        targets="$_tgt" checked_at="$(rk_epoch)" last_action="kept"
    rk_update_prop "STRONG $(rk_fmt_ttl "$CUR_TTL") | ${_src}"
    _prev_cands=$(get_prev_candidates_json)
    write_json_report "kept" "$CUR_VERDICT" "$CUR_SCORE" "$CUR_TTL" "$_src" "$CUR_DEV" "$CUR_ROOT" "$CUR_UDS" "$_prev_cands" "$CUR_SHA"
    exit 0
fi

rm -rf "$CAND_DIR" 2>/dev/null
mkdir -p "$CAND_DIR" 2>/dev/null
BEST_SCORE=0
BEST_FILE=""
BEST_SRC=""
BEST_VERDICT="NONE"
BEST_TTL=0
BEST_ROOT="none"
BEST_DEV=""
BEST_SHA=""
BEST_UDS=0
CAND_JSON=""
CAND_IDX=0

add_cand_json() {
    _cj_src="$1"; _cj_v="$2"; _cj_sc="$3"; _cj_ttl="$4"; _cj_uds="$5"; _cj_key="${6:-}"; _cj_sha="${7:-}"
    _esc_cs=$(printf '%s' "$_cj_src" | tr -d '\r\n' | sed 's/\\/\\\\/g; s/"/\\"/g')
    _short_csha=$(printf '%s' "$_cj_sha" | cut -c1-12)
    _entry="{\"source\":\"${_esc_cs}\",\"verdict\":\"${_cj_v}\",\"score\":${_cj_sc},\"ttlHours\":${_cj_ttl},\"uds\":${_cj_uds},\"key\":\"${_cj_key}\",\"sha\":\"${_short_csha}\"}"
    if [ -n "$CAND_JSON" ]; then
        CAND_JSON="${CAND_JSON},${_entry}"
    else
        CAND_JSON="${_entry}"
    fi
}

consider_xml() {
    _c_label="$1"
    _c_xml="$2"
    _c_bonus="${3:-0}"

    eval_candidate "$_c_xml" "$CRL_PATH" "$_c_bonus" "$STRONG_ONLY"
    rk_log "  Candidate [$_c_label]: verdict=$EV_VERDICT score=$EV_SCORE ttl=$(rk_fmt_ttl "$EV_TTL_H") root=$EV_ROOT uds=$EV_UDS_OK dev=${EV_DEV:-n/a}"

    _ckey=""
    if [ "$EV_SCORE" -gt 0 ]; then
        _ckey=$(printf '%s' "$_c_label" | tr -c 'A-Za-z0-9._-' '_')
        cp -f "$_c_xml" "$CAND_DIR/${_ckey}.xml" 2>/dev/null || _ckey=""
    fi
    add_cand_json "$_c_label" "$EV_VERDICT" "$EV_SCORE" "$EV_TTL_H" "$EV_UDS_OK" "$_ckey" "$EV_SHA"

    if [ "$EV_SCORE" -gt "$BEST_SCORE" ]; then
        BEST_SCORE="$EV_SCORE"
        BEST_FILE="$WORK/best.xml"
        cp -f "$_c_xml" "$BEST_FILE"
        BEST_SRC="$_c_label"
        BEST_VERDICT="$EV_VERDICT"
        BEST_TTL="$EV_TTL_H"
        BEST_ROOT="$EV_ROOT"
        BEST_DEV="$EV_DEV"
        BEST_SHA="$EV_SHA"
        BEST_UDS="$EV_UDS_OK"
    fi
}

src_safe_key() {
    printf '%s' "$1" | tr -cd 'A-Za-z0-9_'
}

src_health_is_open() {
    _sk=$(src_safe_key "$1")
    [ -n "$_sk" ] || return 1
    _thr=$(rk_cfg_get SRC_FAIL_THRESHOLD 3)
    _cd=$(rk_cfg_get SRC_COOLDOWN_SEC 86400)
    [ "${_thr:-3}" -gt 0 ] || return 1
    _fails=$(state_get src_health "${_sk}_fails" 0)
    _ts=$(state_get src_health "${_sk}_ts" 0)
    _now=$(rk_epoch)
    if [ "${_fails:-0}" -ge "${_thr:-3}" ] && [ $((_now - ${_ts:-0})) -lt "${_cd:-86400}" ]; then
        return 0
    fi
    return 1
}

src_health_ok() {
    _sk=$(src_safe_key "$1")
    [ -n "$_sk" ] || return 0
    _prev=$(state_get src_health "${_sk}_fails" 0)
    [ "${_prev:-0}" -gt 0 ] && state_set_many src_health "${_sk}_fails=0" "${_sk}_ts=$(rk_epoch)"
}

src_health_fail() {
    _sk=$(src_safe_key "$1")
    [ -n "$_sk" ] || return 0
    _prev=$(state_get src_health "${_sk}_fails" 0)
    _next=$(( ${_prev:-0} + 1 ))
    state_set_many src_health "${_sk}_fails=${_next}" "${_sk}_ts=$(rk_epoch)"
}

[ -f "$SRC_FILE" ] || cp -f "$MODDIR/config/sources.conf" "$SRC_FILE" 2>/dev/null

while IFS='|' read -r s_id s_dec s_url s_en; do
    case "$s_id" in ''|'#'*) continue ;; esac
    [ "${s_en:-0}" = "1" ] || continue

    if [ "$s_dec" = "local" ]; then
        if [ -d "$s_url" ]; then
            for _lf in "$s_url"/*.xml; do
                [ -s "$_lf" ] || continue
                _bn=$(basename "$_lf")
                consider_xml "local:${_bn}" "$_lf" 200
            done
        fi
        continue
    fi

    if [ "$FORCE" != "1" ] && src_health_is_open "$s_id"; then
        rk_log "  Source [$s_id]: circuit-breaker open (recent failures), skipping"
        add_cand_json "$s_id" "CIRCUIT_OPEN" 0 0 0
        continue
    fi

    if [ "$s_dec" = "specter_cat" ]; then
        _cat_f="$WORK/specter_cat.json"
        if rk_fetch "$s_url" "$_cat_f" 20; then
            src_health_ok "$s_id"
            _ranked=$("$RKCORE" specter-rank "$_cat_f" "${CRL_PATH:--}" "$SPECTER_MAX" 2>/dev/null)
            if [ -n "$_ranked" ]; then
                _old_ifs="$IFS"
                IFS='
'
                for _row in $_ranked; do
                    IFS="$_old_ifs"
                    _sp_src=$(printf '%s' "$_row" | cut -d'|' -f1)
                    _sp_ver=$(printf '%s' "$_row" | cut -d'|' -f2)
                    [ -n "$_sp_src" ] && [ -n "$_sp_ver" ] || continue
                    CAND_IDX=$((CAND_IDX + 1))
                    _raw="$WORK/c_${CAND_IDX}.raw"
                    _xml="$WORK/c_${CAND_IDX}.xml"
                    if rk_fetch "${SPECTER_KEY_BASE}/${_sp_src}/${_sp_ver}" "$_raw" 20; then
                        if "$RKCORE" decode "$_raw" "$_xml" specter >/dev/null 2>&1 || \
                           "$RKCORE" decode "$_raw" "$_xml" auto >/dev/null 2>&1; then
                            consider_xml "specter:${_sp_src}/${_sp_ver}" "$_xml" 0
                        else
                            rk_log "  Candidate [specter:${_sp_src}/${_sp_ver}]: decode failed"
                        fi
                    fi
                done
                IFS="$_old_ifs"
            else
                rk_log "  Source [specter_catalog]: 0 unrevoked future entries"
            fi
        else
            src_health_fail "$s_id"
            rk_log "  Source [specter_catalog]: fetch failed"
            add_cand_json "$s_id" "FETCH_FAIL" 0 0 0
        fi
        continue
    fi

    CAND_IDX=$((CAND_IDX + 1))
    _raw="$WORK/c_${CAND_IDX}.raw"
    _xml="$WORK/c_${CAND_IDX}.xml"
    if rk_fetch "$s_url" "$_raw" 20; then
        if "$RKCORE" decode "$_raw" "$_xml" "$s_dec" >/dev/null 2>&1; then
            src_health_ok "$s_id"
            consider_xml "$s_id" "$_xml" 0
        else
            src_health_fail "$s_id"
            rk_log "  Source [$s_id]: payload empty or decode($s_dec) failed"
            add_cand_json "$s_id" "DECODE_FAIL" 0 0 0
        fi
    else
        src_health_fail "$s_id"
        rk_log "  Source [$s_id]: fetch failed"
        add_cand_json "$s_id" "FETCH_FAIL" 0 0 0
    fi
done < "$SRC_FILE"

if [ "$BEST_SCORE" -le 0 ] || [ ! -s "$BEST_FILE" ]; then
    rk_log "WARN: no valid candidate found across all sources; preserving existing keybox ($CUR_VERDICT)"
    state_set_many active \
        verdict="$CUR_VERDICT" score="$CUR_SCORE" ttl_h="$CUR_TTL" \
        device_id="$CUR_DEV" root="$CUR_ROOT" sha256="$CUR_SHA" uds_verified="$CUR_UDS" \
        checked_at="$(rk_epoch)" last_action="no_candidate"
    rk_update_prop "${CUR_VERDICT} $(rk_fmt_ttl "$CUR_TTL") | no fresh source"
    write_json_report "no_candidate" "$CUR_VERDICT" "$CUR_SCORE" "$CUR_TTL" "$(state_get active source existing)" "$CUR_DEV" "$CUR_ROOT" "$CUR_UDS" "$CAND_JSON" "$CUR_SHA"
    exit 1
fi

if [ "$CUR_SCORE" -gt 0 ] && [ "$BEST_SCORE" -le "$CUR_SCORE" ] && [ "$CUR_SHA" = "$BEST_SHA" ]; then
    _tgt=$(state_get active targets "")
    if [ -z "$_tgt" ]; then
        teesim_installed && _tgt="TEESim"
        if [ "$SYNC_TRICKY" = "1" ] && tricky_installed; then
            [ -n "$_tgt" ] && _tgt="${_tgt}+Tricky" || _tgt="Tricky"
        fi
        [ -z "$_tgt" ] && _tgt="none"
    fi
    rk_log "Winner [$BEST_SRC] matches already installed keybox (score=$BEST_SCORE). Skipping redundant write."
    state_set_many active \
        verdict="$BEST_VERDICT" score="$BEST_SCORE" ttl_h="$BEST_TTL" \
        source="$BEST_SRC" device_id="$BEST_DEV" root="$BEST_ROOT" sha256="$BEST_SHA" \
        uds_verified="$BEST_UDS" targets="$_tgt" \
        checked_at="$(rk_epoch)" last_action="up_to_date"
    rk_update_prop "${BEST_VERDICT} $(rk_fmt_ttl "$BEST_TTL") | ${BEST_SRC}"
    write_json_report "up_to_date" "$BEST_VERDICT" "$BEST_SCORE" "$BEST_TTL" "$BEST_SRC" "$BEST_DEV" "$BEST_ROOT" "$BEST_UDS" "$CAND_JSON" "$BEST_SHA"
    exit 0
fi

if [ "$CUR_SCORE" -gt 0 ] && [ "$BEST_SCORE" -lt "$CUR_SCORE" ] && [ "$FORCE" != "1" ]; then
    rk_log "Anti-downgrade: current ($CUR_SCORE) > best candidate ($BEST_SCORE [$BEST_SRC]). Keeping current."
    _src=$(state_get active source existing)
    state_set_many active \
        verdict="$CUR_VERDICT" score="$CUR_SCORE" ttl_h="$CUR_TTL" \
        device_id="$CUR_DEV" root="$CUR_ROOT" sha256="$CUR_SHA" uds_verified="$CUR_UDS" \
        checked_at="$(rk_epoch)" last_action="kept_better"
    rk_update_prop "${CUR_VERDICT} $(rk_fmt_ttl "$CUR_TTL") | ${_src}"
    write_json_report "kept_better" "$CUR_VERDICT" "$CUR_SCORE" "$CUR_TTL" "$_src" "$CUR_DEV" "$CUR_ROOT" "$CUR_UDS" "$CAND_JSON" "$CUR_SHA"
    exit 0
fi

rk_log ">>> WINNER: [$BEST_SRC] verdict=$BEST_VERDICT score=$BEST_SCORE ttl=$(rk_fmt_ttl "$BEST_TTL") root=$BEST_ROOT uds=$BEST_UDS"

DEPLOYED=""
if teesim_installed; then
    if teesim_deploy_xml "$BEST_FILE" "$TEESIM_PROF" "$TEESIM_KB_NAME"; then
        DEPLOYED="TEESim"
    fi
fi

if [ "$SYNC_TRICKY" = "1" ] && tricky_installed; then
    if tricky_deploy_xml "$BEST_FILE"; then
        [ -n "$DEPLOYED" ] && DEPLOYED="${DEPLOYED}+Tricky" || DEPLOYED="Tricky"
    fi
fi

if [ -z "$DEPLOYED" ]; then
    rk_log "ERR: neither TEESimulator nor TrickyStore detected for deployment!"
    exit 1
fi

state_set_many active \
    verdict="$BEST_VERDICT" \
    score="$BEST_SCORE" \
    ttl_h="$BEST_TTL" \
    source="$BEST_SRC" \
    device_id="$BEST_DEV" \
    root="$BEST_ROOT" \
    sha256="$BEST_SHA" \
    uds_verified="$BEST_UDS" \
    targets="$DEPLOYED" \
    rotated_at="$(rk_epoch)" \
    checked_at="$(rk_epoch)" \
    last_action="rotated"

rk_update_prop "${BEST_VERDICT} $(rk_fmt_ttl "$BEST_TTL") | ${BEST_SRC} (${DEPLOYED})"
write_json_report "rotated" "$BEST_VERDICT" "$BEST_SCORE" "$BEST_TTL" "$BEST_SRC" "$BEST_DEV" "$BEST_ROOT" "$BEST_UDS" "$CAND_JSON" "$BEST_SHA"
rk_log "=== Rotation complete -> $DEPLOYED ($BEST_SRC, TTL $(rk_fmt_ttl "$BEST_TTL")) ==="
exit 0
