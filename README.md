# RequiemKeybox

**All-in-One native ARM64 Android root module** combining an autonomous cryptographic Keybox rotation engine (`rkcore`), an integrated **Zygisk PIF `[INJECT]`** module, and a **COUI 17 3-tab KSU WebUI** (`Keybox` / `PIF` / `Система`).

[![Latest Release](https://img.shields.io/github/v/release/RYM-REQUIEM/Requiem_KeyBox?label=Release&style=flat-square)](https://github.com/RYM-REQUIEM/Requiem_KeyBox/releases/latest)
[![Arch](https://img.shields.io/badge/Arch-arm64--v8a-blue?style=flat-square)](#)
[![License](https://img.shields.io/badge/License-GPLv3-green?style=flat-square)](LICENSE)

---

## Download

Grab the latest flashable module ZIP from **[GitHub Releases](https://github.com/RYM-REQUIEM/Requiem_KeyBox/releases/latest)**:

- **Archive**: `RequiemKeybox-v2.1.0.zip` (`182.2 KiB`)
- **SHA-256**: `a52f506209a73ec6bf6620a6e397f1ef9780f95942796c4f5c011c54521bafb9`

Automatic updates are supported directly in **FinaSU / KernelSU / SukiSU** via `updateJson`.

---

## Key Features

### 1. Autonomous Keybox Rotation (`rkcore` ARM64)
- **Cryptographic Inspection**: Parses X.509/ASN.1 DER certificate chains, classifies root SPKI SHA-256 (`Google Factory RSA`, `Google RKP CA1`, `AOSP`), checks expiration TTL and Google Attestation CRL revocation list.
- **Multi-Source Engine + Circuit-Breaker**: Supports local keybox pool (`/data/adb/requiem_keybox/custom`) plus 7 remote sources (`meowdump`, `meowdump_alt`, `meowdump_us`, `specter_catalog`, `evoker`, `yurikey`, `tricky_extra`) with multi-layer decoding (`megatron`, `specter`, `hex_b64`, `b64`, `raw`). Failing sources trip a 24h circuit-breaker (`CIRCUIT_OPEN`) to avoid wasting timeout budget.
- **Doze-Resilient Scheduler & Backoff**: Native `timerfd(CLOCK_BOOTTIME)` background daemon with fast exponential retry (`5m -> 15m -> 60m`) when offline or no fresh keybox is found.
- **TAKR Radar Telemetry**: Tracks live valid/hardware keybox availability and remaining TTL.

### 2. TEESimulator v4 & TrickyStore OSS Backends
- **TEESimulator v4 Native UDS Integration**:
  - Live pre-deployment verification via `GET /keybox/inspect?refresh=1` (chain signature, leaf match, Google root, expiry, CRL, RKP verdict).
  - Atomic `config.json` keybox & `patchLevel` patching with automatic original backups.
  - Zero-reboot hot reload (`POST /rescan`) and automatic revoked Keystore2 key cleanup (`PURGE_REVOKED_KEYS=1`).
- **TrickyStore OSS Sync & `target.txt` Manager**: Automatic active keybox sync (`SYNC_TRICKYSTORE=1`) plus 1-click core `target.txt` sync (`gms`, `gsf`, `vending`) and package editor in WebUI.

### 3. Integrated Zygisk PIF `[INJECT]`
- Process-private `/dev/__properties__/` virtualization inside `com.google.android.gms.unstable`.
- Java `Build` / `Build.VERSION` spoofing for `com.google.android.gms.unstable` and `com.android.vending` with safe RFC 8259 JSON escaping.
- **3-Tier Pixel Canary / Mirror Fetcher**: Primary live Pixel Canary scraper (`developer.android.com` + Android Flash Station + Pixel Security Bulletin) with automatic fallbacks to `KOWX712/PlayIntegrityFix` (`inject_s/pif.prop`) and `MeowDump/Integrity-Box` (`pixel.prop`).
- Automatic `SECURITY_PATCH` age monitoring (`PIF_MAX_AGE_DAYS=42`) and `PIF -> TEESimulator` security patch alignment.

### 4. COUI 17 KSU WebUI
- 3-tab interface (`Keybox` / `PIF` / `Система`) with floating capsule navigation bar, spring physics, non-blocking async jobs, PIF staleness badges, `target.txt` manager, circuit-breaker reset, and live log streaming.

---

## Requirements & Installation

- **Root Manager**: FinaSU / KernelSU / KernelSU-Next / SukiSU / Magisk (`arm64-v8a` only)
- **Zygisk**: ZygiskNext / ReZygisk / built-in Zygisk (required for PIF `[INJECT]`)
- **Attestation Backend**: [TEESimulator v4](https://github.com/JingMatrix/TEESimulator) (recommended) or TrickyStore OSS

1. Download `RequiemKeybox-v2.1.0.zip` from [Releases](https://github.com/RYM-REQUIEM/Requiem_KeyBox/releases/latest).
2. Flash in your root manager and **reboot**.
3. Open **RequiemKeybox WebUI** (or tap `Action`) to inspect status, rotate keybox, sync `target.txt`, or update PIF.

---

## Configuration

User configs live under `/data/adb/requiem_keybox/` (defaults in [`module/config/`](module/config)):

| File | Purpose |
|---|---|
| `config.prop` | Interval, `MIN_TTL_HOURS`, `STRONG_ONLY`, `TEESIM_PROFILE`, `PURGE_REVOKED_KEYS`, `PIF_AUTO_SYNC_PATCH`, `PIF_AUTO_UPDATE_DAYS`, `PIF_MAX_AGE_DAYS`, `SRC_FAIL_THRESHOLD`, `SRC_COOLDOWN_SEC` |
| `pif.prop` | Active Pixel fingerprint, `SECURITY_PATCH`, `DEVICE_INITIAL_SDK_INT`, and spoof flags |
| `sources.conf` | Keybox sources (`name\|decoder\|url_or_path\|enabled`) |
| `custom/` | Drop private `.xml` keyboxes here (highest priority via `local_pool`) |

---

## License

Released under [GNU GPL v3.0](LICENSE). Zygisk PIF injector components adapted from `KOWX712/PlayIntegrityFix` (GPL-3.0).
