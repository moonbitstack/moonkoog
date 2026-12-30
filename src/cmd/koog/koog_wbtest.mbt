///|
fn generate(source : String) -> String raise {
  @gen.render(Koog::{ }, [("tools.mbt", source)])
}

///|
test "a tool reads each argument by its name, as its pass mode asks" {
  let code = generate(
    (
      #|#koog.tool(description="Add two numbers")
      #|fn add(a : Double, b~ : Double, scale? : Double, note~ : String = "") -> Double {
      #|  a + b
      #|}
    ),
  )
  assert_true(code.contains("pub fn tools() -> Array[@moonkoog.ToolSpec]"))
  assert_true(code.contains("name=\"add\""))
  assert_true(code.contains("description=\"Add two numbers\""))
  assert_true(
    code.contains("@json.from_json(args.get(\"a\").unwrap_or(Json::null()))"),
  )
  assert_true(code.contains("b=@json.from_json(args.get(\"b\")"))
  assert_true(code.contains("scale?=match args.get(\"scale\")"))
  assert_true(code.contains("note?=match args.get(\"note\")"))
  assert_true(code.contains("\"required\": [\"a\", \"b\"]"))
  assert_true(code.contains("@moonkoog.tool_result("))
  assert_true(code.contains("add("))
}

///|
test "a tool that answers in text is passed through, and a name can be given" {
  let code = generate(
    (
      #|#koog.tool(name="shout")
      #|fn loud(text : String) -> String {
      #|  text.to_upper()
      #|}
    ),
  )
  assert_true(code.contains("name=\"shout\""))
  assert_false(code.contains("tool_result"))
  assert_true(code.contains("\"text\": { \"type\": \"string\" }"))
}

///|
test "the run's context is handed over and left out of the schema" {
  let code = generate(
    (
      #|#koog.tool
      #|async fn remember(fact : String, ctx : @moonkoog.RunContext) -> String {
      #|  fact
      #|}
    ),
  )
  assert_true(code.contains("remember("))
  assert_true(code.contains("      context,"))
  assert_false(code.contains("\"ctx\""))
}

///|
test "an optional type reads as None when the argument is missing" {
  let code = generate(
    (
      #|#koog.tool
      #|fn greet(name : String?) -> String {
      #|  name.unwrap_or("you")
      #|}
    ),
  )
  assert_true(code.contains("None | Some(Null) => None"))
  assert_true(code.contains("\"required\": []"))
}

///|
test "an annotation on anything but a free function is refused" {
  let refused = try {
    ignore(
      generate(
        (
          #|#koog.tool
          #|struct Thing {}
        ),
      ),
    )
    false
  } catch {
    _ => true
  }
  assert_true(refused)
}

///|
test "a struct annotated with koog.sig emits a typed SigSpec helper" {
  let code = generate(
    (
      #|#koog.sig(name="qa", instructions="Answer clearly")
      #|struct QaSig {
      #|  question : String
      #|  rationale : String
      #|  answer : String
      #|}
    ),
  )
  assert_true(code.contains("pub fn qasig_sig() -> @moonkoog.SigSpec"))
  assert_true(code.contains("@moonkoog.FieldRole::Input"))
  assert_true(code.contains("@moonkoog.FieldRole::Rationale"))
  assert_true(code.contains("@moonkoog.FieldRole::Output"))
}

///|
test "koog.agent emits config and moondi module helpers" {
  let code = generate(
    (
      #|#koog.agent(name="triage", model="gpt-4o", instructions="Route tickets")
      #|struct Triage {}
    ),
  )
  assert_true(code.contains("pub fn triage_config() -> @moonkoog.AgentConfig"))
  assert_true(code.contains("name=\"triage\""))
  assert_true(code.contains("with_instructions("))
  assert_true(code.contains("\"Route tickets\""))
  assert_true(code.contains("pub fn triage_module("))
  assert_true(code.contains("@moonkoog.config_key"))
  assert_true(code.contains("@moonkoog.agent_module("))
}

///|
test "koog.handoff emits descriptor, typed Handoff, and ToolSpec helpers" {
  let code = generate(
    (
      #|#koog.handoff(target="billing", description="Transfer billing questions")
      #|struct BillingReq {
      #|  account : String
      #|  amount : Double
      #|  note : String?
      #|}
    ),
  )
  assert_true(
    code.contains(
      "pub fn billingreq_handoff_descriptor() -> @multi.HandoffDescriptor",
    ),
  )
  assert_true(
    code.contains("pub fn billingreq_handoff() -> @multi.Handoff[BillingReq]"),
  )
  assert_true(code.contains("pub fn billingreq_handoff_tool("))
  assert_true(code.contains("\"account\": { \"type\": \"string\" }"))
  assert_true(code.contains("\"amount\": { \"type\": \"number\" }"))
  assert_true(code.contains("\"required\": [\"account\", \"amount\"]"))
}

///|
test "koog.guardrail emits Guardrail wrapper and middleware collector" {
  let code = generate(
    (
      #|#koog.guardrail(name="no_secrets", stage="input", description="secret detected")
      #|fn allow_prompt(text : String) -> Bool {
      #|  !text.contains("SECRET")
      #|}
      #|
      #|#koog.guardrail(name="clean_out", stage="output")
      #|fn check_reply(text : String) -> @middleware.GuardrailVerdict {
      #|  @middleware.GuardrailVerdict::Allow
      #|}
    ),
  )
  assert_true(
    code.contains("pub fn allow_prompt_guardrail() -> &@middleware.Guardrail"),
  )
  assert_true(
    code.contains("GuardrailVerdict::Tripwire(reason=\"secret detected\")"),
  )
  assert_true(
    code.contains("pub fn check_reply_guardrail() -> &@middleware.Guardrail"),
  )
  assert_true(
    code.contains("pub fn guardrails() -> @middleware.GuardrailMiddleware"),
  )
  assert_true(code.contains("inputs=[allow_prompt_guardrail()]"))
  assert_true(code.contains("outputs=[check_reply_guardrail()]"))
}

///|
test "koog.handoff on a free function is refused" {
  let refused = try {
    ignore(
      generate(
        (
          #|#koog.handoff
          #|fn not_a_struct() -> String { "" }
        ),
      ),
    )
    false
  } catch {
    _ => true
  }
  assert_true(refused)
}
