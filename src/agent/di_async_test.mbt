///|
async test "moondi assembled agent runs multibound tool and persists checkpoint" {
  let provider = @fake.Fake::new([
    @moonmuse.Reply::new(
      @moonmuse.Message::new(Assistant, [
        @moonmuse.Part::call(
          "call_di_1",
          "ping_di",
          Json::object(Map([("msg", Json::string("hi"))])),
        ),
      ]),
      finish=@moonmuse.Finish::Calls,
    ),
    @moonmuse.Reply::new(@moonmuse.Message::assistant("pong-done")),
  ])
  let tool = @agent.ToolSpec::new(name="ping_di", description="Echo ping", run=fn(
    args,
    _ctx,
  ) {
    match args {
      Object(m) =>
        match m.get("msg") {
          Some(String(s)) => "pong:" + s
          _ => "pong"
        }
      _ => "pong"
    }
  })
  let saver = @moonstate.MemorySaver::new()
  let mod = @moondi.Module::new()
    .provide(@agent.provider_key, _ => provider as &@moonmuse.Provider)
    .provide(@agent.config_key, _ => @agent.AgentConfig::new("di-model"))
  let container = @moondi.Container::of([
    mod,
    @agent.tool_module(tool),
    @agent.memory_module(saver=saver as &@moonstate.Saver),
    @agent.agent_module(),
  ])
  let scope = container.open_scope()
  let agent = scope.get(@agent.agent_key)
  let answer = agent.run("run tool", thread="di-thread")
  assert_eq(answer, "pong-done")
  let hist = agent.history("di-thread")
  assert_eq(hist.length() > 0, true)
  scope.close()
}
