///|
fn main {
  let slots = [
    @moonkoog.TuneSlot::new(
      "qa",
      @moonkoog.SlotKind::Instruction,
      description="Concise question-answering slot",
    ),
  ]
  let cases = [
    @tune.EvalCase::new("c1", Map([("q", Json::string("2+2"))]), "4"),
    @tune.EvalCase::new("c2", Map([("q", Json::string("5*3"))]), "15"),
  ]
  let eval_fn : @tune.ProfileEval = fn(c, profile) {
    let ans = if profile["qa"].demos.length() > 0 {
      c.expected
    } else {
      "unknown"
    }
    @moonkoog.Prediction::new(Map([("answer", Json::string(ans))]), tokens=16)
  }
  let metric : @tune.RichMetric = fn(c, pred) {
    if pred.get_str("answer") == c.expected {
      @tune.RichScore::new(1.0, tokens=pred.tokens)
    } else {
      @tune.RichScore::new(
        0.0,
        feedback="return exact number",
        tokens=pred.tokens,
      )
    }
  }
  let cfg = @tune.TuneConfig::preset(@tune.TuneIntensity::Light)
  let res = @tune.SurrogateTune::new().compile(
    slots, cases, cases, eval_fn, metric, cfg,
  )
  println(
    "baseline=" +
    res.baseline_score.to_string() +
    " best=" +
    res.best_score.to_string(),
  )
  let json = res.profile.save_json()
  let reloaded = @moonkoog.CompiledProfile::load_json(json) catch {
    _ => res.profile
  }
  println("reloaded optimizer=" + reloaded.meta.optimizer)
}
