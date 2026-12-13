///|
async test "actor: local transport fans out and isolates failing subscriber" {
  let runtime = @actor.ActorRuntime::new()
  let seen : Array[String] = []
  runtime.subscribe(@actor.Topic::new("events"), _env => {
    raise @actor.ActorError::Transport("boom")
  })
  runtime.subscribe(@actor.Topic::new("events"), env => {
    seen.push(env.sender + ":" + env.payload.stringify())
  })
  let res = Ok(
    runtime.publish(@actor.Topic::new("events"), "tester", Json::string("hi")),
  ) catch {
    err => Err(err)
  }
  assert_eq(res is Err(_), true)
  assert_eq(seen.length(), 1)
  assert_eq(seen[0], "tester:\"hi\"")
}

///|
async test "actor: register_agent handles topic message and publishes reply_to" {
  let runtime = @actor.ActorRuntime::new()
  let agent = @agent.create_agent(
    @fake.Fake::text("acknowledged"),
    @agent.AgentConfig::new("test-model", name="worker"),
  )
  runtime.register_agent(@actor.Topic::new("tasks"), agent)
  let replies : Array[String] = []
  runtime.subscribe(@actor.Topic::new("done"), env => {
    replies.push(env.sender + "->" + env.payload.stringify())
  })
  runtime.publish(
    @actor.Topic::new("tasks"),
    "boss",
    Json::string("run job"),
    reply_to="done",
  )
  assert_eq(replies.length(), 1)
  assert_eq(replies[0], "worker->\"acknowledged\"")
}

///|
test "actor: envelope JSON roundtrip and moona2a message bridge" {
  let msg = @moona2a.Message::user("ctx-1", "ping")
  let env = @actor.from_a2a_message(
    @actor.Topic::new("rpc"),
    "peer",
    msg,
    reply_to="rpc.reply",
  )
  let roundtrip : @actor.Envelope = @json.from_json(env.to_json())
  assert_eq(roundtrip.topic, "rpc")
  assert_eq(roundtrip.reply_to, Some("rpc.reply"))
  let back = @actor.to_a2a_message(roundtrip)
  assert_eq(back.text(), "ping")
}
