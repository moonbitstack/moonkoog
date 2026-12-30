///|
/// Decision returned by a [`Guardrail`] check.
#derive(Eq, @debug.Debug)
pub(all) enum GuardrailVerdict {
  Allow
  Tripwire(reason~ : String)
}

///|
/// Open contract for input and output safety guardrails.
pub(open) trait Guardrail {
  fn name(Self) -> String
  fn check(Self, text : String) -> GuardrailVerdict
}

///|
/// Case-insensitive substring/keyword Tripwire guardrail.
pub struct KeywordGuardrail {
  label : String
  blocked : Array[String]
}

///|
/// Construct a [`KeywordGuardrail`] blocking any occurrence of `blocked`.
pub fn KeywordGuardrail::new(
  label : String,
  blocked : Array[String],
) -> KeywordGuardrail {
  { label, blocked, }
}

///|
pub extend KeywordGuardrail with Guardrail::{name, check}

///|
pub impl Guardrail for KeywordGuardrail with fn name(self) {
  self.label
}

///|
pub impl Guardrail for KeywordGuardrail with fn check(self, text) {
  let lower = text.to_lower()
  for term in self.blocked {
    if term != "" && lower.contains(term.to_lower()) {
      return Tripwire(reason=self.label + ": blocked term \"" + term + "\"")
    }
  }
  Allow
}

///|
/// Middleware enforcing input and output [`Guardrail`] Tripwires.
/// A tripped input guardrail refuses the call immediately before any model or tool side effect.
pub struct GuardrailMiddleware {
  inputs : Array[&Guardrail]
  outputs : Array[&Guardrail]
}

///|
/// Construct a [`GuardrailMiddleware`] with input and output guardrail chains.
pub fn GuardrailMiddleware::new(
  inputs~ : Array[&Guardrail] = [],
  outputs~ : Array[&Guardrail] = [],
) -> GuardrailMiddleware {
  { inputs, outputs, }
}

///|
fn check_chain(guards : Array[&Guardrail], text : String) -> GuardrailVerdict {
  for g in guards {
    match g.check(text) {
      Tripwire(reason~) => return Tripwire(reason~)
      Allow => ()
    }
  }
  Allow
}

///|
pub extend GuardrailMiddleware with @agent.Middleware::{
  name,
  install,
  before_agent,
  wrap_model,
  wrap_tool,
  after_agent,
}

///|
pub impl @agent.Middleware for GuardrailMiddleware with fn name(_self) {
  "guardrail"
}

///|
pub impl @agent.Middleware for GuardrailMiddleware with fn install(
  _self,
  _tools,
) {
  ()
}

///|
pub impl @agent.Middleware for GuardrailMiddleware with fn before_agent(
  _self,
  _context,
) {
  []
}

///|
pub impl @agent.Middleware for GuardrailMiddleware with fn wrap_model(
  self,
  _context,
  call,
  next,
) {
  for msg in call.request.messages {
    if msg.role is User {
      match check_chain(self.inputs, msg.text_content()) {
        Tripwire(reason~) =>
          return @agent.ModelOutcome::Failed(
            reason="guardrail tripwire: " + reason,
            retryable=false,
          )
        Allow => ()
      }
    }
  }
  let outcome = next(call)
  match outcome {
    @agent.ModelOutcome::Replied(reply) =>
      match check_chain(self.outputs, reply.text()) {
        Tripwire(reason~) =>
          @agent.ModelOutcome::Failed(
            reason="guardrail tripwire: " + reason,
            retryable=false,
          )
        Allow => outcome
      }
    _ => outcome
  }
}

///|
pub impl @agent.Middleware for GuardrailMiddleware with fn wrap_tool(
  self,
  _context,
  call,
  next,
) {
  let outcome = next(call)
  match outcome {
    @agent.ToolOutcome::Done(text) =>
      match check_chain(self.outputs, text) {
        Tripwire(reason~) =>
          @agent.ToolOutcome::Failed("guardrail tripwire: " + reason)
        Allow => outcome
      }
    _ => outcome
  }
}

///|
pub impl @agent.Middleware for GuardrailMiddleware with fn after_agent(
  _self,
  _context,
  _state,
) {
  []
}
