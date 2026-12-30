///|
/// Convert `tune.EvalCase` items into the shared `@moondata/dataset.CaseDataset`.
pub fn cases_to_case_dataset(cases : Array[EvalCase]) -> @dataset.CaseDataset {
  let items : Array[@dataset.EvalCase] = []
  for c in cases {
    items.push(
      @dataset.EvalCase::new(
        c.id,
        @moonjson.dumps(Json::object(c.inputs)),
        c.expected,
        meta=Map([("context_len", c.context.length().to_string())]),
      ),
    )
  }
  @dataset.CaseDataset::new(items)
}

///|
/// Convert optimizer trial records into the shared `@moondata/dataset.TrajectoryDataset`.
pub fn trials_to_trajectory_dataset(
  trials : Array[TrialRecord],
) -> @dataset.TrajectoryDataset {
  let ep : Array[@dataset.Transition] = []
  for t in trials {
    ep.push(
      @dataset.Transition::new(
        [t.trial.to_double(), t.tokens.to_double()],
        [t.latency_us],
        t.score,
        terminated=false,
      ),
    )
  }
  if ep.length() == 0 {
    @dataset.TrajectoryDataset::new([])
  } else {
    @dataset.TrajectoryDataset::new([ep])
  }
}
