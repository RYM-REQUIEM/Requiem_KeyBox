((global) => {
  "use strict";

  const TWO_PI = Math.PI * 2;
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");

  const ASPECT_THRESHOLD = 2.0;
  const DEFORM_MAX_SCALE = 1.18;
  const K1 = 350000;
  const K2 = 15;
  const K_MIN_AREA = 38416;
  const K_MIN_SCALE = 1.03;
  const MAX_STRETCH_DIST = 26;
  const RUBBER_CURVE_RATIO = 0.05;
  const MAX_DEFORM_DIST = 150;
  const DEFORM_CURVE_RATIO = 0.55;
  const HAND_UP_RESPONSE = 0.42;
  const HAND_UP_BOUNCE = 0.62;
  const HAND_UP_LARGE_RESPONSE = 0.45;
  const HAND_UP_SMALL_AREA = 56 * 56;
  const HAND_UP_LARGE_AREA = 100 * 100;

  const touchSelector = "#bottom-nav, .btn";
  const spotSelector = "#bottom-nav, .btn";

  function createSpring(response, bounce, eps) {
    return {
      val: 0,
      vel: 0,
      target: 0,
      omega: TWO_PI / response,
      zeta: Math.max(0.01, Math.min(1.0, 1.0 - bounce)),
      eps,
      configure(r, b) {
        this.omega = TWO_PI / r;
        this.zeta = Math.max(0.01, Math.min(1.0, 1.0 - b));
      },
      snap(v) {
        this.val = this.target = v;
        this.vel = 0;
      },
      settled() {
        return Math.abs(this.val - this.target) < this.eps && Math.abs(this.vel) < this.eps * 62.5;
      },
      step(dt) {
        if (dt <= 0) return;
        const d0 = this.val - this.target;
        const v0 = this.vel;
        if (this.zeta >= 1.0) {
          const b = v0 + this.omega * d0;
          const e = Math.exp(-this.omega * dt);
          this.val = this.target + (d0 + b * dt) * e;
          this.vel = (b - this.omega * (d0 + b * dt)) * e;
        } else {
          const wd = this.omega * Math.sqrt(1.0 - this.zeta * this.zeta);
          const b2 = (v0 + this.zeta * this.omega * d0) / wd;
          const e2 = Math.exp(-this.zeta * this.omega * dt);
          const c = Math.cos(wd * dt);
          const s = Math.sin(wd * dt);
          this.val = this.target + e2 * (d0 * c + b2 * s);
          this.vel = e2 * ((b2 * wd - this.zeta * this.omega * d0) * c - (d0 * wd + this.zeta * this.omega * b2) * s);
        }
        if (this.settled()) this.snap(this.target);
      },
    };
  }

  function rubberBand(offset, ratio, maxDist) {
    if (maxDist <= 0) return 0;
    const abs = Math.abs(offset);
    return (1 - 1 / (ratio * abs / maxDist + 1)) * maxDist * Math.sign(offset);
  }

  function deformMaxScale(w, h) {
    const area = w * h;
    const longSide = Math.max(w, h);
    const shortSide = Math.min(w, h);
    if (area <= K_MIN_AREA || shortSide <= 0) return DEFORM_MAX_SCALE;
    const decay = Math.min((K1 / 1000000) * Math.log(area / K_MIN_AREA) + (K2 / 1000) * (longSide / shortSide - 1), 1.0);
    return Math.max((DEFORM_MAX_SCALE - K_MIN_SCALE) * (1.0 - decay) + K_MIN_SCALE, K_MIN_SCALE);
  }

  function dirScale(dist, maxDist, maxScale, alongX) {
    if (dist <= 0 || maxDist <= 0) return [1, 1];
    const stretch = (rubberBand(dist, DEFORM_CURVE_RATIO, maxDist) / maxDist) * (maxScale - 1) + 1;
    const squeeze = stretch > 0 ? 1 / stretch : 1;
    return alongX ? [stretch, squeeze] : [squeeze, stretch];
  }

  function deformScale(dx, dy, maxDist, maxScale) {
    const ax = Math.abs(dx);
    const ay = Math.abs(dy);
    const total = ax + ay;
    if (total <= 0) return [1, 1];
    if (ay <= 0) return dirScale(ax, maxDist, maxScale, true);
    if (ax <= 0) return dirScale(ay, maxDist, maxScale, false);
    const hx = dirScale(ax, maxDist, maxScale, true);
    const vy = dirScale(ay, maxDist, maxScale, false);
    const wx = ax / total;
    const wy = ay / total;
    return [
      Math.exp(Math.log(hx[0]) * wx + Math.log(vy[0]) * wy),
      Math.exp(Math.log(hx[1]) * wx + Math.log(vy[1]) * wy),
    ];
  }

  function pressTargetScale(w, h) {
    const area = Math.max(1, w * h);
    if (area < 3600) return 0.92;
    if (area < 18000) return 0.95;
    if (area < 45000) return 0.968;
    return 0.98;
  }

  function pressSpec(w, h, pressed) {
    const aspect = Math.max(w, h) / Math.max(1, Math.min(w, h));
    const candy = aspect > ASPECT_THRESHOLD;
    if (candy && pressed) return { response: 0.30, bounce: 0.0 };
    if (candy) return { response: 0.50, bounce: 0.50 };
    if (pressed) return { response: 0.25, bounce: 0.0 };
    return { response: 0.50, bounce: 0.60 };
  }

  function handUpSpec(w, h) {
    const t = Math.max(0, Math.min(1, (w * h - HAND_UP_SMALL_AREA) / (HAND_UP_LARGE_AREA - HAND_UP_SMALL_AREA)));
    return {
      response: HAND_UP_RESPONSE + (HAND_UP_LARGE_RESPONSE - HAND_UP_RESPONSE) * t,
      bounce: HAND_UP_BOUNCE,
    };
  }

  const motionMap = new WeakMap();
  let activeMotion = null;
  let activeSpot = null;
  let activeRow = null;

  function getMotion(el) {
    let st = motionMap.get(el);
    if (!st) {
      st = {
        el,
        scale: createSpring(0.25, 0, 0.0005),
        tx: createSpring(0.15, 0.15, 0.25),
        ty: createSpring(0.15, 0.15, 0.25),
        dx: createSpring(0.15, 0.15, 0.0005),
        dy: createSpring(0.15, 0.15, 0.0005),
        raf: 0,
        lastTime: 0,
        w: 0,
        h: 0,
        startX: 0,
        startY: 0,
        travelX: 0,
        nav: false,
        down: false,
      };
      st.scale.snap(1);
      st.dx.snap(1);
      st.dy.snap(1);
      motionMap.set(el, st);
    }
    return st;
  }

  function clearMotionProps(el) {
    el.style.removeProperty("--coui-press-scale");
    el.style.removeProperty("--coui-pull-x");
    el.style.removeProperty("--coui-pull-y");
    el.style.removeProperty("--coui-deform-x");
    el.style.removeProperty("--coui-deform-y");
  }

  function runMotion(st) {
    if (st.raf) return;
    st.lastTime = performance.now();
    function step(now) {
      if (!st.el.isConnected || reduceMotion.matches) {
        motionMap.delete(st.el);
        clearMotionProps(st.el);
        st.raf = 0;
        return;
      }
      const dt = Math.min(0.032, Math.max(0.001, (now - st.lastTime) / 1000));
      st.lastTime = now;
      st.scale.step(dt);
      st.tx.step(dt);
      st.ty.step(dt);
      st.dx.step(dt);
      st.dy.step(dt);

      st.el.style.setProperty("--coui-press-scale", st.scale.val.toFixed(4));
      st.el.style.setProperty("--coui-pull-x", `${st.tx.val.toFixed(2)}px`);
      st.el.style.setProperty("--coui-pull-y", `${st.ty.val.toFixed(2)}px`);
      st.el.style.setProperty("--coui-deform-x", st.dx.val.toFixed(4));
      st.el.style.setProperty("--coui-deform-y", st.dy.val.toFixed(4));

      const done = st.scale.settled() && st.tx.settled() && st.ty.settled() && st.dx.settled() && st.dy.settled();
      if (done && !st.down && st.scale.target === 1) {
        clearMotionProps(st.el);
        st.raf = 0;
        return;
      }
      st.raf = requestAnimationFrame(step);
    }
    st.raf = requestAnimationFrame(step);
  }

  function startMotion(el, x, y) {
    if (!el || reduceMotion.matches) return null;
    const rect = el.getBoundingClientRect();
    if (!rect.width || !rect.height) return null;
    const st = getMotion(el);
    st.nav = el.id === "bottom-nav";
    st.w = st.nav ? el.offsetWidth : rect.width;
    st.h = st.nav ? el.offsetHeight : rect.height;
    if (st.nav) st.travelX = Math.min(34, Math.max(0, (window.innerWidth - st.w) / 2 - 16));
    st.startX = x;
    st.startY = y;
    st.down = true;
    const ps = pressSpec(rect.width, rect.height, true);
    st.scale.configure(ps.response, ps.bounce);
    st.scale.target = st.nav ? 0.975 : pressTargetScale(st.w, st.h);
    st.tx.configure(0.15, 0.15);
    st.ty.configure(0.15, 0.15);
    st.dx.configure(0.15, 0.15);
    st.dy.configure(0.15, 0.15);
    runMotion(st);
    return st;
  }

  function moveMotion(st, x, y) {
    if (!st || !st.down) return;
    let dx = x - st.startX;
    let dy = y - st.startY;
    if (Math.hypot(dx, dy) < 4) dx = dy = 0;
    st.tx.target = st.nav ? rubberBand(dx, 0.24, st.travelX) : rubberBand(dx, RUBBER_CURVE_RATIO, MAX_STRETCH_DIST);
    st.ty.target = st.nav ? rubberBand(dy, 0.30, dy > 0 ? 10 : 30) : rubberBand(dy, RUBBER_CURVE_RATIO, MAX_STRETCH_DIST);
    const ds = deformScale(dx, dy, st.nav ? 92 : MAX_DEFORM_DIST, deformMaxScale(st.w, st.h));
    st.dx.target = ds[0];
    st.dy.target = ds[1];
    runMotion(st);
  }

  function endMotion(st) {
    if (!st) return;
    st.down = false;
    const ps = pressSpec(st.w, st.h, false);
    st.scale.configure(ps.response, ps.bounce);
    st.scale.target = 1;
    const hs = handUpSpec(st.w, st.h);
    st.tx.configure(hs.response, hs.bounce);
    st.ty.configure(hs.response, hs.bounce);
    st.dx.configure(hs.response, hs.bounce);
    st.dy.configure(hs.response, hs.bounce);
    st.tx.target = 0;
    st.ty.target = 0;
    st.dx.target = 1;
    st.dy.target = 1;
    runMotion(st);
  }

  function startSpot(el, x, y) {
    if (!el || reduceMotion.matches) return;
    const rect = el.getBoundingClientRect();
    if (!rect.width || !rect.height) return;
    if (activeSpot) {
      cancelAnimationFrame(activeSpot.raf);
      activeSpot.el.style.removeProperty("--coui-spot-alpha");
    }
    const glow = createSpring(0.15, 0.0, 0.0005);
    const fx = createSpring(0.35, 0.15, 0.25);
    const fy = createSpring(0.35, 0.15, 0.25);
    fx.snap(x - rect.left);
    fy.snap(y - rect.top);
    glow.target = 1;
    const spot = { el, rect, glow, fx, fy, lastTime: performance.now(), raf: 0 };
    function tick(now) {
      const dt = Math.min(0.032, Math.max(0.001, (now - spot.lastTime) / 1000));
      spot.lastTime = now;
      spot.glow.step(dt);
      spot.fx.step(dt);
      spot.fy.step(dt);
      el.style.setProperty("--coui-spot-x", `${spot.fx.val.toFixed(1)}px`);
      el.style.setProperty("--coui-spot-y", `${spot.fy.val.toFixed(1)}px`);
      el.style.setProperty("--coui-spot-alpha", spot.glow.val.toFixed(3));
      if (spot.glow.settled() && spot.fx.settled() && spot.fy.settled() && spot.glow.target === 0) {
        el.style.removeProperty("--coui-spot-alpha");
        if (activeSpot === spot) activeSpot = null;
        return;
      }
      spot.raf = requestAnimationFrame(tick);
    }
    spot.raf = requestAnimationFrame(tick);
    activeSpot = spot;
  }

  function setRowDividers(row, on) {
    if (!row) return;
    const prev = row.previousElementSibling;
    const next = row.nextElementSibling;
    if (prev && prev.classList.contains("row-divider")) prev.classList.toggle("coui-divider-faded", on);
    if (next && next.classList.contains("row-divider")) next.classList.toggle("coui-divider-faded", on);
  }

  let navScrub = null;

  function pickNavItemAt(nav, x) {
    const items = [...nav.querySelectorAll(".nav-item")];
    let best = null;
    let bestDist = Infinity;
    for (const item of items) {
      const r = item.getBoundingClientRect();
      const d = Math.abs(x - (r.left + r.width / 2));
      if (d < bestDist) {
        bestDist = d;
        best = item;
      }
    }
    return best;
  }

  document.addEventListener("pointerdown", (e) => {
    if (e.button !== 0 || e.isPrimary === false) return;
    const t = e.target;
    if (!t || !t.closest) return;
    if (t.closest("[disabled], [aria-disabled='true']")) return;

    const spot = t.closest(spotSelector);
    if (spot) startSpot(spot, e.clientX, e.clientY);

    const row = t.closest(".list-card .setting-row");
    if (row) {
      activeRow = row;
      setRowDividers(row, true);
    }

    const nav = t.closest("#bottom-nav");
    if (nav) {
      const hitItem = t.closest(".nav-item");
      navScrub = { nav, startX: e.clientX, moved: false, preview: hitItem };
      activeMotion = startMotion(nav, e.clientX, e.clientY);
      return;
    }

    const hit = t.closest(touchSelector);
    if (hit) activeMotion = startMotion(hit, e.clientX, e.clientY);
  }, { passive: true, capture: true });

  document.addEventListener("pointermove", (e) => {
    if (e.isPrimary === false) return;
    if (activeSpot && activeSpot.glow.target) {
      activeSpot.fx.target = e.clientX - activeSpot.rect.left;
      activeSpot.fy.target = e.clientY - activeSpot.rect.top;
    }
    if (activeMotion) moveMotion(activeMotion, e.clientX, e.clientY);
    if (navScrub) {
      if (!navScrub.moved && Math.abs(e.clientX - navScrub.startX) > 10) {
        navScrub.moved = true;
        navScrub.nav.classList.add("nav-scrubbing");
      }
      if (navScrub.moved) {
        const next = pickNavItemAt(navScrub.nav, e.clientX);
        if (next !== navScrub.preview) {
          if (navScrub.preview) navScrub.preview.classList.remove("nav-preview");
          navScrub.preview = next;
          if (next) next.classList.add("nav-preview");
        }
      }
    }
  }, { passive: true, capture: true });

  function releaseAll(commitNav) {
    if (activeSpot) {
      activeSpot.glow.configure(0.40, 0.0);
      activeSpot.glow.target = 0;
    }
    if (activeRow) {
      setRowDividers(activeRow, false);
      activeRow = null;
    }
    if (navScrub) {
      const { nav, moved, preview } = navScrub;
      navScrub = null;
      nav.classList.remove("nav-scrubbing");
      nav.querySelectorAll(".nav-preview").forEach((el) => el.classList.remove("nav-preview"));
      if (commitNav && moved && preview && typeof global.rkSwitchTab === "function") {
        global.rkSwitchTab(preview.dataset.tab);
      }
    }
    if (activeMotion) {
      endMotion(activeMotion);
      activeMotion = null;
    }
  }

  document.addEventListener("pointerup", () => releaseAll(true), true);
  document.addEventListener("pointercancel", () => releaseAll(false), true);
  document.addEventListener("visibilitychange", () => { if (document.hidden) releaseAll(false); });
  window.addEventListener("blur", () => releaseAll(false));

  let viewAnims = [];
  function animateViewIn(panel, reverse) {
    if (!panel || reduceMotion.matches) return;
    for (const a of viewAnims) a.cancel();
    viewAnims = [];
    const from = `${reverse ? -24 : 24}px 0`;
    const targets = [...panel.children].filter((el) => !el.classList.contains("hidden"));
    viewAnims = targets.map((el) =>
      el.animate(
        [{ translate: from, opacity: 0.45 }, { translate: "0 0", opacity: 1 }],
        { duration: 250, easing: "cubic-bezier(.2, .84, .2, 1)" }
      )
    );
  }

  global.RkCoui = { animateViewIn };
})(window);
