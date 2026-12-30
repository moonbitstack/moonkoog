///|
/// The request settings every call from this agent carries. The provider's own defaults apply
/// to anything left unset, so an empty record means "let the model decide".
pub(all) struct Options {
  temperature : Double?
  max_tokens : Int32?
  choice : @moonmuse.ToolChoice
  stop : Array[String]
  extra : Map[String, Json]
}

///|
/// Nothing pinned: the provider's defaults, tools left to the model's judgement, no stop
/// sequences.
pub let default_options : Options = {
  temperature: None,
  max_tokens: None,
  choice: @moonmuse.ToolChoice::Auto,
  stop: [],
  extra: Map([]),
}

///|
/// What a run may spend. `iterations` counts model calls, `tool_calls` counts executions, and
/// `steps` bounds the graph walk itself so a strategy that loops on its own still terminates.
///
/// The numbers follow the agent frameworks this one is built for: 50 model calls is the cap
/// their default agent uses, and a thousand node visits is the walk limit a compiled graph
/// gets. Raise them for a run that legitimately needs more, lower them in a test.
pub(all) struct Limits {
  iterations : Int32
  tool_calls : Int32
  steps : Int32
}

///|
/// The default caps.
pub let default_limits : Limits = {
  iterations: 50,
  tool_calls: 200,
  steps: 1000,
}

///|
/// The caps of a plain agent: [`default_limits`].
pub fn Limits::new() -> Limits {
  default_limits
}

///|
/// A copy with the model-call cap replaced.
pub fn Limits::with_iterations(self : Limits, iterations : Int32) -> Limits {
  { ..self, iterations, }
}

///|
/// A copy with the tool-call cap replaced.
pub fn Limits::with_tool_calls(self : Limits, tool_calls : Int32) -> Limits {
  { ..self, tool_calls, }
}

///|
/// A copy with the walk cap replaced.
pub fn Limits::with_steps(self : Limits, steps : Int32) -> Limits {
  { ..self, steps, }
}

///|
/// Ask the model for an object that matches `schema`, in a call that advertises a single
/// tool of that shape. The model's answer is the tool call's arguments, which is how a
/// provider without a `response_format` field can still be held to a schema.
pub(all) struct Structured {
  name : String
  schema : Json
}

///|
/// A structured-output request named `name`, validated against `schema`.
pub fn Structured::new(name : String, schema : Json) -> Structured {
  { name, schema, }
}

///|
/// Merge two JSON-valued option maps according to `@moonknob.Wins`.
fn merge_extra_map(
  base : Map[String, Json],
  extra : Map[String, Json],
  wins : @moonknob.Wins,
) -> Map[String, Json] {
  let out = base.copy()
  for k, v in extra {
    match (wins, out.get(k)) {
      (@moonknob.Wins::Base, Some(_)) => ()
      _ => out[k] = v
    }
  }
  out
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
  let resolved_choice = m.pick("choice", base.choice, choice)
  let resolved_stop = m.pick("stop", base.stop, stop)
  let resolved_extra = match extra {
    Some(e) => merge_extra_map(base.extra, e, wins)
    None => base.extra
  }
  let merged : Options = {
    temperature: resolved_temp,
    max_tokens: resolved_max,
    choice: resolved_choice,
    stop: resolved_stop,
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

///|
/// Resolve an [`AgentConfig`] via `@moonknob.Merge` with optional conflict handler.
pub fn AgentConfig::resolve(
  config? : AgentConfig,
  name? : String,
  model? : String,
  instructions? : String,
  options? : Options,
  limits? : Limits,
  wins~ : @moonknob.Wins = @moonknob.Wins::Extra,
  clash? : @moonknob.OnClash[AgentConfig],
) -> AgentConfig {
  let base = match config {
    Some(c) => c
    None => AgentConfig::new(model.unwrap_or(""))
  }
  let m = @moonknob.Merge::new(wins)
  let resolved_name = m.pick("name", base.name, name)
  let resolved_model = m.pick("model", base.model, model)
  let resolved_instructions = match instructions {
    Some(inst) => m.pick("instructions", base.instructions, Some(Some(inst)))
    None => base.instructions
  }
  let resolved_options = match options {
    Some(opt) =>
      match wins {
        @moonknob.Wins::Base => base.options
        @moonknob.Wins::Extra => opt
      }
    None => base.options
  }
  let resolved_limits = match limits {
    Some(lim) =>
      match wins {
        @moonknob.Wins::Base => base.limits
        @moonknob.Wins::Extra => lim
      }
    None => base.limits
  }
  let merged : AgentConfig = {
    ..base,
    name: resolved_name,
    model: resolved_model,
    instructions: resolved_instructions,
    options: resolved_options,
    limits: resolved_limits,
  }
  match clash {
    Some(on_clash) => m.settle(on_clash, base, merged, "AgentConfig::resolve")
    None => merged
  }
}
