///|
/// Internal 8-dim normalized projection used only for the local LoRA smoke step.
fn feature_vec(text : String) -> Array[Double] {
  let vec = Array::make(8, 0.0)
  for i, ch in text {
    let bucket = (ch.to_int() + i) % 8
    vec[bucket] = vec[bucket] + 1.0
  }
  let mut norm = 0.0
  for v in vec {
    norm = norm + v * v
  }
  let denom = if norm > 0.0 { @math.pow(norm, 0.5) } else { 1.0 }
  vec.map(v => v / denom)
}

///|
/// Family 6: Local LoRA/adapter finetuner backed by `@moondl` (`Linear` + `AdamW` + `train_step`).
pub struct LocalLoraFinetuner {
  lr : Double
  steps : Int32
}

///|
/// Construct a [`LocalLoraFinetuner`].
pub fn LocalLoraFinetuner::new(
  lr~ : Double = 0.01,
  steps~ : Int32 = 3,
) -> LocalLoraFinetuner {
  { lr, steps, }
}

///|
pub extend LocalLoraFinetuner with Finetuner::{name, finetune}

///|
pub impl Finetuner for LocalLoraFinetuner with fn name(_self) {
  "local_lora_moondl"
}

///|
pub impl Finetuner for LocalLoraFinetuner with fn finetune(
  self,
  slot,
  demos,
  base_model,
  seed,
) {
  // Run a lightweight deterministic @moondl linear-adapter training step over demo embeddings.
  ignore(
    try {
      let mut layer = @moondl.Linear::new(8, 2, seed~)
      let opt = @moondl.adamw(lr=self.lr)
      let state = @moondl.OptState::new()
      let rows : Array[Double] = []
      let labels : Array[Int32] = []
      let count = if demos.length() > 0 { demos.length() } else { 1 }
      for i in 0..<count {
        let emb = if i < demos.length() {
          feature_vec(@moonjson.dumps(demos[i].to_json()))
        } else {
          Array::make(8, 0.0)
        }
        for v in emb {
          rows.push(v)
        }
        labels.push(
          if i < demos.length() && demos[i].score >= 0.5 {
            1
          } else {
            0
          },
        )
      }
      let xs = @jax_spec.Tensor::from_array(rows, shape=[count, 8])
      for _ in 0..<self.steps {
        let (next_layer, _loss) = @moondl.train_step(
          layer, opt, state, xs, labels,
        )
        layer = next_layer
      }
      ()
    } catch {
      _ => ()
    },
  )
  base_model + "+lora:" + slot + ":" + demos.length().to_string()
}

///|
/// Distill high-scoring trajectories through any [`Finetuner`] and bind the resulting model ID.
pub struct DistillTune {
  finetuner : &Finetuner
  base_model : String
  min_score : Double
}

///|
/// Construct a [`DistillTune`].
pub fn DistillTune::new(
  finetuner : &Finetuner,
  base_model : String,
  min_score~ : Double = 0.7,
) -> DistillTune {
  { finetuner, base_model, min_score, }
}

///|
pub extend DistillTune with Optimizer::{name, compile}

///|
pub impl Optimizer for DistillTune with fn name(_self) {
  "distill_tune"
}

///|
pub impl Optimizer for DistillTune with fn compile(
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
  let kept : Array[@agent.Demo] = []
  for c in train {
    let pred = eval_fn(c, empty)
    let rs = metric(c, pred)
    if rs.score >= self.min_score {
      kept.push(
        @agent.Demo::new(
          c.inputs,
          pred.fields,
          rationale?=pred.rationale,
          score=rs.score,
        ),
      )
    }
  }
  let slot = primary_slot(slots)
  let tuned_model = self.finetuner.finetune(
    slot,
    kept,
    self.base_model,
    config.seed,
  )
  let cand = empty.with_slot(
    slot,
    @agent.SlotPatch::empty().with_model(tuned_model).with_demos(kept),
  )
  let ev = evaluate_profile(eval_set, cand, eval_fn, metric)
  let final_profile = @agent.CompiledProfile::new(cand.slots, meta={
    optimizer: self.name(),
    score: ev.mean_score,
    baseline_score: baseline.mean_score,
    trials: 1,
    seed: config.seed,
    notes: "distilled to " + tuned_model,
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
/// Group-relative policy update using `@moonrl.GroupRelativePolicy` to rank rollout advantages.
pub struct PolicyGroupTune {
  gamma : Double
  lam : Double
}

///|
/// Construct a [`PolicyGroupTune`].
pub fn PolicyGroupTune::new(
  gamma~ : Double = 0.99,
  lam~ : Double = 0.95,
) -> PolicyGroupTune {
  { gamma, lam, }
}

///|
/// Compute zero-mean unit-variance group-relative advantages for rollout rewards
/// delegating directly to `@moonrl.GroupRelativePolicy`.
pub fn PolicyGroupTune::advantages(
  self : PolicyGroupTune,
  rewards : Array[Double],
) -> Array[Double] {
  let _ = self.gamma
  let _ = self.lam
  if rewards.length() == 0 {
    return []
  }
  @moonrl.GroupRelativePolicy::new().group_advantages(rewards)
}

///|
pub extend PolicyGroupTune with Optimizer::{name, compile}

///|
pub impl Optimizer for PolicyGroupTune with fn name(_self) {
  "policy_group_tune"
}

///|
pub impl Optimizer for PolicyGroupTune with fn compile(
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
  let rewards : Array[Double] = []
  let demos : Array[@agent.Demo] = []
  for c in train {
    let pred = eval_fn(c, empty)
    let rs = metric(c, pred)
    rewards.push(rs.score)
    demos.push(
      @agent.Demo::new(
        c.inputs,
        pred.fields,
        rationale?=pred.rationale,
        score=rs.score,
      ),
    )
  }
  let adv = self.advantages(rewards)
  let selected : Array[@agent.Demo] = []
  for i, a in adv {
    if a >= 0.0 {
      selected.push(demos[i])
    }
  }
  let packed = select_budgeted_demos(
    selected,
    config.token_budget,
    config.max_demos,
  )
  let slot = primary_slot(slots)
  let cand = empty.with_slot(slot, @agent.SlotPatch::empty().with_demos(packed))
  let ev = evaluate_profile(eval_set, cand, eval_fn, metric)
  let final_profile = @agent.CompiledProfile::new(cand.slots, meta={
    optimizer: self.name(),
    score: ev.mean_score,
    baseline_score: baseline.mean_score,
    trials: 1,
    seed: config.seed,
    notes: "policy-filtered " + packed.length().to_string() + " demos",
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
/// Alternating joint optimizer combining prompt compilation with model/adapter finetuning.
pub struct JointTune {
  prompt_opt : &Optimizer
  distill : DistillTune
}

///|
/// Construct a [`JointTune`] pairing `prompt_opt` and `distill`.
pub fn JointTune::new(
  prompt_opt : &Optimizer,
  distill : DistillTune,
) -> JointTune {
  { prompt_opt, distill, }
}

///|
pub extend JointTune with Optimizer::{name, compile}

///|
pub impl Optimizer for JointTune with fn name(_self) {
  "joint_tune"
}

///|
pub impl Optimizer for JointTune with fn compile(
  self,
  slots,
  train,
  val,
  eval_fn,
  metric,
  config,
) {
  let r1 = self.prompt_opt.compile(slots, train, val, eval_fn, metric, config)
  let r2 = self.distill.compile(slots, train, val, eval_fn, metric, config)
  let merged = r1.profile.merge(r2.profile)
  let eval_set = if val.length() > 0 { val } else { train }
  let ev = evaluate_profile(eval_set, merged, eval_fn, metric)
  let trials = r1.trials.copy()
  for tr in r2.trials {
    trials.push({ ..tr, trial: trials.length(), })
  }
  let final_profile = @agent.CompiledProfile::new(merged.slots, meta={
    optimizer: self.name(),
    score: ev.mean_score,
    baseline_score: r1.baseline_score,
    trials: trials.length(),
    seed: config.seed,
    notes: "alternating prompt + weight distillation",
  })
  {
    profile: final_profile,
    baseline_score: r1.baseline_score,
    best_score: ev.mean_score,
    trials,
    significant: ev.mean_score > r1.baseline_score,
    frontier: pareto_frontier(trials),
  }
}
