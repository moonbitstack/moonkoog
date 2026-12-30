///|
/// Family 1A: Deterministic few-shot demo sampler using `@moonrand`.
pub struct LabeledFewShot {
  k : Int32
}

///|
/// Construct a [`LabeledFewShot`] selecting up to `k` demonstrations.
pub fn LabeledFewShot::new(k~ : Int32 = 4) -> LabeledFewShot {
  { k, }
}

///|
pub extend LabeledFewShot with Optimizer::{name, compile}

///|
pub impl Optimizer for LabeledFewShot with fn name(_self) {
  "labeled_fewshot"
}

///|
pub impl Optimizer for LabeledFewShot with fn compile(
  self,
  slots,
  train,
  val,
  eval_fn,
  metric,
  config,
) {
  let eval_set = if val.length() > 0 { val } else { train }
  let baseline_profile = @agent.CompiledProfile::empty()
  let baseline = evaluate_profile(eval_set, baseline_profile, eval_fn, metric)
  let rng = @moonrand.seeded(seed_bytes(config.seed))
  let perm = @moonrand.permutation(rng, train.length())
  let limit = if self.k < config.max_demos { self.k } else { config.max_demos }
  let demos : Array[@agent.Demo] = []
  for idx in perm {
    if demos.length() >= limit {
      break
    }
    demos.push(case_to_demo(train[idx]))
  }
  let packed = select_budgeted_demos(demos, config.token_budget, limit)
  let slot = primary_slot(slots)
  let patch = @agent.SlotPatch::empty().with_demos(packed)
  let meta : @agent.CompileMeta = {
    optimizer: self.name(),
    score: 0.0,
    baseline_score: baseline.mean_score,
    trials: 1,
    seed: config.seed,
    notes: "sampled " + packed.length().to_string() + " demos",
  }
  let profile = @agent.CompiledProfile::empty().with_slot(slot, patch)
  let cand = evaluate_profile(eval_set, profile, eval_fn, metric)
  let final_profile = @agent.CompiledProfile::new(profile.slots, meta={
    ..meta,
    score: cand.mean_score,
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
/// Family 1B: Query-adaptive nearest-neighbor demonstration index backed by
/// an injected `&@moonrag.Embedder` and `@moonvec/index.Hnsw`.
pub struct KnnFewShot {
  k : Int32
  demos : Array[@agent.Demo]
  embedder : &@moonrag.Embedder
}

///|
/// Construct a [`KnnFewShot`] selector over `demos` using `embedder`.
pub fn KnnFewShot::new(
  embedder : &@moonrag.Embedder,
  k~ : Int32 = 3,
  demos~ : Array[@agent.Demo] = [],
) -> KnnFewShot {
  { k, demos, embedder, }
}

///|
/// Retrieve the `k` nearest demonstrations to `query` via `@moonvec/index.Hnsw`.
pub async fn KnnFewShot::select(
  self : KnnFewShot,
  query : String,
) -> Array[@agent.Demo] {
  if self.demos.length() == 0 || self.k <= 0 {
    return []
  }
  let texts = self.demos.map(d => @moonjson.dumps(Json::object(d.inputs)))
  texts.push(query)
  let vectors = self.embedder.embed(texts)
  if vectors.length() != texts.length() {
    return []
  }
  let index = @vec_index.Hnsw::new()
  for i in 0..<self.demos.length() {
    let _ = index.add(vectors[i])
  }
  let qvec = vectors[self.demos.length()]
  let hits = index.search(qvec, self.k)
  let out : Array[@agent.Demo] = []
  for pair in hits {
    let idx = pair.0
    if idx >= 0 && idx < self.demos.length() {
      out.push(self.demos[idx])
    }
  }
  out
}
