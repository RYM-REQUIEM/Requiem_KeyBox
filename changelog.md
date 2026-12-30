## RequiemKeybox v2.0.0

- **Native ARM64 Engine (kcore)**: X.509/ASN.1 DER inspection, SHA-256 SPKI root classification (Google Factory / RKP CA1 / AOSP), Google CRL revocation checks, TAKR radar telemetry, multi-layer payload decoders (megatron, specter, hex_b64, 64, aw), and CLOCK_BOOTTIME background scheduler.
- **Integrated Zygisk PIF [INJECT]**: Process-private /dev/__properties__/ virtualization for com.google.android.gms.unstable, Java Build spoofing (gms.unstable & com.android.vending), safe dlclose, and live telemetry (pif_inject.state).
- **TEESimulator v4 & TrickyStore OSS**: Live UDS cryptographic verification (/keybox/inspect), hot reload (POST /rescan), automatic dead/revoked Keystore2 key purge, and PIF -> TEESimulator patchLevel sync.
- **COUI 17 WebUI**: 3-tab KSU WebUI (Keybox / PIF / Система) with floating capsule navbar, spring physics, async jobs, and live log polling.
