// Liquid Glass atmospheric backdrop & optical rim-sheen controller.
(() => {
  const canvas = document.getElementById("lg-backdrop");
  const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");

  // Pointer-driven specular sheen on Liquid Glass cards.
  const bindSheen = () => {
    const cards = document.querySelectorAll(".lg-glass");
    for (const card of cards) {
      card.addEventListener(
        "pointermove",
        (ev) => {
          const rect = card.getBoundingClientRect();
          const x = ((ev.clientX - rect.left) / Math.max(1, rect.width)) * 100;
          const y = ((ev.clientY - rect.top) / Math.max(1, rect.height)) * 100;
          card.style.setProperty("--lg-mx", x.toFixed(1) + "%");
          card.style.setProperty("--lg-my", y.toFixed(1) + "%");
        },
        { passive: true }
      );
    }
  };

  if (canvas instanceof HTMLCanvasElement) {
    const ctx = canvas.getContext("2d");
    let raf = 0;
    let t = 0;

    const isDark = () => {
      const explicit = document.documentElement.getAttribute("data-theme");
      if (explicit === "dark") return true;
      if (explicit === "light") return false;
      return matchMedia("(prefers-color-scheme: dark)").matches;
    };

    const resize = () => {
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      canvas.width = Math.max(1, Math.floor(window.innerWidth * dpr));
      canvas.height = Math.max(1, Math.floor(window.innerHeight * dpr));
    };

    const draw = () => {
      if (!ctx) return;
      const w = canvas.width;
      const h = canvas.height;
      const dark = isDark();

      ctx.clearRect(0, 0, w, h);
      ctx.fillStyle = dark ? "#07080e" : "#f4f3f8";
      ctx.fillRect(0, 0, w, h);

      const blobs = dark
        ? [
            { x: 0.18 + Math.sin(t * 0.4) * 0.05, y: 0.22 + Math.cos(t * 0.3) * 0.04, r: 0.48, c0: "rgba(110, 92, 255, 0.32)", c1: "rgba(110, 92, 255, 0)" },
            { x: 0.78 + Math.cos(t * 0.35) * 0.06, y: 0.26 + Math.sin(t * 0.45) * 0.05, r: 0.44, c0: "rgba(34, 211, 238, 0.22)", c1: "rgba(34, 211, 238, 0)" },
            { x: 0.62 + Math.sin(t * 0.28) * 0.05, y: 0.78 + Math.cos(t * 0.32) * 0.05, r: 0.46, c0: "rgba(16, 185, 129, 0.20)", c1: "rgba(16, 185, 129, 0)" },
          ]
        : [
            { x: 0.2 + Math.sin(t * 0.4) * 0.05, y: 0.18 + Math.cos(t * 0.3) * 0.04, r: 0.5, c0: "rgba(124, 108, 255, 0.22)", c1: "rgba(124, 108, 255, 0)" },
            { x: 0.8 + Math.cos(t * 0.35) * 0.06, y: 0.25 + Math.sin(t * 0.45) * 0.05, r: 0.46, c0: "rgba(56, 189, 248, 0.20)", c1: "rgba(56, 189, 248, 0)" },
            { x: 0.6 + Math.sin(t * 0.28) * 0.05, y: 0.8 + Math.cos(t * 0.32) * 0.05, r: 0.46, c0: "rgba(16, 185, 129, 0.16)", c1: "rgba(16, 185, 129, 0)" },
          ];

      const span = Math.max(w, h);
      for (const b of blobs) {
        const gx = b.x * w;
        const gy = b.y * h;
        const gr = b.r * span;
        const g = ctx.createRadialGradient(gx, gy, 0, gx, gy, gr);
        g.addColorStop(0, b.c0);
        g.addColorStop(1, b.c1);
        ctx.fillStyle = g;
        ctx.fillRect(0, 0, w, h);
      }

      // Subtle architectural grid hairlines for refractive depth.
      ctx.strokeStyle = dark ? "rgba(255, 255, 255, 0.03)" : "rgba(20, 22, 48, 0.035)";
      ctx.lineWidth = 1;
      const step = Math.max(64, Math.round(span / 16));
      ctx.beginPath();
      for (let x = step; x < w; x += step) {
        ctx.moveTo(x, 0);
        ctx.lineTo(x, h);
      }
      for (let y = step; y < h; y += step) {
        ctx.moveTo(0, y);
        ctx.lineTo(w, y);
      }
      ctx.stroke();
    };

    const tick = () => {
      t += 0.012;
      draw();
      if (!reducedMotion.matches) {
        raf = requestAnimationFrame(tick);
      }
    };

    resize();
    draw();
    if (!reducedMotion.matches) {
      raf = requestAnimationFrame(tick);
    }

    window.addEventListener("resize", () => {
      resize();
      draw();
    });
    window.addEventListener("moonkoog:theme", draw);
    reducedMotion.addEventListener("change", () => {
      cancelAnimationFrame(raf);
      draw();
      if (!reducedMotion.matches) raf = requestAnimationFrame(tick);
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", bindSheen);
  } else {
    bindSheen();
  }
})();
