#!/system/bin/sh

STATE_FILE="${STATE_FILE:-/data/adb/requiem_keybox/state.prop}"

state_get() {
    _s="$1"; _k="$2"; _d="$3"
    [ -f "$STATE_FILE" ] || { printf '%s\n' "$_d"; return 0; }
    _v=$(awk -v sec="[$_s]" -v key="$_k" '
        /^[[:space:]]*\[/ { cur=$0; sub(/^[[:space:]]+/,"",cur); sub(/[[:space:]]+$/,"",cur); next }
        cur == sec {
            idx = index($0, "=")
            if (idx > 1 && substr($0, 1, idx - 1) == key) {
                v = substr($0, idx + 1)
                sub(/\r$/, "", v)
                print v
                found = 1
                exit
            }
        }
        END { if (!found) exit 1 }
    ' "$STATE_FILE" 2>/dev/null)
    if [ $? -eq 0 ] && [ -n "$_v" ]; then
        printf '%s\n' "$_v"
    else
        printf '%s\n' "$_d"
    fi
}

state_set_many() {
    _s="$1"; shift
    [ -n "$_s" ] || return 1
    mkdir -p "$(dirname "$STATE_FILE")" 2>/dev/null || return 1
    _tmp="${STATE_FILE}.$$.tmp"
    _pairs=""
    for _kv in "$@"; do
        _pairs="${_pairs}${_kv}
"
    done
    if [ ! -f "$STATE_FILE" ]; then
        {
            printf '[%s]\n' "$_s"
            printf '%s' "$_pairs"
        } > "$_tmp" && mv -f "$_tmp" "$STATE_FILE"
        _rc=$?
        [ "$_rc" -ne 0 ] && rm -f "$_tmp" 2>/dev/null
        return "$_rc"
    fi
    RK_PAIRS="$_pairs" awk -v sec="[$_s]" '
        BEGIN {
            n = split(ENVIRON["RK_PAIRS"], arr, "\n")
            for (i = 1; i <= n; i++) {
                if (arr[i] == "") continue
                p = index(arr[i], "=")
                if (p > 1) {
                    k = substr(arr[i], 1, p - 1)
                    v = substr(arr[i], p + 1)
                    vals[k] = v
                    order[++cnt] = k
                }
            }
        }
        function flush_missing() {
            for (i = 1; i <= cnt; i++) {
                k = order[i]
                if (!(k in seen)) {
                    print k "=" vals[k]
                    seen[k] = 1
                }
            }
        }
        /^[[:space:]]*\[/ {
            if (in_sec) { flush_missing(); in_sec = 0 }
            cur = $0; sub(/^[[:space:]]+/,"",cur); sub(/[[:space:]]+$/,"",cur)
            if (cur == sec) { in_sec = 1; had_sec = 1 }
            print $0
            next
        }
        {
            if (in_sec) {
                p = index($0, "=")
                if (p > 1) {
                    k = substr($0, 1, p - 1)
                    if (k in vals) {
                        if (!(k in seen)) {
                            print k "=" vals[k]
                            seen[k] = 1
                        }
                        next
                    }
                }
            }
            print $0
        }
        END {
            if (in_sec) flush_missing()
            else if (!had_sec) {
                print ""
                print sec
                flush_missing()
            }
        }
    ' "$STATE_FILE" > "$_tmp" && mv -f "$_tmp" "$STATE_FILE"
    _rc=$?
    [ "$_rc" -ne 0 ] && rm -f "$_tmp" 2>/dev/null
    return "$_rc"
}

state_set() {
    state_set_many "$1" "$2=$3"
}
