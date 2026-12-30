///|
/// The node an agent run starts from: it seeds the system message, runs the middleware's
/// run-start hooks, and hands over to the model node.
pub let agent_node : String = "agent"

///|
/// The node that makes one model call.
pub let model_node : String = "model"

///|
/// The node that executes the calls a reply asked for.
pub let tools_node : String = "tools"

///|
/// The node a run ends on.
pub let finish_node : String = "finish"

///|
/// Which way a request node asks the model.
///
/// This is the whole of the request side: the many request nodes a Kotlin-style DSL spells out
/// separately differ only in what they put in the request — the tools, the choice, the number
/// of candidates, whether the answer is streamed or shaped by a schema.
pub(all) enum RequestMode {
  /// Advertise the toolbox and let the model decide.
  Tools
  /// Advertise nothing, for a turn that must answer in prose.
  NoTools
  /// Advertise the toolbox and require a call.
  OnlyCalling
  /// Advertise the toolbox and require the named tool.
  ForceOne(String)
  /// Ask `count` times and keep the candidate the chooser prefers.
  Choice(Int32)
  /// Stream the reply, reporting deltas to the event handler.
  Streaming
  /// Answer as an object matching the agent's structured-output schema.
  StructuredOutput
}

///|
/// Which calls an execution node runs.
pub(all) enum ExecuteMode {
  /// Every call in the reply.
  All
  /// Only the call at this position, for a run that executes calls one at a time.
  Single(Int32)
}

///|
/// Which part of the conversation a compression node folds into a summary.
pub(all) enum HistoryPolicy {
  Whole
  FromLast(Int32)
}

///|
/// One position in a strategy graph.
///
/// Four kinds cover the twenty-six node functions the graph DSL of the framework this one is
/// designed after exposes: every request variant is one `Request` mode, every tool-result
/// variant folds into the request that follows it, tool execution is one node, history
/// compression and the exit are one each. The moderation nodes are a middleware here, because
/// what they do — inspect or rewrite messages on the way through — is a pipeline concern.
pub(all) enum NodeKind {
  /// The run-start node: seeds the system message, runs the middleware's start hooks, and
  /// hands over to the node the strategy puts after it.
  Start(then~ : String)
  Request(RequestMode)
  Execute(ExecuteMode)
  Compress(HistoryPolicy)
  Finish
  /// Reason without tools, every `every` rounds of the run.
  Think(prompt~ : String, every~ : Int32)
  /// Add a message and ask again — how a strategy nudges the model.
  Advise(String)
  /// A body the caller registered on the runtime.
  Custom(String)
  /// A request whose prose answer goes to `then` rather than ending the run — how a
  /// plan-and-execute loop advances a step instead of stopping on the first paragraph.
  Turn(mode~ : RequestMode, then~ : String)
  /// Another agent, run as a nested graph over the same conversation.
  Delegate(@moonstate.Graph[AgentState, Update])
  /// One declarative signature prediction node.
  Predict(sig~ : SigSpec, adapter~ : String)
  /// Bounded iterative refinement over a signature with feedback reward.
  Refine(sig~ : SigSpec, rounds~ : Int32, adapter~ : String)
}

///|
/// The request this node sends: the conversation so far, the tools the mode allows, and the
/// agent's options.
pub fn Runtime::request_for(
  self : Runtime,
  mode : RequestMode,
  state : AgentState,
) -> @moonmuse.Request {
  let tools = match mode {
    NoTools | StructuredOutput => []
    _ => self.tool_specs()
  }
  let choice = match mode {
    OnlyCalling => @moonmuse.ToolChoice::Required
    ForceOne(name) => @moonmuse.ToolChoice::Named(name)
    _ => self.options.choice
  }
  // The conversation as this agent can read it: with a converting policy, parts naming tools it
  // does not offer are replaced by text before they reach the provider.
  let messages = convert_missing_tools(
    state.messages,
    self.tools.specs().map(spec => spec.tool.name),
    self.missing_tools,
  )
  let stop = self.options.stop
  let extra = self.options.extra
  match (self.options.temperature, self.options.max_tokens) {
    (Some(temperature), Some(max_tokens)) =>
      @moonmuse.Request::new(
        self.model,
        messages,
        tools~,
        choice~,
        temperature~,
        max_tokens~,
        stop~,
        extra~,
      )
    (Some(temperature), None) =>
      @moonmuse.Request::new(
        self.model,
        messages,
        tools~,
        choice~,
        temperature~,
        stop~,
        extra~,
      )
    (None, Some(max_tokens)) =>
      @moonmuse.Request::new(
        self.model,
        messages,
        tools~,
        choice~,
        max_tokens~,
        stop~,
        extra~,
      )
    (None, None) =>
      @moonmuse.Request::new(
        self.model,
        messages,
        tools~,
        choice~,
        stop~,
        extra~,
      )
  }
}

///|
/// The calls the last assistant message asked for.
fn pending_calls(state : AgentState) -> Array[@moonmuse.Part] {
  let mut index = state.messages.length() - 1
  while index >= 0 {
    let message = state.messages[index]
    if message.role is Assistant {
      return message.calls()
    }
    index = index - 1
  }
  []
}

///|
/// End the run with a recorded failure. The walk stops at the finish node and `Agent::run`
/// turns the record into the error it raises.
fn failed(reason : String) -> Array[@moonstate.Step[AgentState, Update]] {
  [
    @moonstate.Step::Write(Store(key=error_key, value=Json::string(reason))),
    @moonstate.Step::Goto(finish_node),
  ]
}

///|
/// End the run because a cap was reached, with the cap that stopped it.
fn exhausted(limit : Int32) -> Array[@moonstate.Step[AgentState, Update]] {
  [
    @moonstate.Step::Write(
      Store(
        key=error_key,
        value=Json::object(
          Map([("exhausted", Json::number(limit.to_double()))]),
        ),
      ),
    ),
    @moonstate.Step::Goto(finish_node),
  ]
}

///|
/// Whether the conversation already opens with a system message.
fn has_system_message(messages : Array[@moonmuse.Message]) -> Bool {
  for message in messages {
    if message.role is System {
      return true
    }
  }
  false
}

///|
/// Whether a reply asked for the named tool.
fn called_tool(calls : Array[@moonmuse.Part], name : String) -> Bool {
  for call in calls {
    match call {
      @moonmuse.Part::Call(name=requested, ..) =>
        if requested == name {
          return true
        }
      _ => ()
    }
  }
  false
}
