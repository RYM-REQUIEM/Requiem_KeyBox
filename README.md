# RequiemKeybox

**All-in-One native ARM64 Android root module** combining an autonomous cryptographic Keybox rotation engine (kcore), an integrated **Zygisk PIF [INJECT]** module, and a **COUI 17 3-tab KSU WebUI** (Keybox / PIF / Система).

[![Latest Release](https://img.shields.io/github/v/release/RYM-REQUIEM/Requiem_KeyBox?label=Release&style=flat-square)](https://github.com/RYM-REQUIEM/Requiem_KeyBox/releases/latest)
[![Arch](https://img.shields.io/badge/Arch-arm64--v8a-blue?style=flat-square)](#)
[![License](https://img.shields.io/badge/License-GPLv3-green?style=flat-square)](LICENSE)

---

## Download

Grab the latest flashable module ZIP directly from **[GitHub Releases](https://github.com/RYM-REQUIEM/Requiem_KeyBox/releases/latest)**:

- **Archive**: RequiemKeybox-v2.0.0.zip (178.5 KiB)
- **SHA-256**: `44e3ec9159e15b0b1541b648d8c6d6f2c7daaf6c5b8a9614afac9a8511217d92`

---

## Key Features

### 1. Autonomous Keybox Rotation (kcore ARM64)
- **Cryptographic Inspection**: Parses X.509/ASN.1 DER certificate chains, classifies root SPKI SHA-256 (Google Factory RSA, Google RKP CA1, AOSP), checks expiration TTL and Google Attestation CRL revocation list.
- **Multi-Source Engine**: Supports local keybox pool (/data/adb/requiem_keybox/custom) plus multiple remote sources with automatic multi-layer decoding (megatron, specter, hex_b64, 64, aw).
- **TAKR Radar Telemetry**: Tracks live valid/hardware keybox availability and remaining TTL.
- **Low-Overhead Scheduler**: Lightweight native background daemon using CLOCK_BOOTTIME with configurable check intervals (CHECK_INTERVAL_SEC, BOOT_DELAY_SEC, MIN_TTL_HOURS).

### 2. TEESimulator v4 & TrickyStore OSS Backends
- **TEESimulator v4 Native UDS Integration**:
  - Live pre-deployment verification via GET /keybox/inspect?refresh=1 (verifies chain signature, leaf match, Google root, expiry, CRL, and RKP approval verdict).
  - Atomic config.json keybox & patchLevel patching with automatic original config backups.
  - Zero-reboot hot reload via POST /rescan.
  - Automatic cleanup of revoked/expired Keystore2 keys (PURGE_REVOKED_KEYS=1).
- **TrickyStore OSS Sync**: Automatic synchronization of active keybox (SYNC_TRICKYSTORE=1).

### 3. Integrated Zygisk PIF [INJECT]
- Process-private /dev/__properties__/ virtualization inside com.google.android.gms.unstable.
- Java Build / Build.VERSION spoofing for com.google.android.gms.unstable and com.android.vending.
- Automatic fresh **Pixel Canary** fingerprint fetching (developer.android.com + Android Flash Station + Pixel Security Bulletin) with automatic PIF -> TEESimulator security patch level synchronization.
- Live runtime telemetry at /data/adb/requiem_keybox/run/pif_inject.state.

### 4. COUI 17 KSU WebUI
- 3-tab interface (Keybox / PIF / Система) with floating capsule navigation bar, spring physics, non-blocking async jobs, and live log streaming.
- Full control over sources, active keybox status, PIF fingerprint fetch/spoof toggles, and daemon status without touching the terminal.

---

## Requirements & Installation

- **Root Manager**: FinaSU / KernelSU / KernelSU-Next / SukiSU / Magisk (rm64-v8a only)
- **Zygisk**: ZygiskNext / ReZygisk / built-in Zygisk (required for PIF [INJECT])
- **Attestation Backend**: [TEESimulator v4](https://github.com/JingMatrix/TEESimulator) (recommended) or TrickyStore OSS

### Install Steps
1. Download RequiemKeybox-v2.0.0.zip from [Releases](https://github.com/RYM-REQUIEM/Requiem_KeyBox/releases/latest).
2. Flash the ZIP in your root manager and **reboot**.
3. Open **RequiemKeybox WebUI** (or run the module Action button) to inspect status, rotate keybox, or fetch a fresh Pixel Canary PIF fingerprint.

---

## Configuration

User configs live under /data/adb/requiem_keybox/ (defaults bundled in [module/config/](module/config)):

| File | Purpose |
|---|---|
| config.prop | Check interval, boot delay, MIN_TTL_HOURS, STRONG_ONLY, TEESIM_PROFILE, PURGE_REVOKED_KEYS, PIF_AUTO_SYNC_PATCH, PIF_AUTO_UPDATE_DAYS |
| pif.prop | Active Pixel fingerprint, SECURITY_PATCH, DEVICE_INITIAL_SDK_INT, and spoof flags (spoofBuild, spoofProps, spoofVendingBuild, spoofProvider, etc.) |
| sources.conf | Enabled keybox sources (
ame\|decoder\|url_or_path\|enabled) |
| custom/ | Drop your own private .xml keyboxes here — checked with highest priority (local_pool) |

---

## Repository Structure

- eleases/ — Latest flashable ZIP and SHA256SUMS
- module/ — Complete module scripts, default configs, COUI 17 WebUI, and prebuilt ARM64 binaries (kcore, zygisk/arm64-v8a.so, classes.dex)
- update.json & changelog.md — Root manager update metadata

---

## License

Released under [GNU GPL v3.0](LICENSE). Zygisk PIF injector components adapted from KOWX712/PlayIntegrityFix (GPL-3.0).
