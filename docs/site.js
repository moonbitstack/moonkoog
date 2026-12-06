// Shared UI behaviors: Liquid Glass theme switch, scroll state, mobile nav, copy, specimens, API filter.
(() => {
  const THEME_KEY = "moonkoog-theme";
  const root = document.documentElement;

  const applyTheme = (mode) => {
    if (mode === "light" || mode === "dark") {
      root.setAttribute("data-theme", mode);
    } else {
      root.removeAttribute("data-theme");
    }
    const buttons = document.querySelectorAll("[data-theme-opt]");
    for (const btn of buttons) {
      btn.setAttribute("aria-pressed", String(btn.dataset.themeOpt === mode));
    }
    window.dispatchEvent(new CustomEvent("moonkoog:theme", { detail: { mode } }));
  };

  const savedTheme = (() => {
    try {
      return sessionStorage.getItem(THEME_KEY) || "system";
    } catch {
      return "system";
    }
  })();
  applyTheme(savedTheme);

  const init = () => {
    // Theme segmented control
    const themeBtns = document.querySelectorAll("[data-theme-opt]");
    for (const btn of themeBtns) {
      btn.addEventListener("click", () => {
        const mode = btn.dataset.themeOpt || "system";
        try {
          sessionStorage.setItem(THEME_KEY, mode);
        } catch {}
        applyTheme(mode);
      });
    }

    // Hide scrollbar thumb when at top
    const onScroll = () => {
      root.classList.toggle("at-top", window.scrollY <= 4);
    };
    onScroll();
    window.addEventListener("scroll", onScroll, { passive: true });

    // Mobile nav toggle
    const navBtn = document.querySelector("[data-nav-toggle]");
    const topNav = document.querySelector(".top-nav");
    if (navBtn && topNav) {
      navBtn.addEventListener("click", () => {
        const open = topNav.classList.toggle("open");
        navBtn.setAttribute("aria-expanded", String(open));
      });
    }

    // Copy buttons
    for (const btn of document.querySelectorAll("[data-copy]")) {
      btn.addEventListener("click", async () => {
        const target = btn.dataset.copy;
        const el = target === "install" ? btn.closest(".install-pill")?.querySelector("code") : document.getElementById(target);
        const text = el ? el.textContent.trim() : btn.dataset.copyText || "";
        if (!text) return;
        try {
          await navigator.clipboard.writeText(text);
          const prev = btn.textContent;
          btn.textContent = "copied";
          setTimeout(() => { btn.textContent = prev; }, 1400);
        } catch {}
      });
    }

    // Code specimen tabs on index.html
    const specBtns = document.querySelectorAll("[data-specimen]");
    const specPanels = document.querySelectorAll("[data-specimen-panel]");
    if (specBtns.length && specPanels.length) {
      for (const btn of specBtns) {
        btn.addEventListener("click", () => {
          const key = btn.dataset.specimen;
          for (const b of specBtns) {
            b.setAttribute("aria-pressed", String(b.dataset.specimen === key));
          }
          for (const p of specPanels) {
            p.hidden = p.dataset.specimenPanel !== key;
          }
        });
      }
    }

    // API live filter
    const apiSearch = document.getElementById("api-search");
    const apiCount = document.getElementById("api-filter-count");
    if (apiSearch) {
      const items = [...document.querySelectorAll(".pkg .item")];
      const pkgs = [...document.querySelectorAll(".pkg")];
      const filter = () => {
        const q = apiSearch.value.trim().toLowerCase();
        let shown = 0;
        for (const item of items) {
          const text = item.textContent.toLowerCase();
          const match = !q || text.includes(q);
          item.hidden = !match;
          if (match) shown++;
        }
        for (const pkg of pkgs) {
          const visible = pkg.querySelectorAll(".item:not([hidden])").length > 0;
          pkg.hidden = !visible;
        }
        if (apiCount) {
          apiCount.textContent = q ? `${shown} matching` : `${items.length} items`;
        }
      };
      apiSearch.addEventListener("input", filter);
    }
  };

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
