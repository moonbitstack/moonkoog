// Neovis-inspired interactive physics graph canvas for moonkoog.
(() => {
  const CATEGORY_COLORS = {
    agent: { light: "#5a4bf0", dark: "#8f84ff", label: "agent" },
    model: { light: "#0284c7", dark: "#38bdf8", label: "model" },
    tools: { light: "#0ca678", dark: "#2dd4a8", label: "tools" },
    middleware: { light: "#d97706", dark: "#fbbf24", label: "middleware" },
    state: { light: "#db2777", dark: "#f472b6", label: "state" },
    protocol: { light: "#0d9488", dark: "#22d3ee", label: "protocol" },
  };

  function isDark() {
    const explicit = document.documentElement.getAttribute("data-theme");
    if (explicit === "dark") return true;
    if (explicit === "light") return false;
    return matchMedia("(prefers-color-scheme: dark)").matches;
  }

  class MoonkoogGraph {
    constructor(canvas, options = {}) {
      this.canvas = canvas;
      this.ctx = canvas.getContext("2d");
      this.onSelect = options.onSelect || (() => {});
      this.physics = options.physics !== false;
      this.nodes = [];
      this.edges = [];
      this.nodeMap = new Map();
      this.activeNodeId = null;
      this.doneNodes = new Set();
      this.badNodes = new Set();
      this.selectedId = null;
      this.hoverId = null;
      this.packets = [];
      this.zoom = 1;
      this.panX = 0;
      this.panY = 0;
      this.dragNode = null;
      this.panning = false;
      this.lastPtr = { x: 0, y: 0 };
      this.raf = 0;
      this.width = 600;
      this.height = 400;
      this.reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");

      this._bindEvents();
      this.resize();
      this._loop();
    }

    setData(nodes, edges) {
      this.nodes = nodes.map((n, i) => ({
        ...n,
        x: n.anchorX ?? Math.cos((i / Math.max(1, nodes.length)) * Math.PI * 2) * 140,
        y: n.anchorY ?? Math.sin((i / Math.max(1, nodes.length)) * Math.PI * 2) * 100,
        vx: 0,
        vy: 0,
        r: n.r || 26,
        pinned: Boolean(n.pinned),
      }));
      this.nodeMap = new Map(this.nodes.map((n) => [n.id, n]));
      this.edges = edges.map((e) => ({ ...e }));
      this.packets = [];
      this.activeNodeId = null;
      this.doneNodes.clear();
      this.badNodes.clear();
      if (!this.selectedId || !this.nodeMap.has(this.selectedId)) {
        this.selectedId = this.nodes[0]?.id || null;
      }
      this.fit();
      if (this.selectedId) {
        this.onSelect(this.nodeMap.get(this.selectedId));
      }
    }

    setActive(id) {
      this.activeNodeId = id;
    }

    markDone(id) {
      this.doneNodes.add(id);
    }

    markBad(id) {
      this.badNodes.add(id);
    }

    clearRunState() {
      this.activeNodeId = null;
      this.doneNodes.clear();
      this.badNodes.clear();
      this.packets = [];
    }

    pulseEdge(from, to) {
      if (this.reducedMotion.matches) return;
      this.packets.push({ from, to, t: 0 });
    }

    setPhysics(enabled) {
      this.physics = enabled;
    }

    zoomBy(factor) {
      this.zoom = Math.max(0.45, Math.min(2.4, this.zoom * factor));
    }

    fit() {
      if (!this.nodes.length) return;
      let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
      for (const n of this.nodes) {
        minX = Math.min(minX, n.x - n.r - 36);
        maxX = Math.max(maxX, n.x + n.r + 36);
        minY = Math.min(minY, n.y - n.r - 32);
        maxY = Math.max(maxY, n.y + n.r + 38);
      }
      const spanX = Math.max(120, maxX - minX);
      const spanY = Math.max(120, maxY - minY);
      const padW = Math.max(200, this.width - 48);
      const padH = Math.max(140, this.height - 165);
      this.zoom = Math.max(0.5, Math.min(1.18, Math.min(padW / spanX, padH / spanY)));
      const cx = (minX + maxX) / 2;
      const cy = (minY + maxY) / 2;
      this.panX = this.width / 2 - cx * this.zoom;
      this.panY = (this.height - 32) / 2 - cy * this.zoom;
    }

    resize() {
      const rect = this.canvas.parentElement.getBoundingClientRect();
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      this.width = Math.max(280, Math.floor(rect.width));
      this.height = Math.max(260, Math.floor(rect.height));
      this.canvas.width = Math.floor(this.width * dpr);
      this.canvas.height = Math.floor(this.height * dpr);
      this.ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    }

    _toWorld(sx, sy) {
      return {
        x: (sx - this.panX) / this.zoom,
        y: (sy - this.panY) / this.zoom,
      };
    }

    _hitNode(wx, wy) {
      for (let i = this.nodes.length - 1; i >= 0; i--) {
        const n = this.nodes[i];
        const dx = wx - n.x;
        const dy = wy - n.y;
        if (dx * dx + dy * dy <= (n.r + 8) * (n.r + 8)) return n;
      }
      return null;
    }

    _bindEvents() {
      const pos = (ev) => {
        const r = this.canvas.getBoundingClientRect();
        return { x: ev.clientX - r.left, y: ev.clientY - r.top };
      };

      this.canvas.addEventListener("pointerdown", (ev) => {
        const p = pos(ev);
        const w = this._toWorld(p.x, p.y);
        const hit = this._hitNode(w.x, w.y);
        this.lastPtr = p;
        this.canvas.setPointerCapture(ev.pointerId);
        if (hit) {
          this.dragNode = hit;
          hit.pinned = true;
          this.selectedId = hit.id;
          this.onSelect(hit);
        } else {
          this.panning = true;
        }
      });

      this.canvas.addEventListener("pointermove", (ev) => {
        const p = pos(ev);
        if (this.dragNode) {
          const w = this._toWorld(p.x, p.y);
          this.dragNode.x = w.x;
          this.dragNode.y = w.y;
          this.dragNode.vx = 0;
          this.dragNode.vy = 0;
        } else if (this.panning) {
          this.panX += p.x - this.lastPtr.x;
          this.panY += p.y - this.lastPtr.y;
        } else {
          const w = this._toWorld(p.x, p.y);
          const hit = this._hitNode(w.x, w.y);
          this.hoverId = hit ? hit.id : null;
          this.canvas.style.cursor = hit ? "pointer" : "grab";
        }
        this.lastPtr = p;
      });

      const endPtr = () => {
        this.dragNode = null;
        this.panning = false;
      };
      this.canvas.addEventListener("pointerup", endPtr);
      this.canvas.addEventListener("pointercancel", endPtr);

      this.canvas.addEventListener("dblclick", (ev) => {
        const p = pos(ev);
        const w = this._toWorld(p.x, p.y);
        const hit = this._hitNode(w.x, w.y);
        if (hit) {
          hit.pinned = false;
        } else {
          this.fit();
        }
      });

      this.canvas.addEventListener(
        "wheel",
        (ev) => {
          ev.preventDefault();
          const p = pos(ev);
          const before = this._toWorld(p.x, p.y);
          const factor = ev.deltaY < 0 ? 1.09 : 0.92;
          this.zoomBy(factor);
          this.panX = p.x - before.x * this.zoom;
          this.panY = p.y - before.y * this.zoom;
        },
        { passive: false }
      );

      window.addEventListener("resize", () => {
        this.resize();
      });
    }

    _stepPhysics() {
      if (!this.physics || this.reducedMotion.matches) return;
      const nodes = this.nodes;
      // Repulsion
      for (let i = 0; i < nodes.length; i++) {
        for (let j = i + 1; j < nodes.length; j++) {
          const a = nodes[i], b = nodes[j];
          const dx = b.x - a.x;
          const dy = b.y - a.y;
          const dist2 = Math.max(400, dx * dx + dy * dy);
          const dist = Math.sqrt(dist2);
          const force = 2600 / dist2;
          const fx = (dx / dist) * force;
          const fy = (dy / dist) * force;
          if (!a.pinned && a !== this.dragNode) { a.vx -= fx; a.vy -= fy; }
          if (!b.pinned && b !== this.dragNode) { b.vx += fx; b.vy += fy; }
        }
      }
      // Springs along edges
      for (const e of this.edges) {
        const a = this.nodeMap.get(e.from);
        const b = this.nodeMap.get(e.to);
        if (!a || !b) continue;
        const dx = b.x - a.x;
        const dy = b.y - a.y;
        const dist = Math.max(1, Math.sqrt(dx * dx + dy * dy));
        const target = e.len || 125;
        const f = (dist - target) * 0.018;
        const fx = (dx / dist) * f;
        const fy = (dy / dist) * f;
        if (!a.pinned && a !== this.dragNode) { a.vx += fx; a.vy += fy; }
        if (!b.pinned && b !== this.dragNode) { b.vx -= fx; b.vy -= fy; }
      }
      // Gentle pull toward structured anchor
      for (const n of nodes) {
        if (n.pinned || n === this.dragNode) continue;
        if (n.anchorX !== undefined && n.anchorY !== undefined) {
          n.vx += (n.anchorX - n.x) * 0.016;
          n.vy += (n.anchorY - n.y) * 0.016;
        }
        n.vx *= 0.84;
        n.vy *= 0.84;
        n.x += n.vx;
        n.y += n.vy;
      }
    }

    _neighbors(id) {
      const set = new Set([id]);
      for (const e of this.edges) {
        if (e.from === id) set.add(e.to);
        if (e.to === id) set.add(e.from);
      }
      return set;
    }

    _draw() {
      const ctx = this.ctx;
      const dark = isDark();
      ctx.clearRect(0, 0, this.width, this.height);

      ctx.save();
      ctx.translate(this.panX, this.panY);
      ctx.scale(this.zoom, this.zoom);

      const focusId = this.hoverId;
      const focusSet = focusId ? this._neighbors(focusId) : null;

      // Edges
      for (const e of this.edges) {
        const a = this.nodeMap.get(e.from);
        const b = this.nodeMap.get(e.to);
        if (!a || !b) continue;

        const highlighted =
          !focusSet || (e.from === focusId || e.to === focusId);
        const activeEdge =
          this.activeNodeId && (e.from === this.activeNodeId || e.to === this.activeNodeId);

        const dx = b.x - a.x;
        const dy = b.y - a.y;
        const dist = Math.max(1, Math.hypot(dx, dy));
        const nx = -dy / dist;
        const ny = dx / dist;
        const curve = e.curve || 18;
        const cx = (a.x + b.x) / 2 + nx * curve;
        const cy = (a.y + b.y) / 2 + ny * curve;

        // End point clipped at target radius
        const tEnd = 1 - (b.r + 6) / dist;
        const qx = (1 - tEnd) * (1 - tEnd) * a.x + 2 * (1 - tEnd) * tEnd * cx + tEnd * tEnd * b.x;
        const qy = (1 - tEnd) * (1 - tEnd) * a.y + 2 * (1 - tEnd) * tEnd * cy + tEnd * tEnd * b.y;
        const tx = 2 * (1 - tEnd) * (cx - a.x) + 2 * tEnd * (b.x - cx);
        const ty = 2 * (1 - tEnd) * (cy - a.y) + 2 * tEnd * (b.y - cy);
        const ang = Math.atan2(ty, tx);

        ctx.save();
        ctx.globalAlpha = highlighted ? (activeEdge ? 0.95 : 0.72) : 0.16;
        ctx.strokeStyle = activeEdge
          ? dark ? "#8f84ff" : "#5a4bf0"
          : dark ? "rgba(210, 216, 240, 0.36)" : "rgba(30, 34, 62, 0.28)";
        ctx.lineWidth = activeEdge ? 2.2 : 1.5;
        ctx.beginPath();
        ctx.moveTo(a.x, a.y);
        ctx.quadraticCurveTo(cx, cy, qx, qy);
        ctx.stroke();

        // Arrowhead
        ctx.fillStyle = ctx.strokeStyle;
        ctx.beginPath();
        ctx.moveTo(qx, qy);
        ctx.lineTo(qx - 8 * Math.cos(ang - 0.42), qy - 8 * Math.sin(ang - 0.42));
        ctx.lineTo(qx - 8 * Math.cos(ang + 0.42), qy - 8 * Math.sin(ang + 0.42));
        ctx.closePath();
        ctx.fill();

        // Edge label
        if (e.label) {
          const lx = 0.25 * a.x + 0.5 * cx + 0.25 * b.x;
          const ly = 0.25 * a.y + 0.5 * cy + 0.25 * b.y;
          ctx.font = '500 9.5px "IBM Plex Mono", monospace';
          ctx.textAlign = "center";
          ctx.textBaseline = "middle";
          const tw = ctx.measureText(e.label).width + 10;
          ctx.fillStyle = dark ? "rgba(18, 20, 32, 0.82)" : "rgba(255, 255, 255, 0.85)";
          ctx.beginPath();
          ctx.roundRect(lx - tw / 2, ly - 8, tw, 16, 8);
          ctx.fill();
          ctx.fillStyle = dark ? "rgba(214, 220, 244, 0.82)" : "rgba(34, 38, 66, 0.78)";
          ctx.fillText(e.label, lx, ly + 0.5);
        }
        ctx.restore();
      }

      // Animated light packets
      for (let i = this.packets.length - 1; i >= 0; i--) {
        const pk = this.packets[i];
        pk.t += 0.045;
        if (pk.t >= 1) {
          this.packets.splice(i, 1);
          continue;
        }
        const a = this.nodeMap.get(pk.from);
        const b = this.nodeMap.get(pk.to);
        if (!a || !b) continue;
        const e = this.edges.find((x) => x.from === pk.from && x.to === pk.to);
        const curve = e?.curve || 18;
        const dx = b.x - a.x;
        const dy = b.y - a.y;
        const dist = Math.max(1, Math.hypot(dx, dy));
        const cx = (a.x + b.x) / 2 + (-dy / dist) * curve;
        const cy = (a.y + b.y) / 2 + (dx / dist) * curve;
        const u = pk.t;
        const px = (1 - u) * (1 - u) * a.x + 2 * (1 - u) * u * cx + u * u * b.x;
        const py = (1 - u) * (1 - u) * a.y + 2 * (1 - u) * u * cy + u * u * b.y;
        ctx.save();
        const g = ctx.createRadialGradient(px, py, 0, px, py, 11);
        g.addColorStop(0, "#2dd4a8");
        g.addColorStop(1, "rgba(45, 212, 168, 0)");
        ctx.fillStyle = g;
        ctx.beginPath();
        ctx.arc(px, py, 11, 0, Math.PI * 2);
        ctx.fill();
        ctx.fillStyle = "#ffffff";
        ctx.beginPath();
        ctx.arc(px, py, 3.2, 0, Math.PI * 2);
        ctx.fill();
        ctx.restore();
      }

      // Nodes
      const now = performance.now() * 0.004;
      for (const n of this.nodes) {
        const pal = CATEGORY_COLORS[n.category] || CATEGORY_COLORS.agent;
        const color = dark ? pal.dark : pal.light;
        const isActive = this.activeNodeId === n.id;
        const isDone = this.doneNodes.has(n.id);
        const isBad = this.badNodes.has(n.id);
        const isSelected = this.selectedId === n.id;
        const dimmed = focusSet && !focusSet.has(n.id);

        ctx.save();
        ctx.globalAlpha = dimmed ? 0.25 : 1;

        // Halo glow
        if (isActive || isSelected) {
          const pulse = isActive && !this.reducedMotion.matches ? Math.sin(now) * 4 + 12 : 8;
          const halo = ctx.createRadialGradient(n.x, n.y, n.r * 0.4, n.x, n.y, n.r + pulse);
          halo.addColorStop(0, isBad ? "rgba(244, 63, 94, 0.42)" : color + "66");
          halo.addColorStop(1, "rgba(0,0,0,0)");
          ctx.fillStyle = halo;
          ctx.beginPath();
          ctx.arc(n.x, n.y, n.r + pulse, 0, Math.PI * 2);
          ctx.fill();
        }

        // Glass node disc
        const discGrad = ctx.createLinearGradient(n.x - n.r, n.y - n.r, n.x + n.r, n.y + n.r);
        if (dark) {
          discGrad.addColorStop(0, "rgba(42, 46, 68, 0.94)");
          discGrad.addColorStop(1, "rgba(20, 22, 34, 0.92)");
        } else {
          discGrad.addColorStop(0, "rgba(255, 255, 255, 0.96)");
          discGrad.addColorStop(1, "rgba(238, 240, 252, 0.90)");
        }
        ctx.fillStyle = discGrad;
        ctx.beginPath();
        ctx.arc(n.x, n.y, n.r, 0, Math.PI * 2);
        ctx.fill();

        // Rim stroke
        ctx.lineWidth = isActive || isSelected ? 2.6 : 1.6;
        ctx.strokeStyle = isBad ? "#f43f5e" : isDone && !isActive ? "#0ca678" : color;
        ctx.stroke();

        // Inner top-left specular arc
        ctx.strokeStyle = dark ? "rgba(255,255,255,0.22)" : "rgba(255,255,255,0.9)";
        ctx.lineWidth = 1.2;
        ctx.beginPath();
        ctx.arc(n.x, n.y, n.r - 2, Math.PI * 1.05, Math.PI * 1.85);
        ctx.stroke();

        // Category dot / glyph inside node
        ctx.fillStyle = color;
        ctx.font = '700 11px "IBM Plex Mono", monospace';
        ctx.textAlign = "center";
        ctx.textBaseline = "middle";
        ctx.fillText(n.short || n.label.slice(0, 3).toUpperCase(), n.x, n.y + 0.5);

        // Label below node
        ctx.font = '600 11.5px "Plus Jakarta Sans", sans-serif';
        ctx.fillStyle = dark ? "#f4f6ff" : "#111320";
        ctx.fillText(n.label, n.x, n.y + n.r + 14);

        if (n.sub) {
          ctx.font = '500 9.5px "IBM Plex Mono", monospace';
          ctx.fillStyle = dark ? "rgba(198, 202, 224, 0.65)" : "rgba(56, 58, 74, 0.65)";
          ctx.fillText(n.sub, n.x, n.y + n.r + 27);
        }
        ctx.restore();
      }

      ctx.restore();
    }

    _loop() {
      this._stepPhysics();
      this._draw();
      this.raf = requestAnimationFrame(() => this._loop());
    }
  }

  window.MoonkoogGraph = MoonkoogGraph;
})();
