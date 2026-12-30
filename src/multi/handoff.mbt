///|
/// Descriptor for a strongly-typed cross-agent handoff contract.
pub(all) struct HandoffDescriptor {
  target : String
  description : String
  schema : Json
}

///|
/// Construct a [`HandoffDescriptor`].
pub fn HandoffDescriptor::new(
  target : String,
  description : String,
  schema : Json,
) -> HandoffDescriptor {
  { target, description, schema, }
}

///|
/// Typed handoff carrying a validated payload decoder and target agent name.
pub struct Handoff[P] {
  descriptor : HandoffDescriptor
  decode : (Json) -> P raise @agent.AgentError
}

///|
/// Construct a typed [`Handoff`].
pub fn[P] Handoff::new(
  target : String,
  description : String,
  schema : Json,
  decode : (Json) -> P raise @agent.AgentError,
) -> Handoff[P] {
  { descriptor: HandoffDescriptor::new(target, description, schema), decode, }
}

///|
/// Target agent name.
pub fn[P] Handoff::target(self : Handoff[P]) -> String {
  self.descriptor.target
}

///|
/// Build an `@agent.ToolSpec` that validates and decodes the handoff payload `P`,
/// calls `on_handoff`, and records the handover marker in `RunContext`.
pub fn[P] typed_handoff_tool(
  handoff : Handoff[P],
  on_handoff : (P) -> String,
  tool_name? : String,
) -> @agent.ToolSpec {
  let name = tool_name.unwrap_or("handoff_to_" + handoff.descriptor.target)
  @agent.ToolSpec::new(
    name~,
    description=handoff.descriptor.description,
    schema=handoff.descriptor.schema,
    run=fn(args, context) {
      let decoded : Result[P, Unit] = Ok((handoff.decode)(args)) catch {
        err => return "error: invalid handoff payload: " + @agent.describe(err)
      }
      match decoded {
        Ok(payload) => {
          let note = on_handoff(payload)
          context.handover.val = Some(handoff.descriptor.target)
          context.pending.push(
            @agent.Store(
              key=@agent.handoff_key,
              value=Json::string(handoff.descriptor.target),
            ),
          )
          note
        }
        Err(_) => "error: handoff decoding failed"
      }
    },
  )
}

///|
/// A tool that hands the conversation to another peer of the team.
pub fn handoff_tool(targets : Array[String]) -> @agent.ToolSpec {
  let names : Array[Json] = []
  for target in targets {
    names.push(Json::string(target))
  }
  @agent.ToolSpec::new(
    name=handoff_tool_name,
    description="Hand the conversation to another agent. Name the agent in `to`.",
    schema=Json::object(
      Map([
        ("type", Json::string("object")),
        (
          "properties",
          Json::object(
            Map([
              (
                "to",
                Json::object(
                  Map([
                    ("type", Json::string("string")),
                    ("enum", Json::array(names)),
                  ]),
                ),
              ),
              ("reason", Json::object(Map([("type", Json::string("string"))]))),
            ]),
          ),
        ),
        ("required", Json::array([Json::string("to")])),
      ]),
    ),
    run=fn(args, context) {
      let target = match args {
        Object(fields) =>
          match fields.get("to") {
            Some(String(target)) => target
            _ => ""
          }
        _ => ""
      }
      guard target != "" else { return "error: no agent was named" }
      guard targets.contains(target) else {
        return "error: there is no agent named " + target
      }
      context.handover.val = Some(target)
      context.pending.push(
        @agent.Store(key=@agent.handoff_key, value=Json::string(target)),
      )
      "handing over to " + target
    },
  )
}

///|
/// Whether the run recorded a handover that has not been followed yet.
fn handoff_target(state : @agent.AgentState) -> String? {
  match state.storage.get(@agent.handoff_key) {
    Some(String(target)) => Some(target)
    _ => None
  }
}

///|
/// The router's decision: hand the conversation to the peer a tool named or stop.
fn route_after(
  runtime : @agent.Runtime,
  state : @agent.AgentState,
) -> Array[@moonstate.Step[@agent.AgentState, @agent.Update]] {
  match handoff_target(state) {
    Some(target) =>
      if runtime.has_node(target) && target != route_node {
        [
          @moonstate.Step::Write(@agent.Forget(key=@agent.handoff_key)),
          @moonstate.Step::Goto(target),
        ]
      } else {
        [@moonstate.Step::Goto(@agent.finish_node)]
      }
    None => [@moonstate.Step::Goto(@agent.finish_node)]
  }
}
