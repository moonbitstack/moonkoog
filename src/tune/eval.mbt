///|
/// Evaluation harness bridging `moonkoog/tune` directly onto `@mooneval` and `@moonopt/mip`.
pub(all) struct EvalSummary {
  mean_score : Double
  total_tokens : Int32
  mean_latency_us : Double
  feedbacks : Array[String]
  report : @mooneval.Report
}

///|
/// Score a candidate `profile` over `cases` and return a `@mooneval.Report` plus aggregate metrics.
pub fn evaluate_profile(
  cases : Array[EvalCase],
  profile : @agent.CompiledProfile,
  eval_fn : ProfileEval,
  metric : RichMetric,
  dataset_name~ : String = "tune",
) -> EvalSummary {
  let rows : Array[@mooneval.EvalRow] = []
  let feedbacks : Array[String] = []
  let mut sum = 0.0
  let mut sq_sum = 0.0
  let mut passed = 0
  let mut total_tokens = 0
  let mut total_lat = 0.0
  for c in cases {
    let pred = eval_fn(c, profile)
    let rs = metric(c, pred)
    sum = sum + rs.score
    sq_sum = sq_sum + rs.score * rs.score
    if rs.score >= 0.5 {
      passed = passed + 1
    }
    let tok = if rs.tokens > 0 { rs.tokens } else { pred.tokens }
    let lat = if rs.latency_us > 0.0 { rs.latency_us } else { pred.latency_us }
    total_tokens = total_tokens + tok
    total_lat = total_lat + lat
    match rs.feedback {
      Some(fb) if fb != "" => feedbacks.push(c.id + ": " + fb)
      _ => ()
    }
    let score : @moontest.Score = {
      name: "reward",
      value: rs.score,
      passed: rs.score >= 0.5,
      reason: rs.feedback,
    }
    rows.push({ case_id: c.id, scores: [score], tokens: tok, latency_us: lat, })
  }
  let count = cases.length()
  let mean = if count > 0 { sum / count.to_double() } else { 0.0 }
  let variance = if count > 1 {
    let v = sq_sum / count.to_double() - mean * mean
    if v > 0.0 {
      v
    } else {
      0.0
    }
  } else {
    0.0
  }
  let pass_rate = if count > 0 {
    passed.to_double() / count.to_double()
  } else {
    0.0
  }
  let report : @mooneval.Report = {
    dataset_name,
    fingerprint: "tune-" + count.to_string(),
    rows,
    summaries: [
      {
        name: "reward",
        count,
        passed,
        pass_rate,
        mean,
        std: @math.pow(variance, 0.5),
      },
    ],
  }
  {
    mean_score: mean,
    total_tokens,
    mean_latency_us: if count > 0 {
      total_lat / count.to_double()
    } else {
      0.0
    },
    feedbacks,
    report,
  }
}

///|
/// Check whether `candidate` significantly improves on `baseline` via `@mooneval.Report::compare`.
pub fn is_significant_gain(
  baseline : @mooneval.Report,
  candidate : @mooneval.Report,
  alpha~ : Double = 0.05,
  min_gain~ : Double = 0.0,
) -> Bool {
  let cmp = baseline.compare(candidate, alpha~) catch { _ => return false }
  match cmp.items {
    [item, ..] =>
      item.mean_delta >= min_gain && (item.improved || min_gain <= 0.0)
    [] => false
  }
}

///|
/// Internal conservative token cost estimate for knapsack packing.
fn demo_cost(demo : @agent.Demo) -> Int32 {
  let s = @moonjson.dumps(demo.to_json())
  let approx = s.length() / 4
  if approx < 1 {
    1
  } else {
    approx
  }
}

///|
/// Select the highest-value subset of `demos` fitting inside `token_budget` using exact
/// 0-1 knapsack MILP via `@moonopt/mip.solve_mip`.
pub fn select_budgeted_demos(
  demos : Array[@agent.Demo],
  token_budget : Int32,
  max_demos : Int32,
) -> Array[@agent.Demo] {
  if demos.length() == 0 || max_demos <= 0 || token_budget <= 0 {
    return []
  }
  let model = @opt_spec.OptModel::new(sense=@opt_spec.Sense::Maximize)
  let token_terms : Array[(Int32, Double)] = []
  let count_terms : Array[(Int32, Double)] = []
  for i, demo in demos {
    let vid = model.add_var(
      "d_" + i.to_string(),
      0.0,
      1.0,
      kind=@opt_spec.VarKind::Binary,
    )
    model.set_obj_coeff(vid, demo.score)
    token_terms.push((vid, demo_cost(demo).to_double()))
    count_terms.push((vid, 1.0))
  }
  model.add_constraint(
    "token_budget",
    token_terms,
    @opt_spec.RelOp::Le,
    token_budget.to_double(),
  )
  model.add_constraint(
    "demo_count",
    count_terms,
    @opt_spec.RelOp::Le,
    max_demos.to_double(),
  )
  let solved = @mip.solve_mip(model, max_nodes=256)
  let chosen : Array[@agent.Demo] = []
  for i, demo in demos {
    if i < solved.x.length() && solved.x[i] >= 0.5 {
      chosen.push(demo)
    }
  }
  if chosen.length() > 0 {
    return chosen
  }
  // Safe fallback if solver returned empty on tight budgets: pick highest-scoring demo that fits.
  let sorted = demos.copy()
  sorted.sort_by(fn(a, b) { b.score.compare(a.score) })
  let mut used = 0
  for d in sorted {
    let cost = demo_cost(d)
    if chosen.length() < max_demos && used + cost <= token_budget {
      chosen.push(d)
      used = used + cost
    }
  }
  chosen
}

///|
/// Convert an [`EvalCase`] into a [`@agent.Demo`] carrying its expected answer.
pub fn case_to_demo(c : EvalCase, score~ : Double = 1.0) -> @agent.Demo {
  @agent.Demo::new(
    c.inputs,
    Map([("answer", Json::string(c.expected))]),
    score~,
  )
}

///|
/// Incremental feedback compilation loop: evaluates `baseline`, compiles a
/// candidate profile over `baseline_cases + feedback_cases`, and promotes the
/// candidate only if it passes non-regression on `golden_cases`.
pub fn compile_from_feedback(
  baseline : @agent.CompiledProfile,
  feedback_cases : Array[EvalCase],
  golden_cases : Array[EvalCase],
  compile_fn : (Array[EvalCase], @agent.CompiledProfile) -> @agent.CompiledProfile,
  eval_fn : ProfileEval,
  metric : RichMetric,
) -> (@agent.CompiledProfile, Bool) {
  if feedback_cases.length() == 0 {
    return (baseline, false)
  }
  let candidate = compile_fn(feedback_cases, baseline)
  if golden_cases.length() == 0 {
    return (candidate, true)
  }
  let base_sum = evaluate_profile(
    golden_cases,
    baseline,
    eval_fn,
    metric,
    dataset_name="golden_base",
  )
  let cand_sum = evaluate_profile(
    golden_cases,
    candidate,
    eval_fn,
    metric,
    dataset_name="golden_cand",
  )
  let accepted = cand_sum.mean_score >= base_sum.mean_score
  if accepted {
    (candidate, true)
  } else {
    (baseline, false)
  }
}
