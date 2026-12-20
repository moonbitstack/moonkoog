///|
/// Preset tuning budget controlling trial count, demo capacity, and search depth.
#derive(Eq, @debug.Debug)
pub(all) enum TuneIntensity {
  Light
  Medium
  Heavy
}

///|
/// Configuration shared across all six optimizer families.
pub(all) struct TuneConfig {
  intensity : TuneIntensity
  max_trials : Int32
  max_demos : Int32
  concurrency : Int32
  token_budget : Int32
  seed : UInt64
  alpha : Double
  min_gain : Double
}

///|
/// Preset defaults for `intensity`.
pub fn TuneConfig::preset(intensity : TuneIntensity) -> TuneConfig {
  match intensity {
    Light =>
      {
        intensity,
        max_trials: 4,
        max_demos: 3,
        concurrency: 2,
        token_budget: 2048,
        seed: 42UL,
        alpha: 0.05,
        min_gain: 0.0,
      }
    Medium =>
      {
        intensity,
        max_trials: 12,
        max_demos: 6,
        concurrency: 4,
        token_budget: 4096,
        seed: 42UL,
        alpha: 0.05,
        min_gain: 0.01,
      }
    Heavy =>
      {
        intensity,
        max_trials: 32,
        max_demos: 12,
        concurrency: 8,
        token_budget: 8192,
        seed: 42UL,
        alpha: 0.05,
        min_gain: 0.02,
      }
  }
}

///|
/// Default medium configuration.
pub fn TuneConfig::new() -> TuneConfig {
  TuneConfig::preset(Light)
}

///|
/// Resolve overrides via `@moonknob.Merge`.
pub fn TuneConfig::resolve(
  config? : TuneConfig,
  max_trials? : Int32,
  max_demos? : Int32,
  concurrency? : Int32,
  token_budget? : Int32,
  seed? : UInt64,
  alpha? : Double,
  min_gain? : Double,
  wins~ : @moonknob.Wins = @moonknob.Wins::Extra,
) -> TuneConfig {
  let base = config.unwrap_or(TuneConfig::new())
  let m = @moonknob.Merge::new(wins)
  {
    intensity: base.intensity,
    max_trials: m.pick("max_trials", base.max_trials, max_trials),
    max_demos: m.pick("max_demos", base.max_demos, max_demos),
    concurrency: m.pick("concurrency", base.concurrency, concurrency),
    token_budget: m.pick("token_budget", base.token_budget, token_budget),
    seed: m.pick("seed", base.seed, seed),
    alpha: m.pick("alpha", base.alpha, alpha),
    min_gain: m.pick("min_gain", base.min_gain, min_gain),
  }
}

///|
/// Evaluation output combining scalar score, optional natural-language feedback, and cost.
pub(all) struct RichScore {
  score : Double
  feedback : String?
  tokens : Int32
  latency_us : Double
}

///|
/// Build a [`RichScore`].
pub fn RichScore::new(
  score : Double,
  feedback? : String,
  tokens~ : Int32 = 0,
  latency_us~ : Double = 0.0,
) -> RichScore {
  { score, feedback, tokens, latency_us, }
}

///|
/// Metric producing both a scalar score and optional diagnostic text.
pub type RichMetric = (EvalCase, @agent.Prediction) -> RichScore

///|
/// One evaluated training/validation example.
pub(all) struct EvalCase {
  id : String
  inputs : Map[String, Json]
  expected : String
  context : Array[String]
}

///|
/// Construct an [`EvalCase`].
pub fn EvalCase::new(
  id : String,
  inputs : Map[String, Json],
  expected : String,
  context~ : Array[String] = [],
) -> EvalCase {
  { id, inputs, expected, context, }
}

///|
/// Convert to `@mooneval.Case`.
pub fn EvalCase::to_mooneval(self : EvalCase) -> @mooneval.Case {
  @mooneval.Case::new(
    self.id,
    Json::object(self.inputs),
    expected=Json::string(self.expected),
    context=self.context,
  )
}

///|
/// Recorded history entry emitted by any optimizer trial.
pub(all) struct TrialRecord {
  trial : Int32
  profile : @agent.CompiledProfile
  score : Double
  tokens : Int32
  latency_us : Double
  pareto_rank : Int32
}

///|
/// Final artifact returned by any [`Optimizer`].
pub(all) struct CompileResult {
  profile : @agent.CompiledProfile
  baseline_score : Double
  best_score : Double
  trials : Array[TrialRecord]
  significant : Bool
  frontier : Array[TrialRecord]
}

///|
/// Evaluation callback executed on a candidate profile.
pub type ProfileEval = (EvalCase, @agent.CompiledProfile) -> @agent.Prediction

///|
/// Uniform optimizer contract across all six families and user extensions.
pub(open) trait Optimizer {
  fn name(Self) -> String
  fn compile(
    Self,
    slots : Array[@agent.TuneSlot],
    train : Array[EvalCase],
    val : Array[EvalCase],
    eval_fn : ProfileEval,
    metric : RichMetric,
    config : TuneConfig,
  ) -> CompileResult
}

///|
/// Uniform finetuner contract for weight/adapter updates (remote or local `@moondl`).
pub(open) trait Finetuner {
  fn name(Self) -> String
  fn finetune(
    Self,
    slot : String,
    demos : Array[@agent.Demo],
    base_model : String,
    seed : UInt64,
  ) -> String
}

///|
/// Wrapper enabling user-defined optimizers to plug into the uniform [`Optimizer`] contract.
pub struct CustomOptimizer {
  inner : &Optimizer
}

///|
/// Wrap a user-supplied [`Optimizer`].
pub fn CustomOptimizer::new(inner : &Optimizer) -> CustomOptimizer {
  { inner, }
}

///|
pub extend CustomOptimizer with Optimizer::{name, compile}

///|
pub impl Optimizer for CustomOptimizer with fn name(self) {
  self.inner.name()
}

///|
pub impl Optimizer for CustomOptimizer with fn compile(
  self,
  slots,
  train,
  val,
  eval_fn,
  metric,
  config,
) {
  self.inner.compile(slots, train, val, eval_fn, metric, config)
}

///|
/// Wrapper enabling user-defined finetuners to plug into the uniform [`Finetuner`] contract.
pub struct CustomFinetuner {
  inner : &Finetuner
}

///|
/// Wrap a user-supplied [`Finetuner`].
pub fn CustomFinetuner::new(inner : &Finetuner) -> CustomFinetuner {
  { inner, }
}

///|
pub extend CustomFinetuner with Finetuner::{name, finetune}

///|
pub impl Finetuner for CustomFinetuner with fn name(self) {
  self.inner.name()
}

///|
pub impl Finetuner for CustomFinetuner with fn finetune(
  self,
  slot,
  demos,
  base_model,
  seed,
) {
  self.inner.finetune(slot, demos, base_model, seed)
}

///|
/// Turn a `UInt64` seed into deterministic bytes for `@moonrand.seeded`.
pub fn seed_bytes(seed : UInt64) -> Bytes {
  let out = Array::make(32, b'\x00')
  let mut x = seed
  for i in 0..<8 {
    out[i] = (x & 0xFFUL).to_byte()
    out[i + 8] = ((x ^ 0xA5A5A5A5A5A5A5A5UL) & 0xFFUL).to_byte()
    out[i + 16] = ((x + 0x9E3779B97F4A7C15UL) & 0xFFUL).to_byte()
    out[i + 24] = ((x ^ 0x517CC1B727220A95UL) & 0xFFUL).to_byte()
    x = x >> 8
  }
  Bytes::from_array(out)
}

///|
/// Estimate the prompt token count of a demonstration conservatively.
pub fn estimate_demo_tokens(demo : @agent.Demo) -> Int32 {
  let s = @moonjson.dumps(demo.to_json())
  let approx = s.length() / 4
  if approx < 1 {
    1
  } else {
    approx
  }
}

///|
/// Primary slot path extracted from `slots`, defaulting to `"agent"`.
pub fn primary_slot(slots : Array[@agent.TuneSlot]) -> String {
  match slots {
    [first, ..] => first.path
    [] => "agent"
  }
}
