///|
/// Differentiable prompt/instruction variable updated during [`TextGradTune`].
pub(all) struct TextVariable {
  slot : String
  value : String
  gradients : Array[String]
}

///|
/// Construct a [`TextVariable`].
pub fn TextVariable::new(
  slot : String,
  value : String,
  gradients~ : Array[String] = [],
) -> TextVariable {
  { slot, value, gradients, }
}

///|
/// Natural-language loss signal produced by evaluating a multi-slot trace.
pub(all) struct TextLoss {
  score : Double
  critique : String
}

///|
/// Construct a [`TextLoss`].
pub fn TextLoss::new(score : Double, critique : String) -> TextLoss {
  { score, critique, }
}

///|
/// Propagate natural-language gradients backwards through `vars` in reverse topological order.
pub fn textual_backward(
  vars : Array[TextVariable],
  loss : TextLoss,
) -> Array[TextVariable] {
  if loss.critique == "" {
    return vars.copy()
  }
  let out : Array[TextVariable] = []
  let n = vars.length()
  let mut i = 0
  while i < n {
    let v = vars[i]
    let grads = v.gradients.copy()
    let depth = n - 1 - i
    let tag = if depth == 0 {
      "output"
    } else {
      "upstream-" + depth.to_string()
    }
    grads.push("[" + tag + "] " + loss.critique)
    out.push({ ..v, gradients: grads, })
    i = i + 1
  }
  out
}

///|
/// Apply accumulated textual gradients with bounded momentum history.
pub fn textual_step(
  vars : Array[TextVariable],
  momentum~ : Int32 = 3,
) -> Array[TextVariable] {
  let cap = if momentum > 0 { momentum } else { 1 }
  vars.map(v => {
    if v.gradients.length() == 0 {
      return v
    }
    let start = if v.gradients.length() > cap {
      v.gradients.length() - cap
    } else {
      0
    }
    let kept : Array[String] = []
    for i = start; i < v.gradients.length(); i = i + 1 {
      kept.push(v.gradients[i])
    }
    let next_val = if v.value == "" {
      kept.join("\n")
    } else {
      v.value + "\nRefinements:\n- " + kept.join("\n- ")
    }
    { slot: v.slot, value: next_val, gradients: kept, }
  })
}

///|
/// TextGrad textual backpropagation optimizer across one or more ordered slots.
pub struct TextGradTune {
  steps : Int32
  momentum : Int32
}

///|
/// Construct a [`TextGradTune`].
pub fn TextGradTune::new(
  steps~ : Int32 = 3,
  momentum~ : Int32 = 3,
) -> TextGradTune {
  { steps, momentum, }
}

///|
pub extend TextGradTune with Optimizer::{name, compile}

///|
pub impl Optimizer for TextGradTune with fn name(_self) {
  "textgrad"
}

///|
pub impl Optimizer for TextGradTune with fn compile(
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
  let mut vars : Array[TextVariable] = if slots.length() > 0 {
    slots.map(s => TextVariable::new(s.path, s.default_value))
  } else {
    [TextVariable::new("agent", "")]
  }
  let mut best_profile = empty
  let mut best_eval = baseline
  let trials : Array[TrialRecord] = []
  let rounds = if self.steps < config.max_trials {
    self.steps
  } else {
    config.max_trials
  }
  for t in 0..<rounds {
    let mut prof = empty
    for v in vars {
      prof = prof.with_slot(
        v.slot,
        @agent.SlotPatch::empty().with_instruction(v.value),
      )
    }
    let train_ev = evaluate_profile(train, prof, eval_fn, metric)
    let critique = if train_ev.feedbacks.length() > 0 {
      train_ev.feedbacks[0]
    } else {
      "Verify all constraints before answering."
    }
    vars = textual_backward(vars, TextLoss::new(train_ev.mean_score, critique))
    vars = textual_step(vars, momentum=self.momentum)
    let mut cand = empty
    for v in vars {
      cand = cand.with_slot(
        v.slot,
        @agent.SlotPatch::empty().with_instruction(v.value),
      )
    }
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
  let final_profile = @agent.CompiledProfile::new(best_profile.slots, meta={
    optimizer: self.name(),
    score: best_eval.mean_score,
    baseline_score: baseline.mean_score,
    trials: trials.length(),
    seed: config.seed,
    notes: "textgrad " + trials.length().to_string() + " backward steps",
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
    frontier: pareto_frontier(trials),
  }
}
