///|
/// Assemble an `Agent` via `@moondi` modules (`agent_module`, `tool_module`,
/// `middleware_module`, `memory_module`) and typed DI keys.
///
///     moon run src/examples/08-di-assembly --target native
async fn main {
  let base = @moondi.Module::new()
    .provide(@moonkoog.provider_key, _ => {
      @fake.Fake::text("assembled via di") as &@moonmuse.Provider
    })
    .provide(@moonkoog.config_key, _ => {
      @moonkoog.AgentConfig::new("di-model", name="di-agent")
    })
  let container = @moondi.Container::of([
    base,
    @moonkoog.tool_module(@moonkoog.calculator()),
    @moonkoog.middleware_module(
      @middleware.ModelCallLimit::new(limit=4) as &@moonkoog.Middleware,
    ),
    @moonkoog.memory_module(
      saver=@moonstate.MemorySaver::new() as &@moonstate.Saver,
      store=@moonstate.MemoryStore::new() as &@moonstate.Store,
    ),
    @moonkoog.agent_module(),
  ])
  let scope = container.open_scope()
  let agent = scope.get(@moonkoog.agent_key)
  let answer = agent.run("hello", thread="di-1")
  println("agent=\{agent.name()} answer=\{answer}")
  scope.close()
}
