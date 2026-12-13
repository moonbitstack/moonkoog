///|
/// Autonomy mode for the P12 elastic harness:
/// - `Minimal`: zero-cage minimal scaffolding, no automatic offload.
/// - `Guided`: structured guardrails + VFS offload of oversized tool outputs.
/// - `Deep`: full context workspace + VFS offload for long-horizon tasks.
#derive(Eq)
pub(all) enum HarnessMode {
  Minimal
  Guided
  Deep
}

///|
/// Hard limits enforced by `BudgetMeter` across a run.
pub(all) struct Budget {
  max_model_calls : Int32?
  max_tool_calls : Int32?
  max_chars : Int32?
}

///|
/// Create a `Budget` with optional caps on model calls, tool calls, and character volume.
pub fn Budget::new(
  max_model_calls? : Int32,
  max_tool_calls? : Int32,
  max_chars? : Int32,
) -> Budget {
  { max_model_calls, max_tool_calls, max_chars, }
}

///|
/// Real-time budget tracker and circuit breaker for model calls, tool calls, and text volume.
pub struct BudgetMeter {
  budget : Budget
  mut model_calls : Int32
  mut tool_calls : Int32
  mut chars : Int32
}

///|
/// Create a new `BudgetMeter` enforcing `budget`.
pub fn BudgetMeter::new(budget : Budget) -> BudgetMeter {
  { budget, model_calls: 0, tool_calls: 0, chars: 0, }
}

///|
/// Model calls observed so far.
pub fn BudgetMeter::spent_model_calls(self : BudgetMeter) -> Int32 {
  self.model_calls
}

///|
/// Tool calls observed so far.
pub fn BudgetMeter::spent_tool_calls(self : BudgetMeter) -> Int32 {
  self.tool_calls
}

///|
/// Total prompt and output characters observed so far.
pub fn BudgetMeter::spent_chars(self : BudgetMeter) -> Int32 {
  self.chars
}

///|
fn BudgetMeter::exceeded_reason(self : BudgetMeter) -> String? {
  match self.budget.max_model_calls {
    Some(limit) if self.model_calls >= limit =>
      return Some("budget exceeded: model calls reached " + limit.to_string())
    _ => ()
  }
  match self.budget.max_tool_calls {
    Some(limit) if self.tool_calls >= limit =>
      return Some("budget exceeded: tool calls reached " + limit.to_string())
    _ => ()
  }
  match self.budget.max_chars {
    Some(limit) if self.chars >= limit =>
      return Some(
        "budget exceeded: character volume reached " + limit.to_string(),
      )
    _ => ()
  }
  None
}

///|
pub extend BudgetMeter with @agent.Middleware::{
  name,
  install,
  before_agent,
  wrap_model,
  wrap_tool,
  after_agent,
}

///|
pub impl @agent.Middleware for BudgetMeter with fn name(_self) {
  "budget_meter"
}

///|
pub impl @agent.Middleware for BudgetMeter with fn install(_self, _tools) {
  ()
}

///|
pub impl @agent.Middleware for BudgetMeter with fn before_agent(_self, _context) {
  []
}

///|
pub impl @agent.Middleware for BudgetMeter with fn wrap_model(
  self,
  _context,
  call,
  next,
) {
  if self.exceeded_reason() is Some(reason) {
    return @agent.ModelOutcome::Halted(reason)
  }
  let mut req_chars : Int32 = 0
  for msg in call.request.messages {
    req_chars = req_chars + msg.text_content().length()
  }
  self.model_calls = self.model_calls + 1
  self.chars = self.chars + req_chars
  let outcome = next(call)
  match outcome {
    @agent.ModelOutcome::Replied(reply) =>
      self.chars = self.chars + reply.message.text_content().length()
    _ => ()
  }
  outcome
}

///|
pub impl @agent.Middleware for BudgetMeter with fn wrap_tool(
  self,
  _context,
  call,
  next,
) {
  match self.budget.max_tool_calls {
    Some(limit) if self.tool_calls >= limit =>
      return @agent.ToolOutcome::Failed(
        "budget exceeded: tool calls reached " + limit.to_string(),
      )
    _ => ()
  }
  self.tool_calls = self.tool_calls + 1
  let outcome = next(call)
  match outcome {
    @agent.ToolOutcome::Done(text) => self.chars = self.chars + text.length()
    @agent.ToolOutcome::Failed(err) => self.chars = self.chars + err.length()
    @agent.ToolOutcome::Suspend(_) => ()
  }
  outcome
}

///|
pub impl @agent.Middleware for BudgetMeter with fn after_agent(
  _self,
  _context,
  _state,
) {
  []
}

///|
/// The scratchpad tools installed by `ContextWorkspace`.
pub let workspace_read_tool : String = "workspace_read"

///|
pub let workspace_write_tool : String = "workspace_write"

///|
/// Model-editable context workspace backed by `moonnet/vfs.Fs`, with automatic offload of
/// oversized tool outputs in `Guided` and `Deep` modes.
pub struct ContextWorkspace {
  fs : &@vfs.Fs
  mode : HarnessMode
  offload_threshold : Int32
  mut offload_seq : Int32
  offload_paths : Array[String]
}

///|
/// Create a `ContextWorkspace` over `fs` (defaults to an in-memory `@vfs.MemFs`), `mode`, and
/// `offload_threshold` characters.
pub fn ContextWorkspace::new(
  fs? : &@vfs.Fs,
  mode~ : HarnessMode = Guided,
  offload_threshold~ : Int32 = 8_000,
) -> ContextWorkspace {
  let backing : &@vfs.Fs = match fs {
    Some(v) => v
    None => @vfs.MemFs::new()
  }
  { fs: backing, mode, offload_threshold, offload_seq: 0, offload_paths: [], }
}

///|
/// Underlying VFS handle.
pub fn ContextWorkspace::fs(self : ContextWorkspace) -> &@vfs.Fs {
  self.fs
}

///|
/// Paths of tool outputs offloaded to the VFS during runs.
pub fn ContextWorkspace::offloaded(self : ContextWorkspace) -> Array[String] {
  self.offload_paths.copy()
}

///|
pub extend ContextWorkspace with @agent.Middleware::{
  name,
  install,
  before_agent,
  wrap_model,
  wrap_tool,
  after_agent,
}

///|
pub impl @agent.Middleware for ContextWorkspace with fn name(_self) {
  "context_workspace"
}

///|
pub impl @agent.Middleware for ContextWorkspace with fn install(self, tools) {
  tools.add(
    @agent.ToolSpec::new(
      name=workspace_read_tool,
      description="Read a scratchpad or offloaded file from the context workspace.",
      schema=Json::object(
        Map([
          ("type", Json::string("object")),
          (
            "properties",
            Json::object(
              Map([
                ("path", Json::object(Map([("type", Json::string("string"))]))),
              ]),
            ),
          ),
          ("required", Json::array([Json::string("path")])),
        ]),
      ),
      run=fn(args, _context) {
        let path = arg_string(args, "path").unwrap_or("")
        guard path != "" else { return "error: no path was given" }
        guard !path.contains("..") else {
          return "error: path must stay inside workspace"
        }
        let data = self.fs.read(path) catch {
          error => return "error: " + describe_vfs(error)
        }
        @utf8.decode(data) catch {
          _ => "error: file is not valid UTF-8"
        }
      },
    ),
  )
  tools.add(
    @agent.ToolSpec::new(
      name=workspace_write_tool,
      description="Write or update a note in the context workspace scratchpad.",
      schema=Json::object(
        Map([
          ("type", Json::string("object")),
          (
            "properties",
            Json::object(
              Map([
                ("path", Json::object(Map([("type", Json::string("string"))]))),
                (
                  "content",
                  Json::object(Map([("type", Json::string("string"))])),
                ),
              ]),
            ),
          ),
          (
            "required",
            Json::array([Json::string("path"), Json::string("content")]),
          ),
        ]),
      ),
      run=fn(args, _context) {
        let path = arg_string(args, "path").unwrap_or("")
        let content = arg_string(args, "content").unwrap_or("")
        guard path != "" else { return "error: no path was given" }
        guard !path.contains("..") else {
          return "error: path must stay inside workspace"
        }
        let written = Ok(self.fs.write(path, @utf8.encode(content))) catch {
          error => Err(error)
        }
        match written {
          Ok(_) => "wrote " + content.length().to_string() + " chars to " + path
          Err(error) => "error: " + describe_vfs(error)
        }
      },
    ),
  )
}

///|
pub impl @agent.Middleware for ContextWorkspace with fn before_agent(
  _self,
  _context,
) {
  []
}

///|
pub impl @agent.Middleware for ContextWorkspace with fn wrap_model(
  _self,
  _context,
  call,
  next,
) {
  next(call)
}

///|
pub impl @agent.Middleware for ContextWorkspace with fn wrap_tool(
  self,
  _context,
  call,
  next,
) {
  let outcome = next(call)
  if self.mode is Minimal {
    return outcome
  }
  match outcome {
    @agent.ToolOutcome::Done(text) if text.length() > self.offload_threshold => {
      self.offload_seq = self.offload_seq + 1
      let tool_name = describe_call(call)
      let path = "/offload/" +
        tool_name +
        "-" +
        self.offload_seq.to_string() +
        ".txt"
      if !self.fs.exists("/offload") {
        let _ = Ok(self.fs.mkdir("/offload")) catch { _ => Err(()) }
      }
      let wrote = Ok(self.fs.write(path, @utf8.encode(text))) catch {
        _ => Err(())
      }
      if wrote is Ok(_) {
        self.offload_paths.push(path)
        let preview = text[:self.offload_threshold].to_owned()
        @agent.ToolOutcome::Done(
          preview +
          "\n[offloaded " +
          text.length().to_string() +
          " chars to " +
          path +
          "; read with " +
          workspace_read_tool +
          "]",
        )
      } else {
        outcome
      }
    }
    _ => outcome
  }
}

///|
pub impl @agent.Middleware for ContextWorkspace with fn after_agent(
  _self,
  _context,
  _state,
) {
  []
}
