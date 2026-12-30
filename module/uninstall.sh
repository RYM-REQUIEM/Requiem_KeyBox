#!/system/bin/sh

DATA_DIR="/data/adb/requiem_keybox"
PID_FILE="$DATA_DIR/run/rkd.pid"

if [ -f "$PID_FILE" ]; then
    _p=$(cat "$PID_FILE" 2>/dev/null | tr -cd '0-9')
    [ -n "$_p" ] && kill "$_p" 2>/dev/null
fi

rm -rf "$DATA_DIR/run" "$DATA_DIR/cache" 2>/dev/null
