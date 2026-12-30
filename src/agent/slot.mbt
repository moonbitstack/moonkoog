///|
/// Kind of tunable parameter exposed by a [`TuneSlot`].
#derive(Eq, @debug.Debug)
pub(all) enum SlotKind {
  Instruction
  Demos
  AdapterName
  Temperature
  MaxTokens
  Limit
  ModelId
  PromptTemplate
}

///|
/// Metadata describing one tunable position inside an agent, strategy, middleware, or team.
pub(all) struct TuneSlot {
  path : String
  kind : SlotKind
  description : String
  default_value : String
  spec : SigSpec?
}

///|
/// Declare a tunable slot.
pub fn TuneSlot::new(
  path : String,
  kind : SlotKind,
  description~ : String = "",
  default_value~ : String = "",
  spec? : SigSpec,
) -> TuneSlot {
  { path, kind, description, default_value, spec, }
}

///|
/// Patch applied to one [`TuneSlot`] by a [`CompiledProfile`].
pub(all) struct SlotPatch {
  instruction : String?
  demos : Array[Demo]
  adapter : String?
  temperature : Double?
  max_tokens : Int32?
  limit : Int32?
  model : String?
  meta : Map[String, Json]
}

///|
/// Empty patch leaving the slot untouched.
pub fn SlotPatch::empty() -> SlotPatch {
  {
    instruction: None,
    demos: [],
    adapter: None,
    temperature: None,
    max_tokens: None,
    limit: None,
    model: None,
    meta: Map([]),
  }
}

///|
/// Build a patch carrying an instruction override.
pub fn SlotPatch::with_instruction(
  self : SlotPatch,
  text : String,
) -> SlotPatch {
  { ..self, instruction: Some(text), }
}

///|
/// Build a patch carrying demonstration examples.
pub fn SlotPatch::with_demos(
  self : SlotPatch,
  demos : Array[Demo],
) -> SlotPatch {
  { ..self, demos, }
}

///|
/// Build a patch carrying an adapter selection.
pub fn SlotPatch::with_adapter(self : SlotPatch, name : String) -> SlotPatch {
  { ..self, adapter: Some(name), }
}

///|
/// Build a patch carrying a temperature override.
pub fn SlotPatch::with_temperature(
  self : SlotPatch,
  temp : Double,
) -> SlotPatch {
  { ..self, temperature: Some(temp), }
}

///|
/// Build a patch carrying an integer limit override (e.g. retrieval top-k).
pub fn SlotPatch::with_limit(self : SlotPatch, limit : Int32) -> SlotPatch {
  { ..self, limit: Some(limit), }
}

///|
/// Build a patch carrying a fine-tuned model ID override.
pub fn SlotPatch::with_model(self : SlotPatch, model : String) -> SlotPatch {
  { ..self, model: Some(model), }
}

///|
/// Serialize a slot patch to JSON.
pub fn SlotPatch::to_json(self : SlotPatch) -> Json {
  let obj : Map[String, Json] = Map([
    ("demos", Json::array(self.demos.map(d => d.to_json()))),
    ("meta", Json::object(self.meta)),
  ])
  match self.instruction {
    Some(s) => obj["instruction"] = Json::string(s)
    None => ()
  }
  match self.adapter {
    Some(s) => obj["adapter"] = Json::string(s)
    None => ()
  }
  match self.temperature {
    Some(t) => obj["temperature"] = Json::number(t)
    None => ()
  }
  match self.max_tokens {
    Some(m) => obj["max_tokens"] = Json::number(m.to_double())
    None => ()
  }
  match self.limit {
    Some(l) => obj["limit"] = Json::number(l.to_double())
    None => ()
  }
  match self.model {
    Some(m) => obj["model"] = Json::string(m)
    None => ()
  }
  Json::object(obj)
}

///|
/// Decode a slot patch from JSON.
pub fn SlotPatch::from_json(json : Json) -> SlotPatch raise AgentError {
  guard json is Object(obj) else {
    raise refused_at("SlotPatch::from_json expected an object")
  }
  let demos : Array[Demo] = match obj.get("demos") {
    Some(Array(items)) => items.map(item => Demo::from_json(item))
    _ => []
  }
  let meta = match obj.get("meta") {
    Some(Object(m)) => m
    _ => Map([])
  }
  {
    instruction: match obj.get("instruction") {
      Some(String(s)) => Some(s)
      _ => None
    },
    demos,
    adapter: match obj.get("adapter") {
      Some(String(s)) => Some(s)
      _ => None
    },
    temperature: match obj.get("temperature") {
      Some(Number(n, ..)) => Some(n)
      _ => None
    },
    max_tokens: match obj.get("max_tokens") {
      Some(Number(n, ..)) => Some(n.to_int())
      _ => None
    },
    limit: match obj.get("limit") {
      Some(Number(n, ..)) => Some(n.to_int())
      _ => None
    },
    model: match obj.get("model") {
      Some(String(s)) => Some(s)
      _ => None
    },
    meta,
  }
}

///|
/// One captured execution trace record for a tunable slot.
pub(all) struct SlotTrace {
  slot : String
  inputs : Map[String, Json]
  outputs : Map[String, Json]
  rationale : String?
  tool_calls : Array[String]
  tokens : Int32
  latency_us : Double
  error : String?
}

///|
/// Construct a trace record.
pub fn SlotTrace::new(
  slot : String,
  inputs : Map[String, Json],
  outputs : Map[String, Json],
  rationale? : String,
  tool_calls~ : Array[String] = [],
  tokens~ : Int32 = 0,
  latency_us~ : Double = 0.0,
  error? : String,
) -> SlotTrace {
  { slot, inputs, outputs, rationale, tool_calls, tokens, latency_us, error, }
}

///|
/// Uniform contract implemented by any tunable component (predictor, agent, planner, team, RAG).
pub(open) trait Tunable {
  fn slots(Self) -> Array[TuneSlot]
  fn with_profile(Self, CompiledProfile) -> Self
}

///|
/// Build a [`Refused`] error carrying its callsite location for diagnostics.
#callsite(autofill(loc))
pub fn refused_at(reason : String, loc~ : SourceLoc) -> AgentError {
  Refused(reason=reason + " (at " + loc.to_string() + ")")
}

///|
/// Map an [`AgentError`] into `@moonward.ErrorClass` for retry and circuit-breaker policies.
pub fn AgentError::error_class(self : AgentError) -> @moonward.ErrorClass {
  match self {
    Exhausted(..) => @moonward.ErrorClass::Exceeded
    Refused(..) => @moonward.ErrorClass::Refused
    Engine(_) => @moonward.ErrorClass::Broken
  }
}

///|
/// Resolve request [`Options`] via `@moonknob.Merge` with optional conflict handler.
pub fn Options::resolve(
  config? : Options,
  temperature? : Double,
  max_tokens? : Int32,
  choice? : @moonmuse.ToolChoice,
  stop? : Array[String],
  extra? : Map[String, Json],
  wins~ : @moonknob.Wins = @moonknob.Wins::Extra,
  clash? : @moonknob.OnClash[Options],
) -> Options {
  let base = config.unwrap_or(default_options)
  let m = @moonknob.Merge::new(wins)
  let resolved_temp = match temperature {
    Some(t) => m.pick("temperature", base.temperature, Some(Some(t)))
    None => base.temperature
  }
  let resolved_max = match max_tokens {
    Some(n) => m.pick("max_tokens", base.max_tokens, Some(Some(n)))
    None => base.max_tokens
  }
  let resolved_extra = match extra {
    Some(e) => {
      let out = base.extra.copy()
      for k, v in e {
        out[k] = v
      }
      out
    }
    None => base.extra
  }
  let merged : Options = {
    temperature: resolved_temp,
    max_tokens: resolved_max,
    choice: choice.unwrap_or(base.choice),
    stop: stop.unwrap_or(base.stop),
    extra: resolved_extra,
  }
  match clash {
    Some(on_clash) => m.settle(on_clash, base, merged, "Options::resolve")
    None => merged
  }
}

///|
/// Resolve execution [`Limits`] via `@moonknob.Merge` with optional conflict handler.
pub fn Limits::resolve(
  config? : Limits,
  iterations? : Int32,
  tool_calls? : Int32,
  steps? : Int32,
  wins~ : @moonknob.Wins = @moonknob.Wins::Extra,
  clash? : @moonknob.OnClash[Limits],
) -> Limits {
  let base = config.unwrap_or(default_limits)
  let m = @moonknob.Merge::new(wins)
  let merged : Limits = {
    iterations: m.pick("iterations", base.iterations, iterations),
    tool_calls: m.pick("tool_calls", base.tool_calls, tool_calls),
    steps: m.pick("steps", base.steps, steps),
  }
  match clash {
    Some(on_clash) => m.settle(on_clash, base, merged, "Limits::resolve")
    None => merged
  }
}
