///|
/// Zero-intrusion execution trace collector installed in the agent middleware pipeline.
/// Captures `SlotTrace` records for every model and tool call across branches, loops, and subgraphs.
pub struct TraceRecorder {
  traces : @ref.Ref[Array[@agent.SlotTrace]]
  mut active_slot : String
}

///|
/// Create an empty [`TraceRecorder`].
pub fn TraceRecorder::new(slot~ : String = "") -> TraceRecorder {
  { traces: @ref.Ref([]), active_slot: slot, }
}

///|
/// Snapshot of all captured [`@agent.SlotTrace`] records.
pub fn TraceRecorder::records(self : TraceRecorder) -> Array[@agent.SlotTrace] {
  self.traces.val.copy()
}

///|
/// Clear all recorded traces.
pub fn TraceRecorder::clear(self : TraceRecorder) -> Unit {
  self.traces.val = []
}

///|
/// Set the logical slot label attributed to subsequent calls.
pub fn TraceRecorder::set_slot(self : TraceRecorder, slot : String) -> Unit {
  self.active_slot = slot
}

///|
pub extend TraceRecorder with @agent.Middleware::{
  name,
  install,
  before_agent,
  wrap_model,
  wrap_tool,
  after_agent,
}

///|
pub impl @agent.Middleware for TraceRecorder with fn name(_self) {
  "trace_recorder"
}

///|
pub impl @agent.Middleware for TraceRecorder with fn install(_self, _tools) {
  ()
}

///|
pub impl @agent.Middleware for TraceRecorder with fn before_agent(
  _self,
  _context,
) {
  []
}

///|
pub impl @agent.Middleware for TraceRecorder with fn wrap_model(
  self,
  context,
  call,
  next,
) {
  let slot = if self.active_slot != "" {
    self.active_slot
  } else {
    context.name
  }
  let input_text = match last_user_text(call.request.messages) {
    "" => ""
    t => t
  }
  let outcome = next(call)
  let inputs : Map[String, Json] = Map([("input", Json::string(input_text))])
  match outcome {
    @agent.ModelOutcome::Replied(reply) => {
      let tool_calls = reply
        .calls()
        .filter_map(p => {
          match p {
            @moonmuse.Part::Call(name~, ..) => Some(name)
            _ => None
          }
        })
      let tokens = reply.usage.input.unwrap_or(0) +
        reply.usage.output.unwrap_or(0)
      self.traces.val.push(
        @agent.SlotTrace::new(
          slot,
          inputs,
          Map([("output", Json::string(reply.text()))]),
          tool_calls~,
          tokens~,
        ),
      )
    }
    @agent.ModelOutcome::Halted(text) =>
      self.traces.val.push(
        @agent.SlotTrace::new(
          slot,
          inputs,
          Map([("output", Json::string(text))]),
          error="halted",
        ),
      )
    @agent.ModelOutcome::Failed(reason~, ..) =>
      self.traces.val.push(
        @agent.SlotTrace::new(slot, inputs, Map([]), error=reason),
      )
  }
  outcome
}

///|
pub impl @agent.Middleware for TraceRecorder with fn wrap_tool(
  _self,
  _context,
  call,
  next,
) {
  next(call)
}

///|
pub impl @agent.Middleware for TraceRecorder with fn after_agent(
  _self,
  _context,
  _state,
) {
  []
}
