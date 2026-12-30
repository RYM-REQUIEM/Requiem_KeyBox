#!/system/bin/sh

GOOGLE_CRL_URL="https://android.googleapis.com/attestation/status"
TAKR_API_URL="https://keybox.kowx712.cc/api/keyboxes"
SPECTER_KEY_BASE="https://rawbin.dpejoh.com/key"

rk_find_busybox() {
    for _bb in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox /data/adb/ap/bin/busybox \
               /data/adb/modules/busybox-ndk/system/*/busybox "$(command -v busybox 2>/dev/null)"; do
        [ -n "$_bb" ] && [ -x "$_bb" ] && { printf '%s\n' "$_bb"; return 0; }
    done
    return 1
}

rk_timeout_prefix() {
    _bb="$1"
    if timeout -k 1 2 true >/dev/null 2>&1; then
        echo "timeout -k 3"
    elif timeout 2 true >/dev/null 2>&1; then
        echo "timeout"
    elif [ -n "$_bb" ] && "$_bb" timeout -k 1 2 true >/dev/null 2>&1; then
        echo "$_bb timeout -k 3"
    elif [ -n "$_bb" ] && "$_bb" timeout 2 true >/dev/null 2>&1; then
        echo "$_bb timeout"
    else
        echo ""
    fi
}

rk_fetch() {
    _url="$1"
    _out="$2"
    _tmo="${3:-$(rk_cfg_get NET_TIMEOUT_SEC 20)}"
    _cap=$((_tmo + 10))
    _bb=$(rk_find_busybox 2>/dev/null)
    _to=$(rk_timeout_prefix "$_bb")
    rm -f "$_out" 2>/dev/null

    if command -v curl >/dev/null 2>&1; then
        if [ -n "$_to" ]; then
            $_to "$_cap" curl -fsSL --connect-timeout "$_tmo" --max-time "$_cap" \
                -A "RequiemKeybox/1.0" -H "Cache-Control: no-cache" \
                -o "$_out" "$_url" 2>/dev/null
        else
            curl -fsSL --connect-timeout "$_tmo" --max-time "$_cap" \
                -A "RequiemKeybox/1.0" -H "Cache-Control: no-cache" \
                -o "$_out" "$_url" 2>/dev/null
        fi
        [ $? -eq 0 ] && [ -s "$_out" ] && return 0
    fi

    if [ -n "$_bb" ]; then
        rm -f "$_out" 2>/dev/null
        if [ -n "$_to" ]; then
            $_to "$_cap" "$_bb" wget -q -T "$_tmo" --no-check-certificate -O "$_out" "$_url" 2>/dev/null
        else
            "$_bb" wget -q -T "$_tmo" --no-check-certificate -O "$_out" "$_url" 2>/dev/null
        fi
        [ $? -eq 0 ] && [ -s "$_out" ] && return 0
    fi

    if command -v wget >/dev/null 2>&1; then
        rm -f "$_out" 2>/dev/null
        if [ -n "$_to" ]; then
            $_to "$_cap" wget -q -T "$_tmo" -O "$_out" "$_url" 2>/dev/null
        else
            wget -q -T "$_tmo" -O "$_out" "$_url" 2>/dev/null
        fi
        [ $? -eq 0 ] && [ -s "$_out" ] && return 0
    fi

    rm -f "$_out" 2>/dev/null
    return 1
}

rk_wait_net() {
    _max="${1:-60}"
    _i=0
    while [ "$_i" -lt "$_max" ]; do
        if ip route get 1.1.1.1 >/dev/null 2>&1 || ping -c 1 -W 2 1.1.1.1 >/dev/null 2>&1; then
            return 0
        fi
        sleep 3
        _i=$((_i + 3))
    done
    return 1
}

rk_ensure_crl() {
    _force="${1:-0}"
    _crl="$CACHE_DIR/crl.json"
    _now=$(rk_epoch)
    _last=$(state_get crl updated_at 0)

    if [ "$_force" != "1" ] && [ -s "$_crl" ] && [ $((_now - _last)) -lt 600 ]; then
        printf '%s\n' "$_crl"
        return 0
    fi

    _tmp="${_crl}.$$.tmp"
    if rk_fetch "${GOOGLE_CRL_URL}?ts=${_now}" "$_tmp" 20 && grep -q '"entries"' "$_tmp" 2>/dev/null; then
        mv -f "$_tmp" "$_crl"
        state_set_many crl updated_at="$_now" source="online"
        printf '%s\n' "$_crl"
        return 0
    fi
    rm -f "$_tmp" 2>/dev/null

    if [ -s "$_crl" ]; then
        state_set crl source "cache"
        printf '%s\n' "$_crl"
        return 0
    fi
    if [ -s "/data/adb/teesim/attestation_status.json" ]; then
        cp -f "/data/adb/teesim/attestation_status.json" "$_crl" 2>/dev/null
        state_set crl source "teesim_cache"
        printf '%s\n' "$_crl"
        return 0
    fi
    return 1
}
