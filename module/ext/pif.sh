#!/system/bin/sh

MODDIR="${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}"
. "$MODDIR/ext/common.sh"
. "$MODDIR/ext/net.sh"
. "$MODDIR/ext/teesim.sh"

pif_ensure_file() {
    if [ ! -f "$PIF_FILE" ]; then
        if [ -f "/data/adb/pif.prop" ]; then
            cp -f "/data/adb/pif.prop" "$PIF_FILE" 2>/dev/null
        elif [ -f "$MODDIR/config/pif.prop" ]; then
            cp -f "$MODDIR/config/pif.prop" "$PIF_FILE" 2>/dev/null
        fi
        chmod 0644 "$PIF_FILE" 2>/dev/null
    fi
}

pif_get() {
    _k="$1"; _def="$2"
    pif_ensure_file
    [ -f "$PIF_FILE" ] || { printf '%s\n' "$_def"; return 0; }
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
    ' "$PIF_FILE" 2>/dev/null)
    if [ $? -eq 0 ] && [ -n "$_v" ]; then
        printf '%s\n' "$_v"
    else
        printf '%s\n' "$_def"
    fi
}

pif_set_kv() {
    _k="$1"; _v="$2"
    pif_ensure_file
    _tmp="${PIF_FILE}.$$.tmp"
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
    ' "$PIF_FILE" > "$_tmp" && mv -f "$_tmp" "$PIF_FILE" && chmod 0644 "$PIF_FILE" || rm -f "$_tmp" 2>/dev/null
}

pif_state_get() {
    _k="$1"; _def="$2"
    [ -f "$PIF_STATE_FILE" ] || { printf '%s\n' "$_def"; return 0; }
    _v=$(awk -v key="$_k" '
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
    ' "$PIF_STATE_FILE" 2>/dev/null)
    if [ $? -eq 0 ] && [ -n "$_v" ]; then
        printf '%s\n' "$_v"
    else
        printf '%s\n' "$_def"
    fi
}

pif_kill_targets() {
    _killed=0
    for _pkg in com.google.android.gms.unstable com.android.vending; do
        for _p in $(pidof "$_pkg" 2>/dev/null); do
            kill -9 "$_p" 2>/dev/null && _killed=$((_killed + 1))
        done
    done
    rk_log "PIF: restarted target processes (killed=${_killed})"
}

pif_fetch_ref() {
    _url="$1"
    _out="$2"
    _ref="$3"
    _tmo="${4:-$(rk_cfg_get NET_TIMEOUT_SEC 20)}"
    _cap=$((_tmo + 10))
    _bb=$(rk_find_busybox 2>/dev/null)
    _to=$(rk_timeout_prefix "$_bb")
    rm -f "$_out" 2>/dev/null

    if command -v curl >/dev/null 2>&1; then
        if [ -n "$_to" ]; then
            $_to "$_cap" curl -fsSL --connect-timeout "$_tmo" --max-time "$_cap" \
                -H "Referer: $_ref" -o "$_out" "$_url" 2>/dev/null
        else
            curl -fsSL --connect-timeout "$_tmo" --max-time "$_cap" \
                -H "Referer: $_ref" -o "$_out" "$_url" 2>/dev/null
        fi
        [ $? -eq 0 ] && [ -s "$_out" ] && return 0
    fi
    if [ -n "$_bb" ]; then
        rm -f "$_out" 2>/dev/null
        if [ -n "$_to" ]; then
            $_to "$_cap" "$_bb" wget -q -T "$_tmo" --no-check-certificate --header="Referer: $_ref" -O "$_out" "$_url" 2>/dev/null
        else
            "$_bb" wget -q -T "$_tmo" --no-check-certificate --header="Referer: $_ref" -O "$_out" "$_url" 2>/dev/null
        fi
        [ $? -eq 0 ] && [ -s "$_out" ] && return 0
    fi
    rm -f "$_out" 2>/dev/null
    return 1
}

pif_reverse_lines() {
    _bb=$(rk_find_busybox 2>/dev/null)
    if [ -n "$_bb" ] && "$_bb" tac /dev/null >/dev/null 2>&1; then
        "$_bb" tac "$1"
    else
        awk '{ a[NR] = $0 } END { for (i = NR; i >= 1; i--) print a[i] }' "$1"
    fi
}

pif_sync_teesim() {
    pif_ensure_file
    _pif_patch=$(pif_get SECURITY_PATCH "")
    [ -n "$_pif_patch" ] || { rk_log "PIF sync: SECURITY_PATCH empty, skipping"; return 1; }
    if ! teesim_installed; then
        rk_log "PIF sync: TEESimulator not installed"
        return 0
    fi

    _sys_patch=$(getprop ro.build.version.security_patch 2>/dev/null | tr -d '\r\n')
    _pif_ym=$(printf '%s' "$_pif_patch" | cut -c1-7)
    _sys_ym=$(printf '%s' "$_sys_patch" | cut -c1-7)
    _prof=$(rk_cfg_get TEESIM_PROFILE '*')

    if [ -n "$_sys_ym" ] && [ "$_pif_ym" = "$_sys_ym" ]; then
        _target="system_property"
    else
        _target="$_pif_patch"
    fi

    _out=$("$RKCORE" teesim-patch-set "$TEESIM_CFG" "$_prof" "$_target" 2>/dev/null)
    if [ $? -eq 0 ]; then
        rk_log "PIF->TEESim patch sync: patchLevel -> ${_target} (pif=${_pif_patch} sys=${_sys_patch:-n/a}, ${_out})"
        if teesim_uds_ready; then
            _res="$RUN_DIR/ts_rescan_pif_$$.json"
            teesim_uds_call POST "/rescan" "$_res" && rk_log "PIF->TEESim: live POST /rescan OK"
            rm -f "$_res" 2>/dev/null
        fi
        state_set_many pif last_sync="$(rk_epoch)" synced_patch="$_target"
        return 0
    fi
    rk_log "WARN: PIF->TEESim patch sync failed for target=$_target"
    return 1
}

pif_scrape_devices() {
    _wdir="$1"
    rk_fetch "https://developer.android.com/about/versions" "$_wdir/versions.html" 20 || return 1
    _latest=$(grep -B4 -A2 'data-icon="preview' "$_wdir/versions.html" 2>/dev/null | grep -o 'href="/about/versions/.*[0-9]"' | cut -d'"' -f2 | head -n 1)
    [ -n "$_latest" ] || _latest=$(grep -oE 'href="/about/versions/[0-9]{2}"' "$_wdir/versions.html" 2>/dev/null | cut -d'"' -f2 | sort -ru | head -n 1)
    [ -n "$_latest" ] || return 1

    rk_fetch "https://developer.android.com${_latest}" "$_wdir/latest.html" 20 || return 1
    _fi_path=$(grep -o 'href=".*download.*"' "$_wdir/latest.html" 2>/dev/null | cut -d'"' -f2 | sort -ru | head -n 1)
    _ota_path=$(grep -o 'href=".*download-ota.*"' "$_wdir/latest.html" 2>/dev/null | cut -d'"' -f2 | sort -ru | head -n 1)
    [ -n "$_fi_path" ] && rk_fetch "https://developer.android.com${_fi_path}" "$_wdir/fi.html" 20
    [ -n "$_ota_path" ] && rk_fetch "https://developer.android.com${_ota_path}" "$_wdir/ota.html" 20

    _fi_cnt=0; [ -s "$_wdir/fi.html" ] && _fi_cnt=$(grep -c 'tr id=' "$_wdir/fi.html" 2>/dev/null || echo 0)
    _ota_cnt=0; [ -s "$_wdir/ota.html" ] && _ota_cnt=$(grep -c 'tr id=' "$_wdir/ota.html" 2>/dev/null || echo 0)
    _src="$_wdir/fi.html"
    [ "$_ota_cnt" -gt "$_fi_cnt" ] && _src="$_wdir/ota.html"
    [ -s "$_src" ] || return 1

    grep -A1 'tr id=' "$_src" | grep 'td' | sed 's;.*<td>\(.*\)</td>.*;\1;' > "$_wdir/models.txt"
    grep 'tr id=' "$_src" | sed 's;.*<tr id="\(.*\)">.*;\1_beta;' > "$_wdir/products.txt"
    [ -s "$_wdir/models.txt" ] && [ -s "$_wdir/products.txt" ] || return 1

    _jtmp="$CACHE_DIR/pif_models.$$.tmp"
    awk '
        NR==FNR { m[NR]=$0; n=NR; next }
        { p[FNR]=$0 }
        END {
            printf "["
            c=0
            for (i=1; i<=n; i++) {
                if (m[i] == "" || p[i] == "") continue
                gsub(/"/, "", m[i]); gsub(/"/, "", p[i])
                if (c > 0) printf ","
                printf "{\"model\":\"%s\",\"product\":\"%s\"}", m[i], p[i]
                c++
            }
            printf "]\n"
        }
    ' "$_wdir/models.txt" "$_wdir/products.txt" > "$_jtmp" && mv -f "$_jtmp" "$CACHE_DIR/pif_models.json"
    return 0
}

pif_patch_age_days() {
    _pat="$1"
    case "$_pat" in
        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
        *) echo "-1"; return 0 ;;
    esac
    _now=$(rk_epoch)
    _pe=$(awk -v d="$_pat" 'BEGIN {
        y = substr(d,1,4)+0; m = substr(d,6,2)+0; day = substr(d,9,2)+0
        if (m <= 2) { y -= 1; m += 12 }
        era = int(y / 400); yoe = y - era * 400
        doy = int((153 * (m - 3) + 2) / 5) + day - 1
        doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
        days = era * 146097 + doe - 719468
        print days * 86400
    }' 2>/dev/null)
    if [ -n "$_pe" ] && [ "${_now:-0}" -gt 0 ]; then
        _diff=$(( (_now - _pe) / 86400 ))
        [ "$_diff" -lt 0 ] && _diff=0
        echo "$_diff"
    else
        echo "-1"
    fi
}

pif_prop_read_from() {
    _file="$1"; _key="$2"
    awk -v key="$_key" '
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        {
            p = index($0, "=")
            if (p > 1 && substr($0, 1, p - 1) == key) {
                v = substr($0, p + 1)
                sub(/\r$/, "", v)
                print v
                exit
            }
        }
    ' "$_file" 2>/dev/null
}

pif_fetch_mirror_fallback() {
    _wdir="$1"
    rk_log "PIF: primary scraper failed, trying mirror fallbacks..."
    for _entry in \
        "kowx712|https://raw.githubusercontent.com/KOWX712/PlayIntegrityFix/inject_s/module/pif.prop" \
        "meowdump|https://github.com/MeowDump/Integrity-Box/releases/download/archive/pixel.prop"; do
        _tag="${_entry%%|*}"
        _url="${_entry#*|}"
        _mf="$_wdir/mirror_${_tag}.prop"
        if rk_fetch "$_url" "$_mf" 20; then
            _fp=$(pif_prop_read_from "$_mf" FINGERPRINT)
            _mod=$(pif_prop_read_from "$_mf" MODEL)
            _mfr=$(pif_prop_read_from "$_mf" MANUFACTURER)
            _pat=$(pif_prop_read_from "$_mf" SECURITY_PATCH)
            _sdk=$(pif_prop_read_from "$_mf" DEVICE_INITIAL_SDK_INT)
            [ -n "$_mfr" ] || _mfr="Google"
            [ -n "$_sdk" ] || _sdk="35"
            if [ -n "$_fp" ] && [ -n "$_pat" ]; then
                _sb=$(pif_get spoofBuild true)
                _sp=$(pif_get spoofProps true)
                _spr=$(pif_get spoofProvider false)
                _ss=$(pif_get spoofSignature false)
                _svb=$(pif_get spoofVendingBuild true)
                _svs=$(pif_get spoofVendingSdk false)
                _dbg=$(pif_get DEBUG false)
                _tmp="${PIF_FILE}.$$.tmp"
                cat > "$_tmp" <<EOF
FINGERPRINT=${_fp}
MANUFACTURER=${_mfr}
MODEL=${_mod:-Pixel}
SECURITY_PATCH=${_pat}
DEVICE_INITIAL_SDK_INT=${_sdk}
spoofBuild=${_sb}
spoofProps=${_sp}
spoofProvider=${_spr}
spoofSignature=${_ss}
spoofVendingBuild=${_svb}
spoofVendingSdk=${_svs}
DEBUG=${_dbg}
EOF
                mv -f "$_tmp" "$PIF_FILE" && chmod 0644 "$PIF_FILE"
                state_set_many pif \
                    updated_at="$(rk_epoch)" \
                    model="${_mod:-Pixel}" \
                    product="mirror_${_tag}" \
                    patch="$_pat" \
                    last_action="mirror_${_tag}"
                rk_log ">>> PIF updated via mirror [${_tag}]: ${_mod:-Pixel} (${_pat} / sdk=${_sdk})"
                if [ "$(rk_cfg_get PIF_AUTO_SYNC_PATCH 1)" = "1" ]; then
                    pif_sync_teesim
                fi
                pif_kill_targets
                return 0
            fi
        fi
    done
    rk_log "ERR: PIF mirror fallbacks also failed"
    return 1
}

pif_fetch_canary() {
    _want_prod="${1:-$(rk_cfg_get PIF_PREFERRED_PRODUCT '')}"
    [ "$_want_prod" = "auto" ] && _want_prod=""

    _wdir="$RUN_DIR/pif_work_$$"
    mkdir -p "$_wdir" || return 1
    rk_log "=== PIF: fetching fresh Pixel Canary fingerprint (preferred=${_want_prod:-auto}) ==="

    if ! pif_scrape_devices "$_wdir"; then
        rk_log "WARN: PIF failed to query developer.android.com preview catalog"
        if pif_fetch_mirror_fallback "$_wdir"; then
            rm -rf "$_wdir" 2>/dev/null
            return 0
        fi
        rm -rf "$_wdir" 2>/dev/null
        return 1
    fi

    _m_cnt=$(wc -l < "$_wdir/models.txt" 2>/dev/null | tr -cd '0-9')
    _p_cnt=$(wc -l < "$_wdir/products.txt" 2>/dev/null | tr -cd '0-9')
    _model=""
    _prod=""

    if [ -n "$_want_prod" ]; then
        _idx=$(grep -n "^${_want_prod}$" "$_wdir/products.txt" | head -n 1 | cut -d: -f1)
        if [ -n "$_idx" ]; then
            _prod="$_want_prod"
            _model=$(sed -n "${_idx}p" "$_wdir/models.txt")
        fi
    fi

    if [ -z "$_prod" ]; then
        if [ "${_m_cnt:-0}" -gt 0 ] && [ "$_m_cnt" -eq "${_p_cnt:-0}" ]; then
            _seed=$(($(rk_epoch) + $$))
            _pick=$(( (_seed % _m_cnt) + 1 ))
            _model=$(sed -n "${_pick}p" "$_wdir/models.txt")
            _prod=$(sed -n "${_pick}p" "$_wdir/products.txt")
        else
            _model="Pixel 10a"
            _prod="stallion_beta"
        fi
    fi

    _dev=$(printf '%s' "$_prod" | sed 's/_beta$//')
    rk_log "PIF: selected ${_model} (${_prod})"

    if ! rk_fetch "https://flash.android.com" "$_wdir/flash.html" 20; then
        rk_log "WARN: PIF failed to fetch flash.android.com"
        if pif_fetch_mirror_fallback "$_wdir"; then rm -rf "$_wdir" 2>/dev/null; return 0; fi
        rm -rf "$_wdir" 2>/dev/null
        return 1
    fi
    _fkey=$(grep -o '<body data-client-config=.*' "$_wdir/flash.html" | cut -d';' -f2 | cut -d'&' -f1)
    if [ -z "$_fkey" ]; then
        rk_log "WARN: PIF could not extract Flash Station client key"
        if pif_fetch_mirror_fallback "$_wdir"; then rm -rf "$_wdir" 2>/dev/null; return 0; fi
        rm -rf "$_wdir" 2>/dev/null
        return 1
    fi

    if ! pif_fetch_ref "https://content-flashstation-pa.googleapis.com/v1/builds?product=${_prod}&key=${_fkey}" "$_wdir/station.json" "https://flash.android.com" 20; then
        rk_log "WARN: PIF failed to query Flash Station builds for ${_prod}"
        if pif_fetch_mirror_fallback "$_wdir"; then rm -rf "$_wdir" 2>/dev/null; return 0; fi
        rm -rf "$_wdir" 2>/dev/null
        return 1
    fi

    pif_reverse_lines "$_wdir/station.json" | grep -m1 -A13 '"canary": true' > "$_wdir/canary.json"
    _id=$(grep 'releaseCandidateName' "$_wdir/canary.json" | head -n 1 | cut -d'"' -f4)
    _inc=$(grep 'buildId' "$_wdir/canary.json" | head -n 1 | cut -d'"' -f4)
    if [ -z "$_id" ] || [ -z "$_inc" ]; then
        rk_log "WARN: PIF no valid canary build found for ${_prod}"
        if pif_fetch_mirror_fallback "$_wdir"; then rm -rf "$_wdir" 2>/dev/null; return 0; fi
        rm -rf "$_wdir" 2>/dev/null
        return 1
    fi

    _fp="google/${_prod}/${_dev}:CANARY/${_id}/${_inc}:user/release-keys"
    _cid=$(grep '"id"' "$_wdir/canary.json" | head -n 1 | sed -e 's;.*canary-\(.*\)".*;\1;' -e 's;^\(.\{4\}\);\1-;')
    _patch=""
    if rk_fetch "https://source.android.com/docs/security/bulletin/pixel" "$_wdir/bull.html" 20 && [ -n "$_cid" ]; then
        _patch=$(grep "<td>${_cid}" "$_wdir/bull.html" | head -n 1 | sed 's;.*<td>\(.*\)</td>.*;\1;')
    fi
    [ -n "$_patch" ] || _patch="${_cid}-05"

    case "$_dev" in
        bluejay) _sdk=32 ;;
        panther|cheetah|lynx|felix|tangorpro) _sdk=33 ;;
        shiba|husky|akita|tokay|caiman|komodo|comet) _sdk=34 ;;
        tegu|stallion) _sdk=35 ;;
        frankel|blazer|mustang|rango) _sdk=36 ;;
        cubs|grizzly|kodiak|yogi) _sdk=37 ;;
        *) _sdk=37 ;;
    esac

    _sb=$(pif_get spoofBuild true)
    _sp=$(pif_get spoofProps true)
    _spr=$(pif_get spoofProvider false)
    _ss=$(pif_get spoofSignature false)
    _svb=$(pif_get spoofVendingBuild true)
    _svs=$(pif_get spoofVendingSdk false)
    _dbg=$(pif_get DEBUG false)

    _tmp="${PIF_FILE}.$$.tmp"
    cat > "$_tmp" <<EOF
FINGERPRINT=${_fp}
MANUFACTURER=Google
MODEL=${_model}
SECURITY_PATCH=${_patch}
DEVICE_INITIAL_SDK_INT=${_sdk}
spoofBuild=${_sb}
spoofProps=${_sp}
spoofProvider=${_spr}
spoofSignature=${_ss}
spoofVendingBuild=${_svb}
spoofVendingSdk=${_svs}
DEBUG=${_dbg}
EOF
    mv -f "$_tmp" "$PIF_FILE" && chmod 0644 "$PIF_FILE"
    rm -rf "$_wdir" 2>/dev/null

    state_set_many pif \
        updated_at="$(rk_epoch)" \
        model="$_model" \
        product="$_prod" \
        patch="$_patch" \
        last_action="canary_updated"

    rk_log ">>> PIF updated: ${_model} (${_id} / ${_patch} / sdk=${_sdk})"

    if [ "$(rk_cfg_get PIF_AUTO_SYNC_PATCH 1)" = "1" ]; then
        pif_sync_teesim
    fi
    pif_kill_targets
    return 0
}

pif_maybe_auto_update() {
    _days=$(rk_cfg_get PIF_AUTO_UPDATE_DAYS 14)
    _max_age=$(rk_cfg_get PIF_MAX_AGE_DAYS 42)
    _cur_pat=$(pif_get SECURITY_PATCH "")
    _page=$(pif_patch_age_days "$_cur_pat")
    if [ "${_max_age:-42}" -gt 0 ] && [ "${_page:-0}" -ge "${_max_age:-42}" ]; then
        rk_log "PIF auto-update triggered: SECURITY_PATCH=${_cur_pat} stale (${_page}d >= ${_max_age}d)"
        pif_fetch_canary ""
        return $?
    fi
    case "$_days" in ''|0|*[!0-9]*) return 0 ;; esac
    _now=$(rk_epoch)
    _last=$(state_get pif updated_at 0)
    if [ "${_last:-0}" -le 0 ]; then
        state_set pif updated_at "$_now"
        return 0
    fi
    _age=$((_now - _last))
    _limit=$((_days * 86400))
    if [ "$_age" -ge "$_limit" ]; then
        rk_log "PIF auto-update triggered (age=$((_age / 86400))d >= ${_days}d)"
        pif_fetch_canary ""
    fi
}

pif_emit_json() {
    pif_ensure_file
    _fp=$(pif_get FINGERPRINT "")
    _mfr=$(pif_get MANUFACTURER "Google")
    _mod=$(pif_get MODEL "")
    _pat=$(pif_get SECURITY_PATCH "")
    _sdk=$(pif_get DEVICE_INITIAL_SDK_INT "35")
    _sb=0; [ "$(pif_get spoofBuild true)" = "true" ] && _sb=1
    _sp=0; [ "$(pif_get spoofProps true)" = "true" ] && _sp=1
    _spr=0; [ "$(pif_get spoofProvider false)" = "true" ] && _spr=1
    _ss=0; [ "$(pif_get spoofSignature false)" = "true" ] && _ss=1
    _svb=0; [ "$(pif_get spoofVendingBuild true)" = "true" ] && _svb=1
    _svs=0; [ "$(pif_get spoofVendingSdk false)" = "true" ] && _svs=1
    _dbg=0; [ "$(pif_get DEBUG false)" = "true" ] && _dbg=1
    _so=0; [ -f "$PIF_SCRIPT_ONLY" ] && _so=1

    _ist=$(pif_state_get status "pending_reboot")
    _igms=$(pif_state_get gms "none")
    _iven=$(pif_state_get vending "none")
    _iat=$(pif_state_get updated_at "0")
    _upd=$(state_get pif updated_at "0")
    _lact=$(state_get pif last_action "")

    _conflict=0
    for _cm in /data/adb/modules/playintegrityfix /data/adb/modules/playintegrityfork; do
        if [ -d "$_cm" ] && [ ! -f "$_cm/disable" ] && [ ! -f "$_cm/remove" ]; then
            _conflict=1
        fi
    done

    _sys_patch=$(getprop ro.build.version.security_patch 2>/dev/null | tr -d '\r\n')
    _ts_patch="unknown"
    _ts_os="unknown"
    if [ -f "$TEESIM_CFG" ]; then
        _ts_patch=$(awk -F'"' '/"system":/ { print $4; exit }' "$TEESIM_CFG" 2>/dev/null)
        _ts_os=$(awk -F'"' '/"osVersion":/ { print $4; exit }' "$TEESIM_CFG" 2>/dev/null)
        [ -n "$_ts_os" ] || _ts_os="harvested ($(getprop ro.build.version.release 2>/dev/null))"
    fi

    _eff_ts_patch="$_ts_patch"
    [ "$_ts_patch" = "system_property" ] && _eff_ts_patch="$_sys_patch"
    _aligned=0
    if [ -n "$_pat" ] && [ -n "$_eff_ts_patch" ]; then
        [ "$(printf '%s' "$_pat" | cut -c1-7)" = "$(printf '%s' "$_eff_ts_patch" | cut -c1-7)" ] && _aligned=1
    fi
    _patch_age=$(pif_patch_age_days "$_pat")
    _max_age=$(rk_cfg_get PIF_MAX_AGE_DAYS 42)
    _patch_stale=0
    if [ "${_max_age:-42}" -gt 0 ] && [ "${_patch_age:-0}" -ge "${_max_age:-42}" ]; then
        _patch_stale=1
    fi

    _esc() { printf '%s' "$1" | tr -d '\r\n' | sed 's/\\/\\\\/g; s/"/\\"/g'; }
    _models="[]"
    [ -s "$CACHE_DIR/pif_models.json" ] && _models=$(cat "$CACHE_DIR/pif_models.json" 2>/dev/null)
    [ -n "$_models" ] || _models="[]"

    cat <<EOF
{
  "injectStatus": "$(_esc "$_ist")",
  "gms": "$(_esc "$_igms")",
  "vending": "$(_esc "$_iven")",
  "injectAt": ${_iat:-0},
  "scriptOnly": ${_so},
  "conflictOldPif": ${_conflict},
  "updatedAt": ${_upd:-0},
  "lastAction": "$(_esc "$_lact")",
  "fingerprint": "$(_esc "$_fp")",
  "manufacturer": "$(_esc "$_mfr")",
  "model": "$(_esc "$_mod")",
  "securityPatch": "$(_esc "$_pat")",
  "patchAgeDays": ${_patch_age:--1},
  "patchStale": ${_patch_stale},
  "initialSdk": "$(_esc "$_sdk")",
  "sysPatch": "$(_esc "$_sys_patch")",
  "teesimPatch": "$(_esc "$_ts_patch")",
  "teesimOs": "$(_esc "$_ts_os")",
  "patchAligned": ${_aligned},
  "spoofBuild": ${_sb},
  "spoofProps": ${_sp},
  "spoofProvider": ${_spr},
  "spoofSignature": ${_ss},
  "spoofVendingBuild": ${_svb},
  "spoofVendingSdk": ${_svs},
  "debug": ${_dbg},
  "models": ${_models}
}
EOF
}

case "${1:-}" in
    fetch)
        shift
        pif_fetch_canary "${1:-}"
        ;;
    list-models)
        _wdir="$RUN_DIR/pif_models_$$"
        mkdir -p "$_wdir"
        if pif_scrape_devices "$_wdir"; then
            cat "$CACHE_DIR/pif_models.json"
            rm -rf "$_wdir" 2>/dev/null
            exit 0
        fi
        rm -rf "$_wdir" 2>/dev/null
        [ -s "$CACHE_DIR/pif_models.json" ] && cat "$CACHE_DIR/pif_models.json" || echo "[]"
        ;;
    sync-teesim)
        pif_sync_teesim
        pif_kill_targets
        ;;
    set)
        _k="$2"; _v="$3"
        case "$_k" in
            SCRIPT_ONLY)
                if [ "$_v" = "1" ] || [ "$_v" = "true" ]; then
                    : > "$PIF_SCRIPT_ONLY"
                else
                    rm -f "$PIF_SCRIPT_ONLY" 2>/dev/null
                fi
                rk_log "PIF: script_only=${_v}"
                pif_kill_targets
                ;;
            spoofBuild|spoofProps|spoofProvider|spoofSignature|spoofVendingBuild|spoofVendingSdk|DEBUG)
                [ "$_v" = "1" ] && _v="true"
                [ "$_v" = "0" ] && _v="false"
                pif_set_kv "$_k" "$_v"
                rk_log "PIF: set ${_k}=${_v}"
                pif_kill_targets
                ;;
            FINGERPRINT|MANUFACTURER|MODEL|SECURITY_PATCH|DEVICE_INITIAL_SDK_INT)
                pif_set_kv "$_k" "$_v"
                rk_log "PIF: set ${_k}=${_v}"
                if [ "$_k" = "SECURITY_PATCH" ] && [ "$(rk_cfg_get PIF_AUTO_SYNC_PATCH 1)" = "1" ]; then
                    pif_sync_teesim
                fi
                pif_kill_targets
                ;;
            *)
                echo '{"error":"invalid_pif_key"}' >&2
                exit 1
                ;;
        esac
        ;;
    set-profile)
        _fp="$2"; _mfr="$3"; _mod="$4"; _pat="$5"; _sdk="$6"
        [ -n "$_fp" ] || { echo '{"error":"empty_fingerprint"}' >&2; exit 1; }
        pif_set_kv FINGERPRINT "$_fp"
        [ -n "$_mfr" ] && pif_set_kv MANUFACTURER "$_mfr"
        [ -n "$_mod" ] && pif_set_kv MODEL "$_mod"
        [ -n "$_pat" ] && pif_set_kv SECURITY_PATCH "$_pat"
        [ -n "$_sdk" ] && pif_set_kv DEVICE_INITIAL_SDK_INT "$_sdk"
        state_set_many pif updated_at="$(rk_epoch)" model="$_mod" patch="$_pat" last_action="manual_edit"
        rk_log "PIF: manual profile saved (${_mod:-custom}, patch=${_pat:-n/a})"
        if [ "$(rk_cfg_get PIF_AUTO_SYNC_PATCH 1)" = "1" ] && [ -n "$_pat" ]; then
            pif_sync_teesim
        fi
        pif_kill_targets
        ;;
    kill-targets)
        pif_kill_targets
        ;;
    auto-update)
        pif_maybe_auto_update
        ;;
    json)
        pif_emit_json
        ;;
    *)
        ;;
esac
