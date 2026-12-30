///|
/// Family 2A: Teacher-trace bootstrapping keeping only high-scoring trajectories as `Demo`s.
pub struct BootstrapFewShot {
  min_score : Double
}

///|
/// Construct a [`BootstrapFewShot`] filter keeping traces with `score >= min_score`.
pub fn BootstrapFewShot::new(min_score~ : Double = 0.8) -> BootstrapFewShot {
  { min_score, }
}

///|
pub extend BootstrapFewShot with Optimizer::{name, compile}

///|
pub impl Optimizer for BootstrapFewShot with fn name(_self) {
  "bootstrap_fewshot"
}

///|
pub impl Optimizer for BootstrapFewShot with fn compile(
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
  let collected : Array[@agent.Demo] = []
  for c in train {
    let pred = eval_fn(c, empty)
    let rs = metric(c, pred)
    if rs.score >= self.min_score {
      collected.push(
        @agent.Demo::new(
          c.inputs,
          pred.fields,
          rationale?=pred.rationale,
          score=rs.score,
        ),
      )
    }
  }
  let packed = select_budgeted_demos(
    collected,
    config.token_budget,
    config.max_demos,
  )
  let slot = primary_slot(slots)
  let profile = empty.with_slot(
    slot,
    @agent.SlotPatch::empty().with_demos(packed),
  )
  let cand = evaluate_profile(eval_set, profile, eval_fn, metric)
  let final_profile = @agent.CompiledProfile::new(profile.slots, meta={
    optimizer: self.name(),
    score: cand.mean_score,
    baseline_score: baseline.mean_score,
    trials: 1,
    seed: config.seed,
    notes: "bootstrapped " + packed.length().to_string() + " demos",
  })
  let rec : TrialRecord = {
    trial: 0,
    profile: final_profile,
    score: cand.mean_score,
    tokens: cand.total_tokens,
    latency_us: cand.mean_latency_us,
    pareto_rank: 0,
  }
  {
    profile: final_profile,
    baseline_score: baseline.mean_score,
    best_score: cand.mean_score,
    trials: [rec],
    significant: is_significant_gain(
      baseline.report,
      cand.report,
      alpha=config.alpha,
      min_gain=config.min_gain,
    ),
    frontier: [rec],
  }
}

///|
/// Family 2B: Random subset search over bootstrapped demonstration pools.
pub struct BootstrapSearch {
  candidates : Int32
}

///|
/// Construct a [`BootstrapSearch`] testing `candidates` random subsets.
pub fn BootstrapSearch::new(candidates~ : Int32 = 6) -> BootstrapSearch {
  { candidates, }
}

///|
pub extend BootstrapSearch with Optimizer::{name, compile}

///|
pub impl Optimizer for BootstrapSearch with fn name(_self) {
  "bootstrap_search"
}

///|
pub impl Optimizer for BootstrapSearch with fn compile(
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
  let rng = @moonrand.seeded(seed_bytes(config.seed))
  let slot = primary_slot(slots)
  let pool = train.map(c => case_to_demo(c))
  let mut best_profile = empty
  let mut best_eval = baseline
  let trials : Array[TrialRecord] = []
  let rounds = if self.candidates < config.max_trials {
    self.candidates
  } else {
    config.max_trials
  }
  for t in 0..<rounds {
    let perm = @moonrand.permutation(rng, pool.length())
    let subset : Array[@agent.Demo] = []
    let take = if t % 2 == 0 {
      config.max_demos
    } else if config.max_demos > 1 {
      config.max_demos / 2
    } else {
      1
    }
    for idx in perm {
      if subset.length() >= take {
        break
      }
      subset.push(pool[idx])
    }
    let packed = select_budgeted_demos(
      subset,
      config.token_budget,
      config.max_demos,
    )
    let profile = empty.with_slot(
      slot,
      @agent.SlotPatch::empty().with_demos(packed),
    )
    let ev = evaluate_profile(eval_set, profile, eval_fn, metric)
    trials.push({
      trial: t,
      profile,
      score: ev.mean_score,
      tokens: ev.total_tokens,
      latency_us: ev.mean_latency_us,
      pareto_rank: 0,
    })
    if ev.mean_score > best_eval.mean_score {
      best_eval = ev
      best_profile = profile
    }
  }
  let final_profile = @agent.CompiledProfile::new(best_profile.slots, meta={
    optimizer: self.name(),
    score: best_eval.mean_score,
    baseline_score: baseline.mean_score,
    trials: rounds,
    seed: config.seed,
    notes: "searched " + rounds.to_string() + " subsets",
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
/// Family 2C: Extract explicit domain rules from diagnostic failure feedback into slot instructions.
pub struct RuleInductionTune {
  base_instruction : String
}

///|
/// Construct a [`RuleInductionTune`].
pub fn RuleInductionTune::new(
  base_instruction~ : String = "",
) -> RuleInductionTune {
  { base_instruction, }
}

///|
pub extend RuleInductionTune with Optimizer::{name, compile}

///|
pub impl Optimizer for RuleInductionTune with fn name(_self) {
  "rule_induction"
}

///|
pub impl Optimizer for RuleInductionTune with fn compile(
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
  let train_ev = evaluate_profile(train, empty, eval_fn, metric)
  let slot = primary_slot(slots)
  let rules : Array[String] = []
  for fb in train_ev.feedbacks {
    if rules.length() < 5 && !rules.contains(fb) {
      rules.push(fb)
    }
  }
  let inst = if rules.length() == 0 {
    self.base_instruction
  } else {
    self.base_instruction + "\nRules:\n- " + rules.join("\n- ")
  }
  let profile = empty.with_slot(
    slot,
    @agent.SlotPatch::empty().with_instruction(inst),
  )
  let cand = evaluate_profile(eval_set, profile, eval_fn, metric)
  let final_profile = @agent.CompiledProfile::new(profile.slots, meta={
    optimizer: self.name(),
    score: cand.mean_score,
    baseline_score: baseline.mean_score,
    trials: 1,
    seed: config.seed,
    notes: "induced " + rules.length().to_string() + " rules",
  })
  let rec : TrialRecord = {
    trial: 0,
    profile: final_profile,
    score: cand.mean_score,
    tokens: cand.total_tokens,
    latency_us: cand.mean_latency_us,
    pareto_rank: 0,
  }
  {
    profile: final_profile,
    baseline_score: baseline.mean_score,
    best_score: cand.mean_score,
    trials: [rec],
    significant: is_significant_gain(
      baseline.report,
      cand.report,
      alpha=config.alpha,
      min_gain=config.min_gain,
    ),
    frontier: [rec],
  }
}
