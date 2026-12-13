// Drives both the homepage graph gallery (Live Run + Topology) and tour.html studio from engine/tour.json.
(() => {
  const RUN_NODES = [
    {
      id: "agent",
      label: "agent",
      short: "AGT",
      sub: "entry & thread",
      category: "agent",
      anchorX: -195,
      anchorY: 0,
      role: "Starts the run, restores or creates the moonstate checkpoint, and settles the final state.",
      api: "@moonkoog.create_agent(provider, config, saver~)",
    },
    {
      id: "model",
      label: "model",
      short: "LLM",
      sub: "middleware + call",
      category: "model",
      anchorX: -45,
      anchorY: 0,
      role: "Runs ModelRetry, ModelCallLimit, Pii, and prompt middleware before dialing moonmuse.",
      api: "config.with_middleware(...)",
    },
    {
      id: "tools",
      label: "tools",
      short: "TLS",
      sub: "local / MCP / A2A",
      category: "tools",
      anchorX: 125,
      anchorY: -88,
      role: "Executes declared ToolSpecs, MCP server tools, or remote A2A agents and returns results.",
      api: "config.with_tools([tool_spec])",
    },
    {
      id: "finish",
      label: "finish",
      short: "END",
      sub: "checkpoint & reply",
      category: "state",
      anchorX: 125,
      anchorY: 88,
      role: "Commits the final message, token counts, and snapshot to the thread saver.",
      api: "agent.state(thread)",
    },
  ];

  const RUN_EDGES = [
    { from: "agent", to: "model", label: "enter", curve: 0, len: 145 },
    { from: "model", to: "tools", label: "call", curve: -24, len: 165 },
    { from: "tools", to: "model", label: "result", curve: -24, len: 165 },
    { from: "model", to: "finish", label: "answer", curve: 22, len: 165 },
    { from: "tools", to: "finish", label: "cap", curve: 0, len: 170 },
  ];

  const TOPO_NODES = [
    { id: "facade", label: "moonkoog", short: "KG", sub: "facade", category: "agent", anchorX: -235, anchorY: 0, role: "Top-level facade re-exporting create_agent, strategies, tools, and middleware.", api: "moonbitstack/moonkoog" },
    { id: "agent", label: "agent", short: "AG", sub: "graph engine", category: "agent", anchorX: -95, anchorY: 0, role: "Core loop, interrupts, rewind, and thread state over moonstate.", api: "moonkoog/agent" },
    { id: "mw", label: "middleware", short: "MW", sub: "chain", category: "middleware", anchorX: -95, anchorY: -102, role: "Composable wrappers: ModelRetry, ModelCallLimit, Pii, Redact.", api: "moonkoog/middleware" },
    { id: "plan", label: "plan", short: "PL", sub: "search", category: "state", anchorX: -215, anchorY: -102, role: "Plan-and-execute and goal-oriented search over world states.", api: "moonkoog/plan" },
    { id: "multi", label: "multi", short: "TM", sub: "teams", category: "agent", anchorX: -215, anchorY: 102, role: "Handovers, swarm routing, and supervisor orchestration.", api: "moonkoog/multi" },
    { id: "state", label: "moonstate", short: "ST", sub: "checkpoints", category: "state", anchorX: -95, anchorY: 102, role: "Persistent graph checkpoints, history, and time-travel rewind.", api: "moonbitstack/moonstate" },
    { id: "muse", label: "moonmuse", short: "MS", sub: "providers", category: "model", anchorX: 60, anchorY: -54, role: "Unified model provider dialect (OpenAI, Anthropic, Gemini, Ollama).", api: "moonbitstack/moonmuse" },
    { id: "tools", label: "tools", short: "TL", sub: "ToolSpec", category: "tools", anchorX: 60, anchorY: 56, role: "Typed tool descriptors, validation, and shipped utility tools.", api: "moonkoog/tools" },
    { id: "mcp", label: "mcp", short: "MC", sub: "protocol", category: "protocol", anchorX: 210, anchorY: -108, role: "Expose an agent as an MCP server or consume remote MCP tools.", api: "moonkoog/mcp" },
    { id: "a2a", label: "a2a", short: "A2", sub: "protocol", category: "protocol", anchorX: 225, anchorY: -36, role: "Agent-to-Agent executor and remote agent tool bridge.", api: "moonkoog/a2a" },
    { id: "acp", label: "acp", short: "AC", sub: "protocol", category: "protocol", anchorX: 225, anchorY: 36, role: "Agent Client Protocol adapter streaming session updates.", api: "moonkoog/acp" },
    { id: "serve", label: "serve", short: "SV", sub: "ASGI+SSE", category: "protocol", anchorX: 210, anchorY: 108, role: "Agent Protocol threads and runs served as a pure moonasgi.AsgiApp with moonhttp/sse.", api: "moonkoog/serve" },
    { id: "rag", label: "rag", short: "RG", sub: "retrieval", category: "tools", anchorX: 65, anchorY: 122, role: "Retrieval as a tool or pre-call context middleware.", api: "moonkoog/rag" },
    { id: "otel", label: "otel", short: "OT", sub: "GenAI spans", category: "middleware", anchorX: 65, anchorY: -122, role: "OpenTelemetry GenAI spans and token metrics via moontel.", api: "moonkoog/otel" },
  ];

  const TOPO_EDGES = [
    { from: "facade", to: "agent", label: "builds", curve: 0, len: 120 },
    { from: "agent", to: "mw", label: "wraps", curve: 14, len: 115 },
    { from: "agent", to: "plan", label: "strategy", curve: -12, len: 135 },
    { from: "agent", to: "multi", label: "routes", curve: 12, len: 135 },
    { from: "agent", to: "state", label: "saves", curve: -14, len: 115 },
    { from: "agent", to: "muse", label: "dials", curve: -14, len: 145 },
    { from: "agent", to: "tools", label: "runs", curve: 14, len: 145 },
    { from: "mw", to: "otel", label: "emits", curve: -10, len: 130 },
    { from: "tools", to: "rag", label: "queries", curve: 10, len: 100 },
    { from: "tools", to: "mcp", label: "adapts", curve: -14, len: 190 },
    { from: "agent", to: "a2a", label: "serves", curve: -10, len: 240 },
    { from: "agent", to: "acp", label: "streams", curve: 10, len: 240 },
    { from: "agent", to: "serve", label: "hosts", curve: 14, len: 240 },
  ];

  const FALLBACK_TOUR = {
    scenarios: [
      {
        id: "answer",
        input: "What is a state graph?",
        note: "A direct run: agent enters model, middleware passes, answer settles.",
        run: {
          steps: [
            { kind: "enter", name: "agent" },
            { kind: "enter", name: "model" },
            { kind: "model", name: "scripted", detail: "24 in, 12 out" },
            { kind: "leave", name: "model" },
            { kind: "enter", name: "finish" },
            { kind: "leave", name: "finish" },
            { kind: "leave", name: "agent" },
            { kind: "answer", name: "answer", detail: "A state graph is a program made of nodes." },
          ],
        },
      },
      {
        id: "tool",
        input: "How far is the moon?",
        note: "Model requests lookup, tools execute it, model formats the final answer.",
        run: {
          steps: [
            { kind: "enter", name: "agent" },
            { kind: "enter", name: "model" },
            { kind: "model", name: "scripted", detail: "36 in, 18 out" },
            { kind: "leave", name: "model" },
            { kind: "enter", name: "tools" },
            { kind: "tool", name: "lookup", detail: "ok" },
            { kind: "leave", name: "tools" },
            { kind: "enter", name: "model" },
            { kind: "model", name: "scripted", detail: "62 in, 19 out" },
            { kind: "leave", name: "model" },
            { kind: "enter", name: "finish" },
            { kind: "leave", name: "finish" },
            { kind: "answer", name: "answer", detail: "The moon is 384,400 km away and has no atmosphere." },
          ],
        },
      },
      {
        id: "cap",
        input: "Look up every moon in the solar system.",
        note: "ModelCallLimit holds the budget at two calls and stops the run cleanly.",
        run: {
          steps: [
            { kind: "enter", name: "agent" },
            { kind: "enter", name: "model" },
            { kind: "model", name: "scripted", detail: "41 in, 16 out" },
            { kind: "leave", name: "model" },
            { kind: "enter", name: "tools" },
            { kind: "tool", name: "lookup", detail: "ok" },
            { kind: "leave", name: "tools" },
            { kind: "enter", name: "finish" },
            { kind: "stop", name: "ModelCallLimit", detail: "stopped at 2 model calls" },
          ],
        },
      },
    ],
  };

  function updateInspector(prefix, node) {
    if (!node) return;
    const titleEl = document.getElementById(prefix + "-ins-title");
    const catEl = document.getElementById(prefix + "-ins-cat");
    const descEl = document.getElementById(prefix + "-ins-desc");
    const apiEl = document.getElementById(prefix + "-ins-api");
    if (titleEl) titleEl.textContent = node.label;
    if (catEl) catEl.textContent = node.category;
    if (descEl) descEl.textContent = node.role || "";
    if (apiEl) apiEl.textContent = node.api || "";
  }

  function createPlayer(graph, opts) {
    let scenarios = FALLBACK_TOUR.scenarios;
    let current = scenarios[0];
    let stepIndex = 0;
    let timer = 0;
    let playing = false;
    let speed = 320;
    let prevNode = null;
    const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");

    const clearTimer = () => {
      clearTimeout(timer);
      timer = 0;
    };

    const renderLogLine = (step) => {
      if (!opts.log) return;
      const row = document.createElement("div");
      row.className = "tour-line";
      const k = document.createElement("span");
      k.className = "k " + (step.kind === "tool" ? "tool" : step.kind);
      k.textContent = step.kind;
      const body = document.createElement("span");
      const strong = document.createElement("b");
      strong.textContent = step.name;
      body.append(strong);
      if (step.detail) body.append(document.createTextNode("  " + step.detail));
      row.append(k, body);
      opts.log.append(row);
      opts.log.scrollTop = opts.log.scrollHeight;
    };

    const applyStep = (step) => {
      const total = current.run.steps.length;
      if (opts.count) opts.count.textContent = `${stepIndex + 1}/${total}`;
      if (step.kind === "enter") {
        if (prevNode && prevNode !== step.name) {
          graph.pulseEdge(prevNode, step.name);
        }
        prevNode = step.name;
        graph.setActive(step.name);
        const node = graph.nodeMap.get(step.name);
        if (node) updateInspector(opts.prefix, node);
      } else if (step.kind === "leave") {
        graph.markDone(step.name);
      } else if (step.kind === "tool") {
        if (opts.tools) {
          const chip = document.createElement("span");
          chip.className = "tool-chip";
          chip.textContent = `${step.name} · ${step.detail || "ok"}`;
          opts.tools.append(chip);
        }
      } else if (step.kind === "answer" || step.kind === "stop") {
        if (step.kind === "stop") graph.markBad("finish");
        else graph.markDone("finish");
        if (opts.answerBox && opts.answerText) {
          opts.answerBox.hidden = false;
          opts.answerText.textContent = step.detail || step.name;
        }
      }
      renderLogLine(step);
    };

    const stepOnce = () => {
      const steps = current.run.steps;
      if (stepIndex >= steps.length) {
        playing = false;
        if (opts.playBtn) opts.playBtn.textContent = "play";
        return false;
      }
      applyStep(steps[stepIndex]);
      stepIndex++;
      return stepIndex < steps.length;
    };

    const scheduleNext = () => {
      clearTimer();
      if (!playing) return;
      const delay = reducedMotion.matches ? 0 : speed;
      timer = setTimeout(() => {
        if (stepOnce()) scheduleNext();
        else {
          playing = false;
          if (opts.playBtn) opts.playBtn.textContent = "play";
        }
      }, delay);
    };

    const reset = (scenario, autoPlay = true) => {
      clearTimer();
      current = scenario;
      stepIndex = 0;
      prevNode = null;
      graph.clearRunState();
      if (opts.log) opts.log.replaceChildren();
      if (opts.tools) opts.tools.replaceChildren();
      if (opts.answerBox) opts.answerBox.hidden = true;
      if (opts.answerText) opts.answerText.textContent = "";
      if (opts.ask) opts.ask.textContent = scenario.input || "";
      if (opts.note) opts.note.textContent = scenario.note || "";
      if (opts.count) opts.count.textContent = `0/${scenario.run.steps.length}`;
      for (const b of opts.scenarioBtns || []) {
        b.setAttribute("aria-pressed", String(b.dataset.scenario === scenario.id));
      }
      if (autoPlay) {
        playing = true;
        if (opts.playBtn) opts.playBtn.textContent = "pause";
        scheduleNext();
      } else {
        playing = false;
        if (opts.playBtn) opts.playBtn.textContent = "play";
      }
    };

    const load = async () => {
      try {
        const res = await fetch("engine/tour.json", { cache: "no-store" });
        if (res.ok) {
          const data = await res.json();
          if (Array.isArray(data.scenarios) && data.scenarios.length) {
            scenarios = data.scenarios;
          }
        }
      } catch {}
      reset(scenarios[0], true);
    };

    return {
      load,
      resetById: (id) => {
        const found = scenarios.find((s) => s.id === id) || scenarios[0];
        reset(found, true);
      },
      replay: () => reset(current, true),
      togglePlay: () => {
        if (stepIndex >= current.run.steps.length) {
          reset(current, true);
          return;
        }
        playing = !playing;
        if (opts.playBtn) opts.playBtn.textContent = playing ? "pause" : "play";
        if (playing) scheduleNext();
        else clearTimer();
      },
      step: () => {
        clearTimer();
        playing = false;
        if (opts.playBtn) opts.playBtn.textContent = "play";
        stepOnce();
      },
      setSpeed: (ms) => {
        speed = ms;
      },
      stop: () => {
        clearTimer();
        playing = false;
      },
    };
  }

  function bindToolbar(prefix, graph, player) {
    document.getElementById(prefix + "-zoom-in")?.addEventListener("click", () => graph.zoomBy(1.18));
    document.getElementById(prefix + "-zoom-out")?.addEventListener("click", () => graph.zoomBy(0.85));
    document.getElementById(prefix + "-fit")?.addEventListener("click", () => graph.fit());
    const physBtn = document.getElementById(prefix + "-physics");
    if (physBtn) {
      physBtn.addEventListener("click", () => {
        const next = physBtn.getAttribute("aria-pressed") !== "true";
        physBtn.setAttribute("aria-pressed", String(next));
        graph.setPhysics(next);
      });
    }
    document.getElementById(prefix + "-replay")?.addEventListener("click", () => player.replay());
    document.getElementById(prefix + "-play")?.addEventListener("click", () => player.togglePlay());
    document.getElementById(prefix + "-step")?.addEventListener("click", () => player.step());
  }

  const init = () => {
    // 1. Homepage interactive graph gallery
    const homeCanvas = document.getElementById("home-graph-canvas");
    if (homeCanvas instanceof HTMLCanvasElement && window.MoonkoogGraph) {
      const homeGraph = new window.MoonkoogGraph(homeCanvas, {
        onSelect: (node) => updateInspector("hg", node),
      });
      homeGraph.setData(RUN_NODES, RUN_EDGES);

      const scenarioBtns = [...document.querySelectorAll("[data-home-scenario]")];
      const player = createPlayer(homeGraph, {
        prefix: "hg",
        scenarioBtns,
        playBtn: document.getElementById("hg-play"),
        count: document.getElementById("hg-count"),
        note: document.getElementById("hg-note"),
      });
      bindToolbar("hg", homeGraph, player);

      for (const b of scenarioBtns) {
        b.addEventListener("click", () => {
          setMode("live");
          player.resetById(b.dataset.homeScenario);
        });
      }

      const modeBtns = [...document.querySelectorAll("[data-graph-mode]")];
      const scenarioBar = document.getElementById("hg-scenario-bar");
      const setMode = (mode) => {
        for (const b of modeBtns) {
          b.setAttribute("aria-pressed", String(b.dataset.graphMode === mode));
        }
        if (scenarioBar) scenarioBar.hidden = mode !== "live";
        if (mode === "topology") {
          player.stop();
          homeGraph.setData(TOPO_NODES, TOPO_EDGES);
        } else {
          homeGraph.setData(RUN_NODES, RUN_EDGES);
          player.replay();
        }
      };

      for (const b of modeBtns) {
        b.addEventListener("click", () => setMode(b.dataset.graphMode));
      }

      player.load();
    }

    // 2. Tour studio page
    const tourCanvas = document.getElementById("tour-graph-canvas");
    if (tourCanvas instanceof HTMLCanvasElement && window.MoonkoogGraph) {
      const tourGraph = new window.MoonkoogGraph(tourCanvas, {
        onSelect: (node) => updateInspector("tg", node),
      });
      tourGraph.setData(RUN_NODES, RUN_EDGES);

      const scenarioBtns = [...document.querySelectorAll("[data-scenario]")];
      const player = createPlayer(tourGraph, {
        prefix: "tg",
        scenarioBtns,
        playBtn: document.getElementById("tg-play"),
        count: document.getElementById("count"),
        note: document.getElementById("note"),
        ask: document.getElementById("ask"),
        log: document.getElementById("log"),
        tools: document.getElementById("tools-run"),
        answerBox: document.getElementById("answer"),
        answerText: document.getElementById("answer-text"),
      });
      bindToolbar("tg", tourGraph, player);

      for (const b of scenarioBtns) {
        b.addEventListener("click", () => player.resetById(b.dataset.scenario));
      }

      const speedInput = document.getElementById("tg-speed");
      if (speedInput instanceof HTMLInputElement) {
        speedInput.addEventListener("input", () => {
          player.setSpeed(Number(speedInput.value));
        });
      }

      player.load();
    }
  };

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
