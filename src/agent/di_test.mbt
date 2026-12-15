///|
struct TagMiddleware {
  tag : String
}

///|
impl @agent.Middleware for TagMiddleware with fn name(self) {
  self.tag
}

///|
impl @agent.Middleware for TagMiddleware with fn install(_self, _tools) {
  ()
}

///|
impl @agent.Middleware for TagMiddleware with fn before_agent(_self, _ctx) {
  []
}

///|
impl @agent.Middleware for TagMiddleware with fn wrap_model(
  _self,
  _ctx,
  call,
  next,
) {
  next(call)
}

///|
impl @agent.Middleware for TagMiddleware with fn wrap_tool(
  _self,
  _ctx,
  call,
  next,
) {
  next(call)
}

///|
impl @agent.Middleware for TagMiddleware with fn after_agent(
  _self,
  _ctx,
  _state,
) {
  []
}

///|
fn dummy_tool(name : String) -> @agent.ToolSpec {
  @agent.ToolSpec::new(name~, description="dummy " + name, run=fn(_args, _ctx) {
    name
  })
}

///|
test "agent_module enforces provider and config bindings statically" {
  let res : Result[@moondi.Container, @moondi.DiError] = Ok(
    @moondi.Container::of([@agent.agent_module()]),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(@moondi.MissingBinding(_)) => ()
    _ => fail("expected MissingBinding when provider/config are absent")
  }
}

///|
test "moondi composes tools, middleware, and memory into Agent" {
  let base = @moondi.Module::new()
    .provide(@agent.provider_key, _ => {
      @fake.Fake::text("ok") as &@moonmuse.Provider
    })
    .provide(@agent.config_key, _ => {
      @agent.AgentConfig::new("di-model", name="di-agent")
    })
  let saver = @moonstate.MemorySaver::new()
  let store = @moonstate.MemoryStore::new()
  let container = @moondi.Container::of([
    base,
    @agent.tool_module(dummy_tool("alpha")),
    @agent.tool_module(dummy_tool("beta")),
    @agent.middleware_module({ tag: "audit", } as &@agent.Middleware),
    @agent.memory_module(
      saver=saver as &@moonstate.Saver,
      store=store as &@moonstate.Store,
    ),
    @agent.agent_module(),
  ])
  let scope = container.open_scope()
  let agent = scope.get(@agent.agent_key)
  assert_eq(agent.name(), "di-agent")
  assert_eq(agent.model(), "di-model")
  assert_eq(agent.saver is Some(_), true)
  let names = agent.runtime().tools.specs().map(s => s.tool.name)
  assert_eq(names.contains("alpha"), true)
  assert_eq(names.contains("beta"), true)
  assert_eq(agent.runtime().middleware.length(), 1)
  assert_eq(agent.runtime().middleware[0].name(), "audit")
  // Override swaps config cleanly without mutating the base container
  let overridden = container.with_value(
    @agent.config_key,
    @agent.AgentConfig::new("override-model", name="alt-agent"),
  )
  let alt_agent = overridden.open_scope().get(@agent.agent_key)
  assert_eq(alt_agent.name(), "alt-agent")
  assert_eq(alt_agent.model(), "override-model")
  assert_eq(scope.get(@agent.agent_key).name(), "di-agent")
}
