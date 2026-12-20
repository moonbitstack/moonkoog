///|
/// Sandbox code runner consumed by [`program_of_thought`].
pub(open) trait CodeRunner {
  async fn run(Self, String) -> Result[String, String]
}

///|
/// Inject a deterministic `rollout_id` derived from `seed` and `rollout` into `Request.extra`
/// so multi-sample calls bypass response caches while staying reproducible for the same seed.
pub fn rollout_extra(
  base : Map[String, Json],
  seed : Bytes,
  rollout : Int32,
) -> Map[String, Json] {
  let tag = Bytes::make(seed.length() + 4, b'\x00')
  let buf = Array::make(seed.length() + 4, b'\x00')
  for i in 0..<seed.length() {
    buf[i] = seed[i]
  }
  buf[seed.length()] = (rollout & 0xFF).to_byte()
  buf[seed.length() + 1] = ((rollout >> 8) & 0xFF).to_byte()
  buf[seed.length() + 2] = ((rollout >> 16) & 0xFF).to_byte()
  buf[seed.length() + 3] = ((rollout >> 24) & 0xFF).to_byte()
  ignore(tag)
  let rng = @moonrand.seeded(Bytes::from_array(buf))
  let id = @moonrand.getrandbits(rng, 64)
  let out = base.copy()
  out["rollout_id"] = Json::string(id.to_string())
  out
}

///|
/// Single signature prediction call through the chosen [`Adapter`].
pub async fn predict(
  provider : &@moonmuse.Provider,
  model : String,
  sig : SigSpec,
  inputs : Map[String, Json],
  adapter~ : &Adapter = ChatAdapter::new(),
  demos~ : Array[Demo] = [],
  instructions? : String,
  feedback? : String,
  options~ : Options = default_options,
) -> Prediction raise AgentError {
  let request = adapter.format_request(
    model,
    sig,
    inputs,
    demos~,
    instructions?,
    feedback?,
    options~,
  )
  let reply = provider.chat(request) catch {
    error => raise refused_at("predict failed: " + error_text(error))
  }
  adapter.parse_reply(sig, reply)
}

///|
/// Chain-of-thought prediction: guarantees a rationale field exists on the signature before calling [`predict`].
pub async fn chain_of_thought(
  provider : &@moonmuse.Provider,
  model : String,
  sig : SigSpec,
  inputs : Map[String, Json],
  adapter~ : &Adapter = ChatAdapter::new(),
  demos~ : Array[Demo] = [],
  instructions? : String,
  feedback? : String,
  options~ : Options = default_options,
) -> Prediction raise AgentError {
  predict(
    provider,
    model,
    sig.with_rationale(),
    inputs,
    adapter~,
    demos~,
    instructions?,
    feedback?,
    options~,
  )
}

///|
/// Program-of-thought: ask the model for code, execute it with `runner`, and retry with error feedback.
pub async fn program_of_thought(
  provider : &@moonmuse.Provider,
  model : String,
  sig : SigSpec,
  inputs : Map[String, Json],
  runner : &CodeRunner,
  max_steps~ : Int32 = 3,
  adapter~ : &Adapter = XmlAdapter::new(),
  demos~ : Array[Demo] = [],
  options~ : Options = default_options,
) -> Prediction raise AgentError {
  let code_sig = sig
    .with_rationale()
    .with_instructions(
      sig.instructions +
      "\nWrite executable code in the `code` field to compute the answer.",
    )
  let with_code = if code_sig.fields.any(f => f.name == "code") {
    code_sig
  } else {
    {
      ..code_sig,
      fields: [..code_sig.fields, FieldSpec::new("code", Output, media=Code)],
    }
  }
  let mut fb : String? = None
  let mut last : Prediction? = None
  let rounds = if max_steps > 0 { max_steps } else { 1 }
  for _ in 0..<rounds {
    let pred = predict(
      provider,
      model,
      with_code,
      inputs,
      adapter~,
      demos~,
      feedback?=fb,
      options~,
    )
    let code = pred.get_str("code")
    let ran = runner.run(code) catch { err => Err(error_text(err)) }
    match ran {
      Ok(stdout) => {
        let out_name = match sig.outputs() {
          [first, ..] => first.name
          [] => "answer"
        }
        return pred
          .with_field(out_name, Json::string(stdout.trim().to_owned()))
          .with_field("stdout", Json::string(stdout))
      }
      Err(err) => {
        last = Some(pred)
        fb = Some("Execution failed:\n" + err + "\nFix the code and retry.")
      }
    }
  }
  match last {
    Some(p) => p
    None => raise refused_at("program_of_thought produced no predictions")
  }
}

///|
/// Evaluate signature-declared constraints against a prediction, returning combined score & feedback.
fn evaluate_constraints(
  sig : SigSpec,
  pred : Prediction,
  reward : RewardFn,
) -> (Double, String?) {
  let (base_score, base_fb) = reward(pred)
  let issues : Array[String] = []
  match base_fb {
    Some(s) if s != "" => issues.push(s)
    _ => ()
  }
  let mut ok_count = 0
  for c in sig.constraints {
    if (c.check)(pred) {
      ok_count = ok_count + 1
    } else {
      issues.push("[" + c.name + "] " + c.feedback)
    }
  }
  let score = if sig.constraints.length() == 0 {
    base_score
  } else {
    base_score * (ok_count.to_double() / sig.constraints.length().to_double())
  }
  (score, if issues.length() == 0 { None } else { Some(issues.join("; ")) })
}

///|
/// Sample `n` independent candidates with deterministic `rollout_id`s and return the highest-scoring one.
pub async fn best_of_n(
  provider : &@moonmuse.Provider,
  model : String,
  sig : SigSpec,
  inputs : Map[String, Json],
  n : Int32,
  reward : RewardFn,
  seed~ : Bytes = b"moonkoog-best-of-n",
  adapter~ : &Adapter = ChatAdapter::new(),
  demos~ : Array[Demo] = [],
  instructions? : String,
  threshold~ : Double = 1.0,
  options~ : Options = default_options,
) -> Prediction raise AgentError {
  let rounds = if n > 0 { n } else { 1 }
  let mut best : Prediction? = None
  let mut best_score = -1.0e30
  for i in 0..<rounds {
    let extra = rollout_extra(options.extra, seed, i)
    let opts = { ..options, extra, }
    let pred = predict(
      provider,
      model,
      sig,
      inputs,
      adapter~,
      demos~,
      instructions?,
      options=opts,
    )
    let (score, _fb) = evaluate_constraints(sig, pred, reward)
    if score > best_score {
      best = Some(pred)
      best_score = score
    }
    if score >= threshold {
      return pred
    }
  }
  match best {
    Some(p) => p
    None => raise refused_at("best_of_n produced no candidates")
  }
}

///|
/// Iteratively generate and refine up to `n` rounds, feeding reward and constraint diagnostics
/// back into the next request until `threshold` is met.
pub async fn refine(
  provider : &@moonmuse.Provider,
  model : String,
  sig : SigSpec,
  inputs : Map[String, Json],
  n : Int32,
  reward : RewardFn,
  seed~ : Bytes = b"moonkoog-refine",
  adapter~ : &Adapter = ChatAdapter::new(),
  demos~ : Array[Demo] = [],
  instructions? : String,
  threshold~ : Double = 1.0,
  options~ : Options = default_options,
) -> Prediction raise AgentError {
  let rounds = if n > 0 { n } else { 1 }
  let mut best : Prediction? = None
  let mut best_score = -1.0e30
  let mut fb : String? = None
  for i in 0..<rounds {
    let extra = rollout_extra(options.extra, seed, i)
    let opts = { ..options, extra, }
    let pred = predict(
      provider,
      model,
      sig,
      inputs,
      adapter~,
      demos~,
      instructions?,
      feedback?=fb,
      options=opts,
    )
    let (score, next_fb) = evaluate_constraints(sig, pred, reward)
    if score > best_score {
      best = Some(pred)
      best_score = score
    }
    if score >= threshold {
      return pred
    }
    fb = next_fb
  }
  match best {
    Some(p) => p
    None => raise refused_at("refine produced no candidates")
  }
}

///|
/// Synthesize a final prediction by comparing multiple candidate completions side by side.
pub async fn multi_chain_comparison(
  provider : &@moonmuse.Provider,
  model : String,
  sig : SigSpec,
  inputs : Map[String, Json],
  candidates : Array[Prediction],
  adapter~ : &Adapter = ChatAdapter::new(),
  options~ : Options = default_options,
) -> Prediction raise AgentError {
  let listing = StringBuilder()
  for idx, c in candidates {
    listing.write_string(
      "Attempt " +
      (idx + 1).to_string() +
      ": " +
      @moonjson.dumps(c.to_json()) +
      "\n",
    )
  }
  let merged = inputs.copy()
  merged["attempts"] = Json::string(listing.to_string())
  let compare_sig = {
    ..sig.with_rationale(),
    fields: [
      ..sig.with_rationale().fields,
      FieldSpec::new(
        "attempts",
        Input,
        description="Candidate answers to compare",
      ),
    ],
    instructions: sig.instructions +
    "\nCompare the candidate attempts carefully and synthesize the best answer.",
  }
  predict(provider, model, compare_sig, merged, adapter~, options~)
}

///|
/// Run `f` across `items` in bounded concurrent batches using `@async.with_task_group`.
pub async fn[T, R] parallel_batch(
  items : ArrayView[T],
  f : async (T) -> R raise AgentError,
  concurrency~ : Int32 = 4,
) -> Array[R] raise AgentError {
  let limit = if concurrency > 0 { concurrency } else { 1 }
  let out : Array[R?] = Array::make(items.length(), None)
  let first_err : @ref.Ref[AgentError?] = @ref.Ref(None)
  let mut start = 0
  while start < items.length() {
    let end = if start + limit < items.length() {
      start + limit
    } else {
      items.length()
    }
    let slice_start = start
    let slice_end = end
    @async.with_task_group(fn(group) {
      for i in slice_start..<slice_end {
        let item = items[i]
        group.spawn_bg(async fn() {
          let res = Ok(f(item)) catch { err => Err(err) }
          match res {
            Ok(v) => out[i] = Some(v)
            Err(e) => if first_err.val is None { first_err.val = Some(e) }
          }
        })
      }
    }) catch {
      err =>
        if first_err.val is None {
          first_err.val = Some(
            refused_at("parallel_batch failed: " + error_text(err)),
          )
        }
    }
    if first_err.val is Some(e) {
      raise e
    }
    start = end
  }
  let results : Array[R] = []
  for slot in out {
    match slot {
      Some(v) => results.push(v)
      None => raise refused_at("parallel_batch missed an item result")
    }
  }
  results
}
