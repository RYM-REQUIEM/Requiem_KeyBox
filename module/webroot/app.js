(() => {
  const API = "/data/adb/modules/requiem_keybox/webroot/api.sh";
  let cbSeq = 0;
  let pollTimer = null;
  let uiBusy = false;
  let jobLabel = "";
  let jobMode = "";
  let jobStartedClient = 0;
  let wasBusy = false;
  let currentTab = "keybox";
  let logFilter = "all";
  let lastFp = "";

  function ksuExec(cmd) {
    return new Promise((resolve, reject) => {
      if (typeof ksu !== "object" || typeof ksu.exec !== "function") {
        reject(new Error("KSU WebUI bridge unavailable"));
        return;
      }
      const cb = `__rk_cb_${Date.now()}_${++cbSeq}`;
      window[cb] = (errno, stdout, stderr) => {
        delete window[cb];
        if (errno === 0) resolve(stdout || "");
        else reject(new Error(stderr || `exit ${errno}`));
      };
      ksu.exec(cmd, "{}", cb);
    });
  }

  function shQuote(s) {
    return "'" + String(s).replace(/'/g, "'\\''") + "'";
  }

  function fmtTtl(h) {
    const n = Number(h) || 0;
    if (n <= 0) return "0h";
    if (n >= 48) return `${Math.floor(n / 24)}d ${n % 24}h`;
    return `${n}h`;
  }

  function fmtTime(epoch) {
    const n = Number(epoch) || 0;
    if (n <= 0) return "";
    const d = new Date(n * 1000);
    const pad = (x) => String(x).padStart(2, "0");
    return `Обновлено ${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
  }

  function verdictClass(v) {
    if (v === "STRONG") return "pill pill-ok";
    if (v === "SOFT" || v === "CIRCUIT_OPEN") return "pill pill-warn";
    if (v === "REVOKED" || v === "EXPIRED" || v === "BROKEN" || v === "INVALID_SIG") return "pill pill-bad";
    return "pill pill-muted";
  }

  function makePill(text, cls) {
    const el = document.createElement("span");
    el.className = cls;
    el.textContent = text;
    return el;
  }

  function showBanner(kind, text, spinning = false) {
    const el = document.getElementById("statusBanner");
    const spin = document.getElementById("bannerSpin");
    const msg = document.getElementById("bannerText");
    el.className = `banner banner-${kind}`;
    spin.classList.toggle("hidden", !spinning);
    msg.textContent = text;
  }

  function setBusy(busy) {
    uiBusy = busy;
    ["btnCheck", "btnForce", "btnPifFetch", "btnPifSync", "btnSavePif"].forEach((id) => {
      const el = document.getElementById(id);
      if (el) el.disabled = busy;
    });
    document.querySelectorAll(".btn-pick").forEach((b) => {
      b.disabled = busy;
    });
  }

  const TAB_ORDER = ["keybox", "pif", "system"];

  function switchTab(tab) {
    if (!TAB_ORDER.includes(tab)) return;
    const prevIdx = TAB_ORDER.indexOf(currentTab);
    const nextIdx = TAB_ORDER.indexOf(tab);
    const changed = tab !== currentTab;
    currentTab = tab;
    const map = {
      keybox: ["tabBtnKeybox", "panelKeybox"],
      pif: ["tabBtnPif", "panelPif"],
      system: ["tabBtnSystem", "panelSystem"],
    };
    let activePanel = null;
    Object.entries(map).forEach(([k, [btnId, panelId]]) => {
      const active = k === tab;
      const btn = document.getElementById(btnId);
      const panel = document.getElementById(panelId);
      btn.classList.toggle("active", active);
      btn.setAttribute("aria-selected", active ? "true" : "false");
      panel.classList.toggle("hidden", !active);
      panel.classList.toggle("is-active", active);
      panel.hidden = !active;
      if (active) activePanel = panel;
    });
    if (activePanel) {
      const titleEl = document.getElementById("pageTitle");
      if (titleEl && activePanel.dataset.title) titleEl.textContent = activePanel.dataset.title;
      if (changed) {
        window.scrollTo({ top: 0, behavior: "instant" });
        if (window.RkCoui && typeof window.RkCoui.animateViewIn === "function") {
          window.RkCoui.animateViewIn(activePanel, nextIdx < prevIdx);
        }
      }
    }
    if (tab === "system") {
      loadLogs();
      loadTargets();
    }
  }

  window.rkSwitchTab = switchTab;

  function describeOutcome(report, finishedMode) {
    const a = report.active || {};
    const p = report.pif || {};
    if (finishedMode === "pif_fetch") {
      return ["ok", `PIF обновлён → ${p.model || "Pixel Canary"} (${p.securityPatch || "—"}), GMS перезапущен`];
    }
    const act = report.lastAction || "";
    const scanned = Array.isArray(report.candidates) ? report.candidates.length : 0;
    if (act === "rotated") return ["ok", `Ротация выполнена → ${a.source} (score ${a.score}, TTL ${fmtTtl(a.ttlHours)})`];
    if (act === "manual_switch") return ["ok", `Переключено вручную → ${a.source} (score ${a.score}, TTL ${fmtTtl(a.ttlHours)})`];
    if (act === "up_to_date") return ["ok", `Проверено источников: ${scanned} — уже установлен лучший (${a.source}, score ${a.score})`];
    if (act === "kept") return ["ok", `Текущий кейбокс здоров (${a.source}, TTL ${fmtTtl(a.ttlHours)}) — замена не требуется`];
    if (act === "kept_better") return ["ok", `Текущий кейбокс лучше найденных (${a.source}, score ${a.score}) — оставлен`];
    if (act === "no_candidate") return ["warn", "Свежих валидных кандидатов не найдено — текущий кейбокс сохранён"];
    return ["ok", "Готово"];
  }

  function setInputIfIdle(id, val) {
    const el = document.getElementById(id);
    if (el && document.activeElement !== el) {
      el.value = val ?? "";
    }
  }

  function renderPif(p, c) {
    if (!p || typeof p !== "object") return;
    document.getElementById("pifConflict").classList.toggle("hidden", Number(p.conflictOldPif) !== 1);

    const pill = document.getElementById("pifInjectPill");
    const st = p.injectStatus || "unknown";
    if (Number(p.scriptOnly) === 1 || st === "script_only") {
      pill.textContent = "SCRIPT-ONLY";
      pill.className = "pill pill-warn";
    } else if (st === "active") {
      pill.textContent = "INJECT ACTIVE ✓";
      pill.className = "pill pill-ok";
    } else if (st === "ready") {
      pill.textContent = "READY (IDLE)";
      pill.className = "pill pill-accent";
    } else if (st === "pending_reboot") {
      pill.textContent = "REBOOT NEEDED";
      pill.className = "pill pill-warn";
    } else if (st === "failed") {
      pill.textContent = "INJECT FAILED";
      pill.className = "pill pill-bad";
    } else {
      pill.textContent = st.toUpperCase();
      pill.className = "pill pill-muted";
    }

    document.getElementById("pifModel").textContent = p.model || "—";
    document.getElementById("pifPatch").textContent = p.securityPatch || "—";
    document.getElementById("pifSdk").textContent = p.initialSdk || "—";
    document.getElementById("pifTeesimPatch").textContent = p.teesimPatch || "—";

    lastFp = p.fingerprint || "";
    document.getElementById("pifFp").textContent = lastFp || "—";

    const chips = document.getElementById("pifChips");
    chips.replaceChildren();
    chips.appendChild(makePill(`gms: ${p.gms || "none"}`, p.gms === "ok" ? "pill pill-ok" : p.gms === "fail" ? "pill pill-bad" : "pill pill-subtle"));
    chips.appendChild(makePill(`vending: ${p.vending || "none"}`, p.vending === "ok" ? "pill pill-ok" : p.vending === "fail" ? "pill pill-bad" : "pill pill-subtle"));
    chips.appendChild(makePill(
      Number(p.patchAligned) === 1 ? "Patch Sync ✓" : "Patch Mismatch !",
      Number(p.patchAligned) === 1 ? "pill pill-ok" : "pill pill-warn"
    ));
    if (typeof p.patchAgeDays === "number" && p.patchAgeDays >= 0) {
      chips.appendChild(makePill(
        Number(p.patchStale) === 1 ? `Stale ${p.patchAgeDays}d !` : `Age ${p.patchAgeDays}d`,
        Number(p.patchStale) === 1 ? "pill pill-bad" : "pill pill-subtle"
      ));
    }

    // Populate Pixel Canary models dropdown if available
    const selModel = document.getElementById("selPifModel");
    if (Array.isArray(p.models) && p.models.length > 0) {
      p.models.forEach((m) => {
        if (!m || !m.product) return;
        if ([...selModel.options].some((o) => o.value === m.product)) return;
        const opt = document.createElement("option");
        opt.value = m.product;
        opt.textContent = `${m.model} (${m.product.replace(/_beta$/, "")})`;
        selModel.appendChild(opt);
      });
    }
    const pref = (c && c.pifPreferredProduct) || "";
    if ([...selModel.options].some((o) => o.value === pref)) {
      selModel.value = pref;
    }

    document.getElementById("chkSpoofBuild").checked = Number(p.spoofBuild) === 1;
    document.getElementById("chkSpoofProps").checked = Number(p.spoofProps) === 1;
    document.getElementById("chkSpoofVendingBuild").checked = Number(p.spoofVendingBuild) === 1;
    document.getElementById("chkSpoofProvider").checked = Number(p.spoofProvider) === 1;
    document.getElementById("chkSpoofSig").checked = Number(p.spoofSignature) === 1;
    document.getElementById("chkSpoofVendingSdk").checked = Number(p.spoofVendingSdk) === 1;
    document.getElementById("chkScriptOnly").checked = Number(p.scriptOnly) === 1;
    document.getElementById("chkPifDebug").checked = Number(p.debug) === 1;

    setInputIfIdle("inpFp", p.fingerprint || "");
    setInputIfIdle("inpMfr", p.manufacturer || "Google");
    setInputIfIdle("inpModel", p.model || "");
    setInputIfIdle("inpPatch", p.securityPatch || "");
    setInputIfIdle("inpSdk", p.initialSdk || "35");

    document.getElementById("valSysPatch").textContent = p.sysPatch || "—";
    document.getElementById("valTeesimOs").textContent = p.teesimOs || "—";
    document.getElementById("valPifTargets").textContent = `gms:${p.gms || "—"} / ven:${p.vending || "—"}`;
  }

  function render(data) {
    if (!data || typeof data !== "object") return;
    const a = data.active || {};
    const c = data.config || {};
    const b = data.backends || {};
    const t = data.takr || {};

    const badge = document.getElementById("badgeVerdict");
    badge.textContent = a.verdict || "UNKNOWN";
    badge.className = verdictClass(a.verdict);

    document.getElementById("valSource").textContent = a.source || "—";
    document.getElementById("valTtl").textContent = fmtTtl(a.ttlHours);
    document.getElementById("valScore").textContent = String(a.score ?? 0);
    document.getElementById("valRoot").textContent = a.root || "—";
    document.getElementById("valDevice").textContent = `DeviceID: ${a.deviceId || "—"}`;
    document.getElementById("valUpdated").textContent = fmtTime(data.updatedAt);

    const chips = document.getElementById("backendChips");
    chips.replaceChildren();
    chips.appendChild(makePill(b.teesim ? "TEESimulator v4 ✓" : "TEESimulator ✕", b.teesim ? "pill pill-ok" : "pill pill-muted"));
    if (b.teesim) {
      chips.appendChild(makePill(b.teesimUds ? "UDS Live ✓" : "UDS Offline", b.teesimUds ? "pill pill-accent" : "pill pill-warn"));
    }
    chips.appendChild(makePill(b.trickystore ? "TrickyStore ✓" : "TrickyStore ✕", b.trickystore ? "pill pill-ok" : "pill pill-muted"));
    if (a.udsVerified) chips.appendChild(makePill("Crypto Sig ✓", "pill pill-ok"));
    chips.appendChild(makePill(`CRL: ${a.crlSource || "none"}`, "pill pill-subtle"));

    const dp = document.getElementById("daemonPill");
    if (data.daemonPid > 0) {
      dp.textContent = `Daemon PID ${data.daemonPid}`;
      dp.className = "pill pill-ok";
    } else {
      dp.textContent = "Daemon stopped";
      dp.className = "pill pill-warn";
    }
    document.getElementById("valRss").textContent = data.daemonRssKb > 0 ? `${data.daemonRssKb} KB` : "—";

    const tp = document.getElementById("takrPill");
    if (t.hw > 0) {
      tp.textContent = `TAKR: ${t.hw} HW (#${t.bestId} · ${fmtTtl(t.bestTtlHours)})`;
      tp.className = "pill pill-accent";
    } else {
      tp.textContent = `TAKR: ${t.valid || 0} valid`;
      tp.className = "pill pill-subtle";
    }

    const list = document.getElementById("candList");
    list.replaceChildren();
    const cands = Array.isArray(data.candidates) ? data.candidates.slice() : [];
    if (cands.length === 0) {
      const p = document.createElement("p");
      p.className = "empty";
      p.textContent = "Нажмите «Принуд. ротация», чтобы просканировать все источники.";
      list.appendChild(p);
    } else {
      cands.sort((x, y) => (y.score || 0) - (x.score || 0)).forEach((item) => {
        const isActive = (item.sha && a.sha && item.sha === a.sha) || (!a.sha && item.source === a.source);
        const row = document.createElement("div");
        row.className = isActive ? "cand-item is-active" : "cand-item";

        const left = document.createElement("div");
        const name = document.createElement("strong");
        name.textContent = item.source;
        const meta = document.createElement("div");
        meta.className = "cand-meta";
        meta.textContent = `score ${item.score} · TTL ${fmtTtl(item.ttlHours)}${item.uds ? " · UDS ✓" : ""}`;
        left.append(name, meta);

        const right = document.createElement("div");
        right.className = "cand-right";
        if (isActive) {
          right.appendChild(makePill("ACTIVE", "pill pill-ok"));
        } else if (item.score > 0 && item.key) {
          const btn = document.createElement("button");
          btn.type = "button";
          btn.className = "btn btn-pick";
          btn.textContent = "Выбрать";
          btn.disabled = uiBusy;
          btn.addEventListener("click", () => {
            startJob(
              `start-apply ${shQuote(item.key)} ${shQuote(item.source)}`,
              `Переключение на ${item.source}…`,
              "apply"
            );
          });
          right.appendChild(btn);
        }
        right.appendChild(makePill(item.verdict, verdictClass(item.verdict)));

        row.append(left, right);
        list.appendChild(row);
      });
    }

    document.getElementById("selInterval").value = String(c.intervalSec || 86400);
    document.getElementById("selMinTtl").value = String(c.minTtlHours || 36);
    document.getElementById("selPifDays").value = String(c.pifAutoUpdateDays ?? 14);
    document.getElementById("chkStrong").checked = Number(c.strongOnly) === 1;
    document.getElementById("chkTricky").checked = Number(c.syncTrickystore) === 1;
    document.getElementById("chkPurge").checked = Number(c.purgeRevoked) === 1;
    document.getElementById("chkPifAutoSync").checked = Number(c.pifAutoSync ?? 1) === 1;

    const selProf = document.getElementById("selProfile");
    if (c.teesimProfile && [...selProf.options].some((o) => o.value === c.teesimProfile)) {
      selProf.value = c.teesimProfile;
    }

    renderPif(data.pif, c);
  }

  async function loadProfiles() {
    try {
      const raw = await ksuExec(`sh ${API} profiles`);
      const sel = document.getElementById("selProfile");
      raw.split("\n").map((l) => l.trim()).filter(Boolean).forEach((line) => {
        const [name, kb] = line.split("|");
        if (!name || [...sel.options].some((o) => o.value === name)) return;
        const opt = document.createElement("option");
        opt.value = name;
        opt.textContent = `${name} (${kb || "none"})`;
        sel.appendChild(opt);
      });
    } catch (_) {}
  }

  function renderTargets(raw) {
    const list = document.getElementById("targetList");
    if (!list) return;
    list.replaceChildren();
    const pkgs = String(raw || "").split("\n").map((s) => s.trim()).filter(Boolean);
    if (pkgs.length === 0) {
      const p = document.createElement("p");
      p.className = "empty";
      p.textContent = "target.txt пуст или TrickyStore не установлен.";
      list.appendChild(p);
      return;
    }
    pkgs.forEach((pkg) => {
      const row = document.createElement("div");
      row.className = "cand-item";
      const name = document.createElement("strong");
      name.textContent = pkg;
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "btn btn-chip";
      btn.textContent = "✕";
      btn.addEventListener("click", async () => {
        try {
          const out = await ksuExec(`sh ${API} targets-del ${shQuote(pkg)}`);
          renderTargets(out);
          showBanner("ok", `Удалён из target.txt: ${pkg}`, false);
        } catch (e) {
          showBanner("bad", `Ошибка: ${e.message || e}`, false);
        }
      });
      row.append(name, btn);
      list.appendChild(row);
    });
  }

  async function loadTargets() {
    try {
      const out = await ksuExec(`sh ${API} targets-list`);
      renderTargets(out);
    } catch (_) {}
  }

  async function loadLogs() {
    try {
      const txt = await ksuExec(`sh ${API} logs ${shQuote(logFilter)}`);
      const box = document.getElementById("logBox");
      box.textContent = txt.trim() || "(empty)";
      box.scrollTop = box.scrollHeight;
    } catch (e) {
      document.getElementById("logBox").textContent = String(e.message || e);
    }
  }

  function stopPolling() {
    if (pollTimer !== null) {
      clearTimeout(pollTimer);
      pollTimer = null;
    }
  }

  function labelForMode(mode) {
    if (mode === "force") return "Сканирование всех источников…";
    if (mode === "apply") return "Применение выбранного кейбокса…";
    if (mode === "pif_fetch") return "Загрузка свежего Pixel Canary…";
    return "Проверка текущего кейбокса…";
  }

  async function pollOnce() {
    stopPolling();
    try {
      const out = await ksuExec(`sh ${API} poll`);
      const st = JSON.parse(out);
      if (st.report && Object.keys(st.report).length > 0) {
        render(st.report);
      }
      if (currentTab === "system" || Number(st.busy) === 1) {
        await loadLogs();
      }

      if (Number(st.busy) === 1) {
        wasBusy = true;
        if (!jobMode && st.mode) jobMode = st.mode;
        setBusy(true);
        const elapsed = st.startedAt > 0 && st.now >= st.startedAt
          ? st.now - st.startedAt
          : Math.max(0, Math.floor((Date.now() - jobStartedClient) / 1000));
        const txt = jobLabel || labelForMode(st.mode);
        showBanner("busy", `${txt} (${elapsed}с)`, true);
        pollTimer = setTimeout(pollOnce, 1000);
      } else {
        setBusy(false);
        if (wasBusy && st.report) {
          const finishedMode = jobMode;
          wasBusy = false;
          jobLabel = "";
          jobMode = "";
          const [kind, text] = describeOutcome(st.report, finishedMode);
          showBanner(kind, text, false);
        }
      }
    } catch (e) {
      setBusy(false);
      wasBusy = false;
      showBanner("bad", `Ошибка связи: ${e.message || e}`, false);
    }
  }

  async function startJob(apiArgs, label, mode) {
    if (uiBusy) return;
    stopPolling();
    setBusy(true);
    wasBusy = true;
    jobLabel = label;
    jobMode = mode || "";
    jobStartedClient = Date.now();
    showBanner("busy", `${label} (0с)`, true);
    try {
      const out = await ksuExec(`sh ${API} ${apiArgs}`);
      const res = JSON.parse(out);
      if (res.error) {
        setBusy(false);
        wasBusy = false;
        showBanner("bad", `Ошибка: ${res.error}`, false);
        return;
      }
      pollTimer = setTimeout(pollOnce, 450);
    } catch (e) {
      setBusy(false);
      wasBusy = false;
      showBanner("bad", `Не удалось запустить: ${e.message || e}`, false);
    }
  }

  async function setCfg(key, val) {
    try {
      const out = await ksuExec(`sh ${API} set ${shQuote(key)} ${shQuote(val)}`);
      render(JSON.parse(out));
      showBanner("ok", `Параметр ${key} сохранён`, false);
    } catch (e) {
      showBanner("bad", `Ошибка сохранения: ${e.message || e}`, false);
    }
  }

  async function setPif(key, val) {
    try {
      const out = await ksuExec(`sh ${API} pif-set ${shQuote(key)} ${shQuote(val)}`);
      render(JSON.parse(out));
      showBanner("ok", `PIF: ${key}=${val} (GMS/Play Store перезапущены)`, false);
    } catch (e) {
      showBanner("bad", `Ошибка PIF: ${e.message || e}`, false);
    }
  }

  document.querySelectorAll("#bottom-nav .nav-item").forEach((btn) => {
    btn.addEventListener("click", () => switchTab(btn.dataset.tab));
  });

  // Tab 1: Keybox actions
  document.getElementById("btnCheck").addEventListener("click", () => startJob("start-run", "Проверка текущего кейбокса…", "manual"));
  document.getElementById("btnForce").addEventListener("click", () => startJob("start-force", "Сканирование всех источников…", "force"));

  // Tab 2: PIF actions
  document.getElementById("btnCopyFp").addEventListener("click", async () => {
    if (!lastFp) return;
    try {
      await navigator.clipboard.writeText(lastFp);
      showBanner("ok", "FINGERPRINT скопирован в буфер", false);
    } catch (_) {
      showBanner("warn", "Не удалось скопировать (ограничение WebView)", false);
    }
  });

  document.getElementById("selPifModel").addEventListener("change", (e) => setCfg("PIF_PREFERRED_PRODUCT", e.target.value));
  document.getElementById("btnPifFetch").addEventListener("click", () => {
    const prod = document.getElementById("selPifModel").value || "";
    startJob(`start-pif-fetch ${shQuote(prod)}`, "Загрузка свежего Pixel Canary…", "pif_fetch");
  });
  document.getElementById("btnPifSync").addEventListener("click", async () => {
    if (uiBusy) return;
    setBusy(true);
    showBanner("busy", "Синхронизация patchLevel с TEESimulator…", true);
    try {
      const out = await ksuExec(`sh ${API} pif-sync`);
      render(JSON.parse(out));
      showBanner("ok", "patchLevel в TEESimulator синхронизирован, GMS перезапущен", false);
    } catch (e) {
      showBanner("bad", `Ошибка синка: ${e.message || e}`, false);
    } finally {
      setBusy(false);
    }
  });

  document.getElementById("chkSpoofBuild").addEventListener("change", (e) => setPif("spoofBuild", e.target.checked ? "true" : "false"));
  document.getElementById("chkSpoofProps").addEventListener("change", (e) => setPif("spoofProps", e.target.checked ? "true" : "false"));
  document.getElementById("chkSpoofVendingBuild").addEventListener("change", (e) => setPif("spoofVendingBuild", e.target.checked ? "true" : "false"));
  document.getElementById("chkSpoofProvider").addEventListener("change", (e) => setPif("spoofProvider", e.target.checked ? "true" : "false"));
  document.getElementById("chkSpoofSig").addEventListener("change", (e) => setPif("spoofSignature", e.target.checked ? "true" : "false"));
  document.getElementById("chkSpoofVendingSdk").addEventListener("change", (e) => setPif("spoofVendingSdk", e.target.checked ? "true" : "false"));
  document.getElementById("chkScriptOnly").addEventListener("change", (e) => setPif("SCRIPT_ONLY", e.target.checked ? "1" : "0"));
  document.getElementById("chkPifDebug").addEventListener("change", (e) => setPif("DEBUG", e.target.checked ? "true" : "false"));

  document.getElementById("btnSavePif").addEventListener("click", async () => {
    if (uiBusy) return;
    const fp = document.getElementById("inpFp").value.trim();
    const mfr = document.getElementById("inpMfr").value.trim();
    const mod = document.getElementById("inpModel").value.trim();
    const pat = document.getElementById("inpPatch").value.trim();
    const sdk = document.getElementById("inpSdk").value.trim();
    if (!fp) {
      showBanner("bad", "Поле FINGERPRINT не может быть пустым", false);
      return;
    }
    setBusy(true);
    showBanner("busy", "Сохранение pif.prop…", true);
    try {
      const out = await ksuExec(`sh ${API} pif-profile ${shQuote(fp)} ${shQuote(mfr)} ${shQuote(mod)} ${shQuote(pat)} ${shQuote(sdk)}`);
      render(JSON.parse(out));
      showBanner("ok", "Профиль pif.prop сохранён, GMS/Play Store перезапущены", false);
    } catch (e) {
      showBanner("bad", `Ошибка сохранения pif.prop: ${e.message || e}`, false);
    } finally {
      setBusy(false);
    }
  });

  // Tab 3: System settings & logs
  document.getElementById("selInterval").addEventListener("change", (e) => setCfg("CHECK_INTERVAL_SEC", e.target.value));
  document.getElementById("selMinTtl").addEventListener("change", (e) => setCfg("MIN_TTL_HOURS", e.target.value));
  document.getElementById("selPifDays").addEventListener("change", (e) => setCfg("PIF_AUTO_UPDATE_DAYS", e.target.value));
  document.getElementById("selProfile").addEventListener("change", (e) => setCfg("TEESIM_PROFILE", e.target.value));
  document.getElementById("chkStrong").addEventListener("change", (e) => setCfg("STRONG_ONLY", e.target.checked ? "1" : "0"));
  document.getElementById("chkTricky").addEventListener("change", (e) => setCfg("SYNC_TRICKYSTORE", e.target.checked ? "1" : "0"));
  document.getElementById("chkPurge").addEventListener("change", (e) => setCfg("PURGE_REVOKED_KEYS", e.target.checked ? "1" : "0"));
  document.getElementById("chkPifAutoSync").addEventListener("change", (e) => setCfg("PIF_AUTO_SYNC_PATCH", e.target.checked ? "1" : "0"));

  document.getElementById("btnSyncTargets").addEventListener("click", async () => {
    try {
      const out = await ksuExec(`sh ${API} targets-sync`);
      renderTargets(out);
      showBanner("ok", "Базовые пакеты GMS/GSF/Vending синхронизированы в target.txt", false);
    } catch (e) {
      showBanner("bad", `Ошибка синка target.txt: ${e.message || e}`, false);
    }
  });
  document.getElementById("btnResetHealth").addEventListener("click", async () => {
    try {
      const out = await ksuExec(`sh ${API} reset-health`);
      render(JSON.parse(out));
      showBanner("ok", "Circuit-breaker источников сброшен", false);
    } catch (e) {
      showBanner("bad", `Ошибка сброса: ${e.message || e}`, false);
    }
  });
  document.getElementById("btnAddTarget").addEventListener("click", async () => {
    const inp = document.getElementById("inpTargetPkg");
    const pkg = (inp && inp.value || "").trim();
    if (!pkg) return;
    try {
      const out = await ksuExec(`sh ${API} targets-add ${shQuote(pkg)}`);
      inp.value = "";
      renderTargets(out);
      showBanner("ok", `Добавлен в target.txt: ${pkg}`, false);
    } catch (e) {
      showBanner("bad", `Ошибка добавления: ${e.message || e}`, false);
    }
  });

  document.getElementById("selLogFilter").addEventListener("change", (e) => {
    logFilter = e.target.value || "all";
    loadLogs();
  });
  document.getElementById("btnLogs").addEventListener("click", loadLogs);
  document.getElementById("btnClearLogs").addEventListener("click", async () => {
    try {
      const txt = await ksuExec(`sh ${API} clear-logs`);
      document.getElementById("logBox").textContent = txt.trim() || "(empty)";
      showBanner("ok", "Журнал rk.log очищен", false);
    } catch (e) {
      showBanner("bad", `Ошибка очистки: ${e.message || e}`, false);
    }
  });

  loadProfiles().then(() => pollOnce());
})();
