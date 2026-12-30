///|
test "JsonAdapter pushes down response_format schema by default and respects opt-out" {
  let sig = @agent.SigSpec::new("qa", instructions="Answer concisely", fields=[
    @agent.FieldSpec::new("question", @agent.FieldRole::Input),
    @agent.FieldSpec::new("answer", @agent.FieldRole::Output),
  ])
  let req = @agent.JsonAdapter::new().format_request(
    "test-model",
    sig,
    Map([("question", Json::string("hi"))]),
    demos=[],
    options=@agent.default_options,
  )
  match req.extra.get("response_format") {
    Some(Object(fmt)) => {
      assert_eq(fmt.get("type"), Some(Json::string("json_schema")))
      match fmt.get("json_schema") {
        Some(Object(js)) => {
          assert_eq(js.get("name"), Some(Json::string("qa")))
          assert_eq(js.get("strict"), Some(Json::boolean(true)))
          assert_eq(js.get("schema"), Some(sig.to_json_schema()))
        }
        _ => fail("missing json_schema object")
      }
    }
    _ => fail("expected response_format pushdown in extra")
  }

  let no_push = @agent.JsonAdapter::new(pushdown=false).format_request(
    "test-model",
    sig,
    Map([("question", Json::string("hi"))]),
    demos=[],
    options=@agent.default_options,
  )
  assert_eq(no_push.extra.get("response_format"), None)

  let explicit_fmt = Json::object(Map([("type", Json::string("json_object"))]))
  let preserved = @agent.JsonAdapter::new().format_request(
    "test-model",
    sig,
    Map([("question", Json::string("hi"))]),
    demos=[],
    options={
      ..@agent.default_options,
      extra: Map([("response_format", explicit_fmt)]),
    },
  )
  assert_eq(preserved.extra.get("response_format"), Some(explicit_fmt))
}

///|
test "all five adapters round-trip tricky code, xml brackets, and escaped quotes" {
  let sig = @agent.SigSpec::new("snippet", fields=[
    @agent.FieldSpec::new("prompt", @agent.FieldRole::Input),
    @agent.FieldSpec::new("code", @agent.FieldRole::Output),
    @agent.FieldSpec::new("note", @agent.FieldRole::Output),
  ])
  let tricky_code = "fn tag() -> String { \"<a>hi</a>\" }"
  let tricky_note = "quoted \"ok\" and <xml>"

  let chat_reply = @moonmuse.Reply::new(
    @moonmuse.Message::assistant(
      "[[ ## code ## ]]\n" +
      tricky_code +
      "\n[[ ## note ## ]]\n" +
      tricky_note +
      "\n[[ ## completed ## ]]",
    ),
  )
  let chat_pred = @agent.ChatAdapter::new().parse_reply(sig, chat_reply)
  assert_eq(chat_pred.get_str("code"), tricky_code)
  assert_eq(chat_pred.get_str("note"), tricky_note)

  let json_body = Json::object(
    Map([
      ("code", Json::string(tricky_code)),
      ("note", Json::string(tricky_note)),
    ]),
  )
  let json_reply = @moonmuse.Reply::new(
    @moonmuse.Message::assistant(json_body.stringify()),
  )
  let json_pred = @agent.JsonAdapter::new().parse_reply(sig, json_reply)
  assert_eq(json_pred.get_str("code"), tricky_code)
  assert_eq(json_pred.get_str("note"), tricky_note)

  let xml_reply = @moonmuse.Reply::new(
    @moonmuse.Message::assistant(
      "<code>" + tricky_code + "</code>\n<note>" + tricky_note + "</note>",
    ),
  )
  let xml_pred = @agent.XmlAdapter::new().parse_reply(sig, xml_reply)
  assert_eq(xml_pred.get_str("code"), tricky_code)
  assert_eq(xml_pred.get_str("note"), tricky_note)

  let tool_reply = @moonmuse.Reply::new(
    @moonmuse.Message::new(Assistant, [
      @moonmuse.Part::call("c1", "snippet", json_body),
    ]),
    finish=@moonmuse.Finish::Calls,
  )
  let tool_pred = @agent.ToolAdapter::new().parse_reply(sig, tool_reply)
  assert_eq(tool_pred.get_str("code"), tricky_code)
  assert_eq(tool_pred.get_str("note"), tricky_note)

  let two_step_pred = @agent.TwoStepAdapter::new().parse_reply(sig, json_reply)
  assert_eq(two_step_pred.get_str("code"), tricky_code)
  assert_eq(two_step_pred.get_str("note"), tricky_note)
}
