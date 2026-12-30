///|
/// A tool the model may call and the function behind it. The descriptor is what the model sees;
/// the function is handed the arguments object and the run it belongs to, and returns the text
/// the model reads back.
///
/// The run context is what makes a stateful tool possible — a todo list remembers itself, a
/// retrieval tool can see what the run already looked at — without a second tool interface.
pub(all) struct ToolSpec {
  tool : @moonmuse.Tool
  run : async (Json, RunContext) -> String
}

///|
/// A tool with a JSON-schema descriptor.
pub fn ToolSpec::new(
  name~ : String,
  description~ : String,
  run~ : async (Json, RunContext) -> String,
  schema? : Json,
) -> ToolSpec {
  { tool: @moonmuse.Tool::new(name, description, schema?), run, }
}

///|
/// What a tool hands back to the model, from any value its function returns: the JSON text of the
/// value. A `String` is passed through as it is by the code `#tool` generates, so a tool that
/// answers in prose is not quoted.
pub fn[T : ToJson] tool_result(value : T) -> String {
  @moonjson.dumps(value.to_json())
}

///|
/// A tool whose descriptor is already built.
pub fn ToolSpec::of(
  tool : @moonmuse.Tool,
  run : async (Json, RunContext) -> String,
) -> ToolSpec {
  { tool, run, }
}

///|
/// The tools being collected for an agent: what the config brings, and what each middleware
/// adds when the agent is built.
pub struct Tools {
  mut specs : Array[ToolSpec]
}

///|
/// An empty collection.
pub fn Tools::new() -> Tools {
  { specs: [], }
}

///|
/// Add one, replacing a tool of the same name so a later registration wins.
pub fn Tools::add(self : Tools, spec : ToolSpec) -> Unit {
  let kept = self.specs.filter(existing => existing.tool.name != spec.tool.name)
  self.specs = [..kept, spec]
}

///|
/// Add a tool by name, description and body.
pub fn Tools::register(
  self : Tools,
  name~ : String,
  description~ : String,
  run~ : async (Json, RunContext) -> String,
  schema? : Json,
) -> Unit {
  self.add(ToolSpec::new(name~, description~, run~, schema?))
}

///|
/// The collected tools.
pub fn Tools::specs(self : Tools) -> Array[ToolSpec] {
  self.specs
}

///|
/// Everything an agent is configured with, short of the provider and the checkpoint stores.
///
/// A config is data plus a strategy: copying it and changing one field is how a second agent is
/// made, and the presets are the three shapes a run usually takes.
pub(all) struct AgentConfig {
  name : String
  model : String
  instructions : String?
  tools : Array[ToolSpec]
  options : Options
  limits : Limits
  middleware : Array[&Middleware]
  strategy : Strategy?
  structured : Structured?
  sig : SigSpec?
  adapter : &Adapter?
  profile : CompiledProfile?
  events : EventHandler
  exit_tool : String?
  missing_tools : MissingTools
  nodes : Map[String, NodeFn]
}

///|
/// A config for `model` that runs the single-run loop.
pub fn AgentConfig::new(
  model : String,
  name~ : String = "agent",
) -> AgentConfig {
  {
    name,
    model,
    instructions: None,
    tools: [],
    options: default_options,
    limits: default_limits,
    middleware: [],
    strategy: None,
    structured: None,
    sig: None,
    adapter: None,
    profile: None,
    events: EventHandler::new(),
    exit_tool: None,
    missing_tools: Keep,
    nodes: Map([]),
  }
}

///|
/// The tool a chat strategy ends on: the model calls it when the conversation is over.
pub fn AgentConfig::exit_tool_spec() -> ToolSpec {
  ToolSpec::new(
    name="__exit__",
    description="End the conversation. Call this when there is nothing more to do.",
    schema=Json::object(Map([("type", Json::string("object"))])),
    run=fn(_args, _context) { "conversation finished" },
  )
}

///|
/// A config for the chat loop: the model must call tools, and calls `__exit__` to finish.
pub fn AgentConfig::chat(
  model : String,
  name~ : String = "agent",
) -> AgentConfig {
  let config = AgentConfig::new(model, name~)
  {
    ..config,
    strategy: Some(chat()),
    exit_tool: Some("__exit__"),
    tools: [AgentConfig::exit_tool_spec()],
  }
}

///|
/// A config for the reason-and-act loop.
pub fn AgentConfig::react(
  model : String,
  name~ : String = "agent",
  reasoning_prompt~ : String = "Think about what you have learned and what the next step should be.",
  interval~ : Int32 = 1,
) -> AgentConfig {
  {
    ..AgentConfig::new(model, name~),
    strategy: Some(react(reasoning_prompt~, interval~)),
  }
}

///|
/// A copy with the system instructions replaced.
pub fn AgentConfig::with_instructions(
  self : AgentConfig,
  instructions : String,
) -> AgentConfig {
  { ..self, instructions: Some(instructions), }
}

///|
/// A copy with tools added.
pub fn AgentConfig::with_tools(
  self : AgentConfig,
  tools : Array[ToolSpec],
) -> AgentConfig {
  let all = self.tools.copy()
  for spec in tools {
    all.push(spec)
  }
  { ..self, tools: all, }
}

///|
/// A copy with one more middleware, outermost last.
pub fn AgentConfig::with_middleware(
  self : AgentConfig,
  middleware : &Middleware,
) -> AgentConfig {
  let all = self.middleware.copy()
  all.push(middleware)
  { ..self, middleware: all, }
}

///|
/// A copy running the given strategy.
pub fn AgentConfig::with_strategy(
  self : AgentConfig,
  strategy : Strategy,
) -> AgentConfig {
  { ..self, strategy: Some(strategy), }
}

///|
/// A copy with the given caps.
pub fn AgentConfig::with_limits(
  self : AgentConfig,
  limits : Limits,
) -> AgentConfig {
  { ..self, limits, }
}

///|
/// A copy that rewrites the tool calls and results naming tools it does not have, so a
/// conversation recorded under a wider tool set can still be sent to a provider.
pub fn AgentConfig::with_missing_tools(
  self : AgentConfig,
  policy : MissingTools,
) -> AgentConfig {
  { ..self, missing_tools: policy, }
}

///|
/// A copy with the given request settings.
pub fn AgentConfig::with_options(
  self : AgentConfig,
  options : Options,
) -> AgentConfig {
  { ..self, options, }
}

///|
/// A copy asking for structured output against `schema`.
pub fn AgentConfig::with_structured(
  self : AgentConfig,
  structured : Structured,
) -> AgentConfig {
  {
    ..self,
    structured: Some(structured),
    sig: Some(SigSpec::from_structured(structured)),
  }
}

///|
/// A copy attaching a declarative [`SigSpec`].
pub fn AgentConfig::with_sig(self : AgentConfig, sig : SigSpec) -> AgentConfig {
  { ..self, sig: Some(sig), }
}

///|
/// A copy selecting the wire-format [`Adapter`].
pub fn AgentConfig::with_adapter(
  self : AgentConfig,
  adapter : &Adapter,
) -> AgentConfig {
  { ..self, adapter: Some(adapter), }
}

///|
/// A copy applying a compiled profile to this agent's tunable slots.
pub fn AgentConfig::with_profile(
  self : AgentConfig,
  profile : CompiledProfile,
) -> AgentConfig {
  let slot_patch = match profile.get(self.name) {
    Some(p) => Some(p)
    None => profile.get("agent")
  }
  let (instructions, model, options, adapter) = match slot_patch {
    Some(patch) => {
      let opts = Options::resolve(
        config=self.options,
        temperature?=patch.temperature,
        max_tokens?=patch.max_tokens,
      )
      let adp = match patch.adapter {
        Some(name) => Some(adapter_by_name(name))
        None => self.adapter
      }
      (
        match patch.instruction {
          Some(i) => Some(i)
          None => self.instructions
        },
        patch.model.unwrap_or(self.model),
        opts,
        adp,
      )
    }
    None => (self.instructions, self.model, self.options, self.adapter)
  }
  { ..self, instructions, model, options, adapter, profile: Some(profile), }
}

///|
/// A copy reporting to the given handlers.
pub fn AgentConfig::with_events(
  self : AgentConfig,
  events : EventHandler,
) -> AgentConfig {
  { ..self, events, }
}

///|
/// A copy with a custom node body registered under `name`, for a strategy that names it. The
/// body is handed the agent's runtime, so a composed strategy reaches the model, the tools and
/// the middleware exactly as a built-in node does.
pub fn AgentConfig::with_node(
  self : AgentConfig,
  name : String,
  body : NodeFn,
) -> AgentConfig {
  let nodes = self.nodes.copy()
  nodes[name] = body
  { ..self, nodes, }
}
