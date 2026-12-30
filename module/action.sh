#!/system/bin/sh

MODDIR="${0%/*}"
export MODDIR
export RK_VERBOSE=1

. "$MODDIR/ext/common.sh"

echo "========================================="
echo "  RequiemKeybox — Live Keybox Audit"
echo "========================================="

sh "$MODDIR/ext/engine.sh" manual
RC=$?

echo "-----------------------------------------"
echo "Verdict : $(state_get active verdict unknown)"
echo "Source  : $(state_get active source existing)"
echo "Score   : $(state_get active score 0)"
echo "TTL     : $(rk_fmt_ttl "$(state_get active ttl_h 0)")"
echo "Targets : $(state_get active targets none)"
echo "Daemon  : PID $(rk_daemon_pid 2>/dev/null || echo stopped)"
echo "========================================="

exit "$RC"
