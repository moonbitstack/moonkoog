///|
/// Family 3A: Per-slot coordinate ascent over candidate instructions and sampling temperatures.
pub struct CoordinateTune {
  candidates : Array[String]
  temperatures : Array[Double]
}

///|
/// Construct a [`CoordinateTune`].
pub fn CoordinateTune::new(
  candidates~ : Array[String] = [
    "Be concise and accurate.", "Think step by step and verify every constraint.",
    "Cite exact evidence before answering.",
  ],
  temperatures~ : Array[Double] = [0.0, 0.3, 0.7],
) -> CoordinateTune {
  { candidates, temperatures, }
}

///|
pub extend CoordinateTune with Optimizer::{name, compile}

///|
pub impl Optimizer for CoordinateTune with fn name(_self) {
  "coordinate_tune"
}

///|
pub impl Optimizer for CoordinateTune with fn compile(
  self,
  slots,
  train,
  val,
  eval_fn,
  metric,
  config,
) {
  let eval_set = if val.length() > 0 { val } else { train }
  let empty = @agent.CompiledProfile::empty()
  let baseline = evaluate_profile(eval_set, empty, eval_fn, metric)
  let mut current = empty
  let mut best_eval = baseline
  let trials : Array[TrialRecord] = []
  let mut trial = 0
  let targets = if slots.length() > 0 {
    slots.map(s => s.path)
  } else {
    ["agent"]
  }
  for slot in targets {
    for inst in self.candidates {
      if trial >= config.max_trials {
        break
      }
      let existing = current.get(slot).unwrap_or(@agent.SlotPatch::empty())
      let cand = current.with_slot(slot, existing.with_instruction(inst))
      let ev = evaluate_profile(eval_set, cand, eval_fn, metric)
      trials.push({
        trial,
        profile: cand,
        score: ev.mean_score,
        tokens: ev.total_tokens,
        latency_us: ev.mean_latency_us,
        pareto_rank: 0,
      })
      trial = trial + 1
      if ev.mean_score > best_eval.mean_score {
        best_eval = ev
        current = cand
      }
    }
    for temp in self.temperatures {
      if trial >= config.max_trials {
        break
      }
      let existing = current.get(slot).unwrap_or(@agent.SlotPatch::empty())
      let cand = current.with_slot(slot, existing.with_temperature(temp))
      let ev = evaluate_profile(eval_set, cand, eval_fn, metric)
      trials.push({
        trial,
        profile: cand,
        score: ev.mean_score,
        tokens: ev.total_tokens,
        latency_us: ev.mean_latency_us,
        pareto_rank: 0,
      })
      trial = trial + 1
      if ev.mean_score > best_eval.mean_score {
        best_eval = ev
        current = cand
      }
    }
  }
  let final_profile = @agent.CompiledProfile::new(current.slots, meta={
    optimizer: self.name(),
    score: best_eval.mean_score,
    baseline_score: baseline.mean_score,
    trials: trial,
    seed: config.seed,
    notes: "coordinate ascent over " + targets.length().to_string() + " slots",
  })
  {
    profile: final_profile,
    baseline_score: baseline.mean_score,
    best_score: best_eval.mean_score,
    trials,
    significant: is_significant_gain(
      baseline.report,
      best_eval.report,
      alpha=config.alpha,
      min_gain=config.min_gain,
    ),
    frontier: trials,
  }
}

///|
/// Family 3B: Surrogate-assisted joint optimizer combining `@moonml/linear.Ridge` reward
/// modeling, `@moonopt/bo.solve_pso` parameter search, and `@moonopt/mip.solve_mip` knapsack
/// packing of demonstrations under `config.token_budget`.
pub struct SurrogateTune {
  instruction_pool : Array[String]
  adapter_pool : Array[String]
}

///|
/// Construct a [`SurrogateTune`].
pub fn SurrogateTune::new(
  instruction_pool~ : Array[String] = [
    "Answer precisely.", "Reason step by step before giving the final field.", "Verify constraints and prefer concise grounded facts.",
  ],
  adapter_pool~ : Array[String] = ["chat", "xml", "json"],
) -> SurrogateTune {
  { instruction_pool, adapter_pool, }
}

///|
pub extend SurrogateTune with Optimizer::{name, compile}

///|
pub impl Optimizer for SurrogateTune with fn name(_self) {
  "surrogate_tune"
}

///|
pub impl Optimizer for SurrogateTune with fn compile(
  self,
  slots,
  train,
  val,
  eval_fn,
  metric,
  config,
) {
  let eval_set = if val.length() > 0 { val } else { train }
  let empty = @agent.CompiledProfile::empty()
  let baseline = evaluate_profile(eval_set, empty, eval_fn, metric)
  let slot = primary_slot(slots)
  let demo_pool = train.map(c => case_to_demo(c))
  let rng = @moonrand.seeded(seed_bytes(config.seed))
  let trials : Array[TrialRecord] = []
  let features : Array[Array[Double]] = []
  let scores : Array[Double] = []
  let mut best_profile = empty
  let mut best_eval = baseline
  let rounds = if config.max_trials > 0 { config.max_trials } else { 1 }
  // Stage 1: sample initial trial designs across (instruction, adapter, temp, demo_count).
  for t in 0..<rounds {
    let i_idx = @moonrand.getrandbits(rng, 32).to_int().abs() %
      self.instruction_pool.length()
    let a_idx = @moonrand.getrandbits(rng, 32).to_int().abs() %
      self.adapter_pool.length()
    let temp = @moonrand.uniform(rng, 0.0, 0.8)
    let k = if config.max_demos > 0 {
      @moonrand.getrandbits(rng, 32).to_int().abs() % config.max_demos + 1
    } else {
      0
    }
    let packed = select_budgeted_demos(demo_pool, config.token_budget, k)
    let patch = @agent.SlotPatch::empty()
      .with_instruction(self.instruction_pool[i_idx])
      .with_adapter(self.adapter_pool[a_idx])
      .with_temperature(temp)
      .with_demos(packed)
    let cand = empty.with_slot(slot, patch)
    let ev = evaluate_profile(eval_set, cand, eval_fn, metric)
    features.push([i_idx.to_double(), a_idx.to_double(), temp, k.to_double()])
    scores.push(ev.mean_score)
    trials.push({
      trial: t,
      profile: cand,
      score: ev.mean_score,
      tokens: ev.total_tokens,
      latency_us: ev.mean_latency_us,
      pareto_rank: 0,
    })
    if ev.mean_score > best_eval.mean_score {
      best_eval = ev
      best_profile = cand
    }
  }
  // Stage 2: fit Ridge surrogate on observed trials and propose one PSO-refined candidate.
  if features.length() >= 2 {
    let proposed = try {
      let x = @moonml.matrix(features)
      let ridge = @linear.Ridge::new(alpha=0.5).fit(x, scores)
      let ub_i = (self.instruction_pool.length() - 1).to_double()
      let ub_a = (self.adapter_pool.length() - 1).to_double()
      let ub_k = if config.max_demos > 1 {
        config.max_demos.to_double()
      } else {
        1.0
      }
      let res = @bo.solve_pso(
        fn(pt) {
          let row = @moonml.matrix([pt]) catch { _ => return 0.0 }
          let pred = ridge.predict(row) catch { _ => return 0.0 }
          match pred {
            [v, ..] => -v
            [] => 0.0
          }
        },
        [0.0, 0.0, 0.0, 1.0],
        [ub_i, ub_a, 0.8, ub_k],
        n_particles=6,
        max_iter=8,
        seed=config.seed,
      )
      Some(res.x)
    } catch {
      _ => None
    }
    match proposed {
      Some([ri, ra, rt, rk, ..]) => {
        let i_idx = ri.round().to_int()
        let a_idx = ra.round().to_int()
        let ci = if i_idx < 0 {
          0
        } else if i_idx >= self.instruction_pool.length() {
          self.instruction_pool.length() - 1
        } else {
          i_idx
        }
        let ca = if a_idx < 0 {
          0
        } else if a_idx >= self.adapter_pool.length() {
          self.adapter_pool.length() - 1
        } else {
          a_idx
        }
        let ck = if rk.round().to_int() < 0 {
          0
        } else if rk.round().to_int() > config.max_demos {
          config.max_demos
        } else {
          rk.round().to_int()
        }
        let packed = select_budgeted_demos(demo_pool, config.token_budget, ck)
        let cand = empty.with_slot(
          slot,
          @agent.SlotPatch::empty()
          .with_instruction(self.instruction_pool[ci])
          .with_adapter(self.adapter_pool[ca])
          .with_temperature(rt)
          .with_demos(packed),
        )
        let ev = evaluate_profile(eval_set, cand, eval_fn, metric)
        trials.push({
          trial: trials.length(),
          profile: cand,
          score: ev.mean_score,
          tokens: ev.total_tokens,
          latency_us: ev.mean_latency_us,
          pareto_rank: 0,
        })
        if ev.mean_score >= best_eval.mean_score {
          best_eval = ev
          best_profile = cand
        }
      }
      _ => ()
    }
  }
  let final_profile = @agent.CompiledProfile::new(best_profile.slots, meta={
    optimizer: self.name(),
    score: best_eval.mean_score,
    baseline_score: baseline.mean_score,
    trials: trials.length(),
    seed: config.seed,
    notes: "surrogate ridge + PSO + MIP knapsack",
  })
  {
    profile: final_profile,
    baseline_score: baseline.mean_score,
    best_score: best_eval.mean_score,
    trials,
    significant: is_significant_gain(
      baseline.report,
      best_eval.report,
      alpha=config.alpha,
      min_gain=config.min_gain,
    ),
    frontier: trials,
  }
}
