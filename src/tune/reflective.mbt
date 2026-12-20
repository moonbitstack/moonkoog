///|
/// Check whether candidate `a` Pareto-dominates `b` across `(score ↑, tokens ↓, latency ↓)`.
pub fn dominates(a : TrialRecord, b : TrialRecord) -> Bool {
  let ge_all = a.score >= b.score &&
    a.tokens <= b.tokens &&
    a.latency_us <= b.latency_us
  let gt_one = a.score > b.score ||
    a.tokens < b.tokens ||
    a.latency_us < b.latency_us
  ge_all && gt_one
}

///|
/// Extract the non-dominated Pareto frontier from a list of trial records.
pub fn pareto_frontier(trials : Array[TrialRecord]) -> Array[TrialRecord] {
  let frontier : Array[TrialRecord] = []
  for i, a in trials {
    let mut dominated = false
    for j, b in trials {
      if i != j && dominates(b, a) {
        dominated = true
        break
      }
    }
    if !dominated {
      frontier.push({ ..a, pareto_rank: 0, })
    }
  }
  frontier
}

///|
/// Family 4: Introspective minibatch variance targeting.
/// Identifies failing/high-variance examples and injects targeted self-check rules or demos.
pub struct IntrospectiveTune {
  base_instruction : String
}

///|
/// Construct an [`IntrospectiveTune`].
pub fn IntrospectiveTune::new(
  base_instruction~ : String = "",
) -> IntrospectiveTune {
  { base_instruction, }
}

///|
pub extend IntrospectiveTune with Optimizer::{name, compile}

///|
pub impl Optimizer for IntrospectiveTune with fn name(_self) {
  "introspective_tune"
}

///|
pub impl Optimizer for IntrospectiveTune with fn compile(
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
  let hard_demos : Array[@agent.Demo] = []
  let rules : Array[String] = []
  for c in train {
    let pred = eval_fn(c, empty)
    let rs = metric(c, pred)
    if rs.score < 0.8 {
      hard_demos.push(case_to_demo(c, score=1.0 - rs.score))
      match rs.feedback {
        Some(fb) if fb != "" => rules.push("Check: " + fb)
        _ => ()
      }
    }
  }
  let packed = select_budgeted_demos(
    hard_demos,
    config.token_budget,
    config.max_demos,
  )
  let inst = if rules.length() == 0 {
    self.base_instruction
  } else {
    self.base_instruction + "\nSelf-checks:\n- " + rules.join("\n- ")
  }
  let cand = empty.with_slot(
    slot,
    @agent.SlotPatch::empty().with_instruction(inst).with_demos(packed),
  )
  let ev = evaluate_profile(eval_set, cand, eval_fn, metric)
  let final_profile = @agent.CompiledProfile::new(cand.slots, meta={
    optimizer: self.name(),
    score: ev.mean_score,
    baseline_score: baseline.mean_score,
    trials: 1,
    seed: config.seed,
    notes: "targeted " + hard_demos.length().to_string() + " hard cases",
  })
  let rec : TrialRecord = {
    trial: 0,
    profile: final_profile,
    score: ev.mean_score,
    tokens: ev.total_tokens,
    latency_us: ev.mean_latency_us,
    pareto_rank: 0,
  }
  {
    profile: final_profile,
    baseline_score: baseline.mean_score,
    best_score: ev.mean_score,
    trials: [rec],
    significant: is_significant_gain(
      baseline.report,
      ev.report,
      alpha=config.alpha,
      min_gain=config.min_gain,
    ),
    frontier: [rec],
  }
}

///|
/// Family 5A: Reflective multi-objective evolutionary optimizer maintaining a Pareto frontier
/// over `(score ↑, tokens ↓, latency ↓)` with `@mooneval` statistical significance gating.
pub struct ParetoReflectiveTune {
  mutations : Int32
  base_instruction : String
}

///|
/// Construct a [`ParetoReflectiveTune`].
pub fn ParetoReflectiveTune::new(
  mutations~ : Int32 = 4,
  base_instruction~ : String = "Solve the task accurately.",
) -> ParetoReflectiveTune {
  { mutations, base_instruction, }
}

///|
pub extend ParetoReflectiveTune with Optimizer::{name, compile}

///|
pub impl Optimizer for ParetoReflectiveTune with fn name(_self) {
  "pareto_reflective"
}

///|
pub impl Optimizer for ParetoReflectiveTune with fn compile(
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
  let trials : Array[TrialRecord] = [
    {
      trial: 0,
      profile: empty,
      score: baseline.mean_score,
      tokens: baseline.total_tokens,
      latency_us: baseline.mean_latency_us,
      pareto_rank: 0,
    },
  ]
  let mut best_profile = empty
  let mut best_eval = baseline
  let rounds = if self.mutations < config.max_trials {
    self.mutations
  } else {
    config.max_trials
  }
  let mut running_inst = self.base_instruction
  for t in 1..<=rounds {
    let feedback_tail = if best_eval.feedbacks.length() > 0 {
      "\nAvoid previous error: " + best_eval.feedbacks[0]
    } else {
      "\nKeep responses concise and faithful to the input."
    }
    running_inst = running_inst + feedback_tail
    let demos = if t % 2 == 0 {
      select_budgeted_demos(
        train.map(c => case_to_demo(c)),
        config.token_budget,
        config.max_demos,
      )
    } else {
      []
    }
    let cand = empty.with_slot(
      slot,
      @agent.SlotPatch::empty().with_instruction(running_inst).with_demos(demos),
    )
    let ev = evaluate_profile(eval_set, cand, eval_fn, metric)
    trials.push({
      trial: t,
      profile: cand,
      score: ev.mean_score,
      tokens: ev.total_tokens,
      latency_us: ev.mean_latency_us,
      pareto_rank: 0,
    })
    if ev.mean_score > best_eval.mean_score ||
      (
        ev.mean_score == best_eval.mean_score &&
        ev.total_tokens < best_eval.total_tokens
      ) {
      best_eval = ev
      best_profile = cand
    }
  }
  let frontier = pareto_frontier(trials)
  let final_profile = @agent.CompiledProfile::new(best_profile.slots, meta={
    optimizer: self.name(),
    score: best_eval.mean_score,
    baseline_score: baseline.mean_score,
    trials: trials.length(),
    seed: config.seed,
    notes: "pareto frontier size " + frontier.length().to_string(),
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
    frontier,
  }
}

///|
/// Family 5B: Merge complementary frontier profiles into one consolidated [`@agent.CompiledProfile`].
pub struct EnsembleTune {
  profiles : Array[@agent.CompiledProfile]
}

///|
/// Construct an [`EnsembleTune`] combining `profiles`.
pub fn EnsembleTune::new(
  profiles : Array[@agent.CompiledProfile],
) -> EnsembleTune {
  { profiles, }
}

///|
/// Merge all frontier profiles, keeping the highest-scoring patch per slot.
pub fn EnsembleTune::merge_best(self : EnsembleTune) -> @agent.CompiledProfile {
  let sorted = self.profiles.copy()
  sorted.sort_by(fn(a, b) { a.meta.score.compare(b.meta.score) })
  let mut acc = @agent.CompiledProfile::empty()
  for p in sorted {
    acc = acc.merge(p)
  }
  @agent.CompiledProfile::new(acc.slots, meta={
    ..acc.meta,
    optimizer: "ensemble_tune",
    notes: "merged " + self.profiles.length().to_string() + " profiles",
  })
}
