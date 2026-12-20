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
/// Split `tune.EvalCase` items into `(train, val)` folds via `@moondata/split.k_fold`.
pub fn split_cases_kfold(
  cases : Array[EvalCase],
  n_splits~ : Int32 = 3,
  seed~ : UInt64 = 42UL,
) -> Array[(Array[EvalCase], Array[EvalCase])] {
  let folds = @split.k_fold(cases.length(), n_splits~, shuffle=true, seed~) catch {
    _ => return [(cases.copy(), [])]
  }
  let out : Array[(Array[EvalCase], Array[EvalCase])] = []
  for f in folds {
    let tr : Array[EvalCase] = []
    let va : Array[EvalCase] = []
    for i in f.train {
      tr.push(cases[i])
    }
    for i in f.val {
      va.push(cases[i])
    }
    out.push((tr, va))
  }
  out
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
