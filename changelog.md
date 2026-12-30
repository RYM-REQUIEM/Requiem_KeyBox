## RequiemKeybox v2.1.0

### What's New
- **Doze-Resilient Daemon & Smart Network Backoff (`rkcore`)**: Replaced `nanosleep` with `timerfd(CLOCK_BOOTTIME)` + `poll()` so scheduled checks stay accurate across deep Doze. Failed cycles (offline / no candidates) now trigger fast exponential backoff (`5m -> 15m -> 60m`) instead of waiting 24h.
- **Per-Source Health & Circuit-Breaker**: Sources failing 3+ consecutive times are automatically skipped (`CIRCUIT_OPEN`, 0 ms overhead) for 24h and auto-retried on cooldown or `Force Rotation` (with a manual reset button in WebUI).
- **Expanded Live Keybox Sources**: Added `meowdump_alt` (`Megatron16`) and `meowdump_us` (`Megatronus`) alongside `local_pool`, `meowdump`, `specter_catalog`, `evoker`, `yurikey`, and `tricky_extra`.
- **Resilient PIF Fetcher & Freshness Tracking**: Added 2-tier PIF mirror fallbacks (`KOWX712/PlayIntegrityFix` `inject_s/pif.prop` -> `MeowDump/Integrity-Box` `pixel.prop`) when Google HTML scraping fails, plus automatic `SECURITY_PATCH` age tracking (`PIF_MAX_AGE_DAYS=42`) with stale badges in WebUI.
- **TrickyStore `target.txt` Manager**: Built-in 1-click core sync (`com.google.android.gms`, `com.google.android.gsf`, `com.android.vending`) plus add/remove package controls directly inside the System tab of the COUI 17 WebUI.
- **Zygisk JSON Escaping Fix**: Proper RFC 8259 string escaping in `propMapToJson()` inside the native Zygisk PIF injector.
- **Manager Auto-Update Ready**: Added `updateJson` to `module.prop` pointing to `RYM-REQUIEM/Requiem_KeyBox`.
