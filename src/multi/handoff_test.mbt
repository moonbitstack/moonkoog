///|
test "typed_handoff_tool validates payload schema descriptor" {
  let ho : @multi.Handoff[String] = @multi.Handoff::new(
    "writer",
    "Hand off draft topic to writer agent",
    Json::object(
      Map([
        ("type", Json::string("object")),
        (
          "properties",
          Json::object(
            Map([
              ("topic", Json::object(Map([("type", Json::string("string"))]))),
            ]),
          ),
        ),
      ]),
    ),
    fn(json) raise @agent.AgentError {
      match json {
        Object(m) =>
          match m.get("topic") {
            Some(String(t)) if t != "" => t
            _ => raise @agent.refused_at("missing topic")
          }
        _ => raise @agent.refused_at("expected object")
      }
    },
  )
  let spec = @multi.typed_handoff_tool(ho, fn(topic) { "handoff:" + topic })
  assert_eq(spec.tool.name, "handoff_to_writer")
  assert_eq(ho.target(), "writer")
}
