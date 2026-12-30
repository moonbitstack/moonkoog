///|
fn demo_cases() -> Array[@tune.EvalCase] {
  [
    @tune.EvalCase::new("c1", Map([("question", Json::string("2+2"))]), "4"),
    @tune.EvalCase::new("c2", Map([("question", Json::string("3+5"))]), "8"),
    @tune.EvalCase::new("c3", Map([("question", Json::string("10-3"))]), "7"),
    @tune.EvalCase::new("c4", Map([("question", Json::string("6*2"))]), "12"),
  ]
}

///|
/// Simulated evaluator whose score strictly rises when instructions or demos are attached.
fn mock_eval(
  c : @tune.EvalCase,
  profile : @agent.CompiledProfile,
) -> @agent.Prediction {
  let patch = profile["qa"]
  let has_demos = patch.demos.length() > 0
  let has_inst = match patch.instruction {
    Some(s) => s.length() > 0
    None => false
  }
  let has_model = patch.model is Some(_)
  let ans = if has_demos || has_inst || has_model {
    c.expected
  } else {
    "unknown"
  }
  let tokens = 10 + patch.demos.length() * 8
  @agent.Prediction::new(
    Map([("answer", Json::string(ans))]),
    tokens~,
    latency_us=tokens.to_double() * 2.0,
  )
}

///|
fn exact_metric(
  c : @tune.EvalCase,
  pred : @agent.Prediction,
) -> @tune.RichScore {
  if pred.get_str("answer") == c.expected {
    @tune.RichScore::new(1.0, tokens=pred.tokens, latency_us=pred.latency_us)
  } else {
    @tune.RichScore::new(
      0.0,
      feedback="expected exact numeric answer",
      tokens=pred.tokens,
      latency_us=pred.latency_us,
    )
  }
}

///|
fn qa_slots() -> Array[@agent.TuneSlot] {
  [
    @agent.TuneSlot::new(
      "qa",
      @agent.SlotKind::Instruction,
      description="QA slot",
    ),
  ]
}

///|
test "SigSpec parse, adapters, and zero-tune CompiledProfile roundtrip" {
  let sig = @agent.SigSpec::parse("history, question -> rationale, answer")
  assert_eq(sig.inputs().length(), 2)
  assert_eq(sig.rationales().length(), 1)
  assert_eq(sig.outputs().length(), 1)
  let reply = @moonmuse.Reply::new(
    @moonmuse.Message::assistant(
      "[[ ## rationale ## ]]\n2 plus 2 is 4.\n[[ ## answer ## ]]\n4\n[[ ## completed ## ]]",
    ),
    finish=@moonmuse.Finish::Stop,
  )
  let pred = @agent.ChatAdapter::new().parse_reply(sig, reply)
  assert_eq(pred["answer"], Json::string("4"))
  assert_eq(pred.rationale, Some("2 plus 2 is 4."))

  let xml_reply = @moonmuse.Reply::new(
    @moonmuse.Message::assistant(
      "<rationale>xml step</rationale>\n<answer>42</answer>",
    ),
    finish=@moonmuse.Finish::Stop,
  )
  let xml_pred = @agent.XmlAdapter::new().parse_reply(sig, xml_reply)
  assert_eq(xml_pred.get_str("answer"), "42")

  let profile = @agent.CompiledProfile::empty().with_slot(
    "qa",
    @agent.SlotPatch::empty()
    .with_instruction("Be exact.")
    .with_adapter("xml")
    .with_demos([
      @agent.Demo::new(
        Map([("question", Json::string("1+1"))]),
        Map([("answer", Json::string("2"))]),
        rationale="add",
      ),
    ]),
  )
  let raw = profile.save_json()
  let reloaded = @agent.CompiledProfile::load_json(raw)
  assert_eq(reloaded["qa"].instruction, Some("Be exact."))
  assert_eq(reloaded["qa"].adapter, Some("xml"))
  assert_eq(reloaded["qa"].demos.length(), 1)
}

///|
struct TestEmbedder {}

///|
impl @moonrag.Embedder for TestEmbedder with fn embed(_self, texts) {
  let out : Array[Array[Double]] = []
  for text in texts {
    let vec = Array::make(8, 0.0)
    for i, ch in text {
      let bucket = (ch.to_int() + i) % 8
      vec[bucket] = vec[bucket] + 1.0
    }
    out.push(vec)
  }
  out
}

///|
async test "all optimizer families including KnnFewShot and TextGrad improve score over baseline" {
  let cases = demo_cases()
  let slots = qa_slots()
  let cfg = @tune.TuneConfig::preset(@tune.TuneIntensity::Light)

  // Family 1: LabeledFewShot + KnnFewShot (with @moonrag.Embedder + @moonvec/index.Hnsw)
  let r1 = @tune.LabeledFewShot::new(k=2).compile(
    slots, cases, cases, mock_eval, exact_metric, cfg,
  )
  assert_true(r1.best_score > r1.baseline_score)
  let knn = @tune.KnnFewShot::new(
    TestEmbedder::{ },
    k=2,
    demos=cases.map(c => @tune.case_to_demo(c)),
  )
  assert_eq(knn.select("2+2").length(), 2)

  // Family 2: BootstrapFewShot + BootstrapSearch + RuleInductionTune
  let r2a = @tune.BootstrapFewShot::new(min_score=0.0).compile(
    slots, cases, cases, mock_eval, exact_metric, cfg,
  )
  assert_true(r2a.best_score >= r2a.baseline_score)
  let r2b = @tune.BootstrapSearch::new(candidates=3).compile(
    slots, cases, cases, mock_eval, exact_metric, cfg,
  )
  assert_true(r2b.best_score > r2b.baseline_score)
  let r2c = @tune.RuleInductionTune::new().compile(
    slots, cases, cases, mock_eval, exact_metric, cfg,
  )
  assert_true(r2c.best_score > r2c.baseline_score)

  // Family 3: CoordinateTune + SurrogateTune (Ridge + PSO + MIP knapsack)
  let r3a = @tune.CoordinateTune::new().compile(
    slots, cases, cases, mock_eval, exact_metric, cfg,
  )
  assert_true(r3a.best_score > r3a.baseline_score)
  let r3b = @tune.SurrogateTune::new().compile(
    slots, cases, cases, mock_eval, exact_metric, cfg,
  )
  assert_true(r3b.best_score > r3b.baseline_score)

  // Family 4: IntrospectiveTune + TextGradTune
  let r4 = @tune.IntrospectiveTune::new().compile(
    slots, cases, cases, mock_eval, exact_metric, cfg,
  )
  assert_true(r4.best_score > r4.baseline_score)
  let r4b = @tune.TextGradTune::new(steps=2, momentum=2).compile(
    slots, cases, cases, mock_eval, exact_metric, cfg,
  )
  assert_true(r4b.best_score > r4b.baseline_score)
  assert_eq(r4b.profile.meta.optimizer, "textgrad")

  // Family 5: ParetoReflectiveTune + EnsembleTune
  let r5 = @tune.ParetoReflectiveTune::new(mutations=3).compile(
    slots, cases, cases, mock_eval, exact_metric, cfg,
  )
  assert_true(r5.best_score > r5.baseline_score)
  assert_true(r5.frontier.length() >= 1)
  let merged = @tune.EnsembleTune::new([r1.profile, r5.profile]).merge_best()
  assert_eq(merged.meta.optimizer, "ensemble_tune")

  // Family 6: DistillTune (moondl LoRA) + PolicyGroupTune (moonrl GAE) + JointTune
  let distill = @tune.DistillTune::new(
    @tune.LocalLoraFinetuner::new(),
    "base-llm",
    min_score=0.0,
  )
  let r6a = distill.compile(slots, cases, cases, mock_eval, exact_metric, cfg)
  assert_true(r6a.best_score > r6a.baseline_score)
  let r6b = @tune.PolicyGroupTune::new().compile(
    slots, cases, cases, mock_eval, exact_metric, cfg,
  )
  assert_true(r6b.best_score > r6b.baseline_score)
  let r6c = @tune.JointTune::new(@tune.RuleInductionTune::new(), distill).compile(
    slots, cases, cases, mock_eval, exact_metric, cfg,
  )
  assert_true(r6c.best_score > r6c.baseline_score)
}

///|
test "rollout_extra generates distinct deterministic IDs per rollout index" {
  let id0a = @agent.rollout_extra(Map([]), b"seed-1", 0)["rollout_id"]
  let id0b = @agent.rollout_extra(Map([]), b"seed-1", 0)["rollout_id"]
  let id1 = @agent.rollout_extra(Map([]), b"seed-1", 1)["rollout_id"]
  assert_eq(id0a, id0b)
  assert_not_eq(id0a, id1)
}

///|
test "pareto frontier strictly keeps non-dominated trials" {
  let empty = @agent.CompiledProfile::empty()
  let a : @tune.TrialRecord = {
    trial: 0,
    profile: empty,
    score: 0.9,
    tokens: 40,
    latency_us: 100.0,
    pareto_rank: 0,
  }
  let b : @tune.TrialRecord = {
    trial: 1,
    profile: empty,
    score: 0.6,
    tokens: 80,
    latency_us: 200.0,
    pareto_rank: 0,
  }
  let c : @tune.TrialRecord = {
    trial: 2,
    profile: empty,
    score: 0.7,
    tokens: 20,
    latency_us: 50.0,
    pareto_rank: 0,
  }
  assert_true(@tune.dominates(a, b))
  assert_false(@tune.dominates(b, a))
  let front = @tune.pareto_frontier([a, b, c])
  assert_eq(front.length(), 2)
  assert_true(front.any(r => r.trial == 0))
  assert_true(front.any(r => r.trial == 2))
}

///|
async test "multi-turn moonstate tool graph applies CompiledProfile for uplift" {
  let base_cfg = @agent.AgentConfig::new("fake-model", name="worker")
    .with_instructions("default")
    .with_tools([
      @agent.ToolSpec::new(
        name="lookup",
        description="Look up the canonical answer.",
        run=fn(_args, _ctx) { "42" },
      ),
    ])
  let base_reply = @moonmuse.Reply::new(
    @moonmuse.Message::assistant("wrong"),
    finish=@moonmuse.Finish::Stop,
  )
  let base_agent = @agent.create_agent(@fake.Fake::new([base_reply]), base_cfg)
  let base_ans = base_agent.run("what is the answer?")
  assert_eq(base_ans, "wrong")

  let profile = @agent.CompiledProfile::empty().with_slot(
    "worker",
    @agent.SlotPatch::empty().with_instruction("Always call lookup first."),
  )
  let tuned_cfg = base_cfg.with_profile(profile)
  assert_eq(tuned_cfg.instructions, Some("Always call lookup first."))
  let call_reply = @moonmuse.Reply::new(
    @moonmuse.Message::new(Assistant, [
      @moonmuse.Part::call("call-1", "lookup", Json::object(Map([]))),
    ]),
    finish=@moonmuse.Finish::Calls,
  )
  let final_reply = @moonmuse.Reply::new(
    @moonmuse.Message::assistant("42"),
    finish=@moonmuse.Finish::Stop,
  )
  let tuned_agent = @agent.create_agent(
    @fake.Fake::new([call_reply, final_reply]),
    tuned_cfg,
  )
  let tuned_ans = tuned_agent.run("what is the answer?")
  assert_eq(tuned_ans, "42")
}

///|
test "tune bridges moondata CaseDataset, TrajectoryDataset and GRPO advantages" {
  let cases = demo_cases()
  let ds = @tune.cases_to_case_dataset(cases)
  assert_eq(ds.length(), cases.length())

  let adv = @tune.PolicyGroupTune::new().advantages([1.0, 2.0, 3.0, 4.0])
  let mut sum = 0.0
  for a in adv {
    sum = sum + a
  }
  assert_true(sum.abs() < 1.0e-9)

  let empty = @agent.CompiledProfile::empty()
  let tds = @tune.trials_to_trajectory_dataset([
    {
      trial: 0,
      profile: empty,
      score: 0.5,
      tokens: 10,
      latency_us: 12.0,
      pareto_rank: 0,
    },
    {
      trial: 1,
      profile: empty,
      score: 0.9,
      tokens: 12,
      latency_us: 14.0,
      pareto_rank: 0,
    },
  ])
  assert_eq(tds.transition_count(), 2)
}
