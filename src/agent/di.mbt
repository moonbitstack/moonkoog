///|
/// Typed `@moondi` binding keys for assembling an [`Agent`] without erasing types
/// or mutating shared global registries.
pub let provider_key : @moondi.Key[&@moonmuse.Provider] = @moondi.key(
  "moonkoog.provider",
)

///|
pub let config_key : @moondi.Key[AgentConfig] = @moondi.key("moonkoog.config")

///|
pub let saver_key : @moondi.Key[&@moonstate.Saver] = @moondi.key(
  "moonkoog.saver",
)

///|
pub let store_key : @moondi.Key[&@moonstate.Store] = @moondi.key(
  "moonkoog.store",
)

///|
pub let executor_key : @moondi.Key[&@moonstate.Executor] = @moondi.key(
  "moonkoog.executor",
)

///|
pub let tools_key : @moondi.SetKey[ToolSpec] = @moondi.set_key("moonkoog.tools")

///|
pub let middleware_key : @moondi.SetKey[&Middleware] = @moondi.set_key(
  "moonkoog.middleware",
)

///|
pub let agent_key : @moondi.Key[Agent] = @moondi.key("moonkoog.agent")

///|
/// Assemble an [`Agent`] from a `@moondi.Scope`, merging any multibound tools
/// and middleware onto [`config_key`] and wiring optional checkpoint/memory
/// components (`saver_key`, `store_key`, `executor_key`).
pub fn resolve_agent(scope : @moondi.Scope) -> Agent raise {
  let provider = scope.get(provider_key)
  let mut cfg = scope.get(config_key)
  let extra_tools : Array[ToolSpec] = scope.get_set(tools_key) catch { _ => [] }
  if extra_tools.length() > 0 {
    cfg = cfg.with_tools(extra_tools)
  }
  let extra_mw : Array[&Middleware] = scope.get_set(middleware_key) catch {
    _ => []
  }
  for mw in extra_mw {
    cfg = cfg.with_middleware(mw)
  }
  let saver = scope.try_get(saver_key)
  let store = scope.try_get(store_key)
  let executor = scope.try_get(executor_key)
  create_agent(provider, cfg, saver?, store?, executor?)
}

///|
/// Register [`agent_key`] in a `@moondi.Module` with explicit static dependencies
/// on [`provider_key`] and [`config_key`] so `Module::check` catches missing
/// bindings and captive lifetimes before runtime.
pub fn agent_module(
  lifetime~ : @moondi.Lifetime = @moondi.Lifetime::Scoped,
) -> @moondi.Module {
  @moondi.Module::new().provide(agent_key, resolve_agent, lifetime~, deps=[
    provider_key.id(),
    config_key.id(),
  ])
}

///|
/// Contribute a [`ToolSpec`] to [`tools_key`] via `@moondi` set multibinding.
pub fn tool_module(
  spec : ToolSpec,
  lifetime~ : @moondi.Lifetime = @moondi.Lifetime::Singleton,
) -> @moondi.Module {
  @moondi.Module::new().into_set(tools_key, _ => spec, lifetime~)
}

///|
/// Contribute a [`Middleware`] to [`middleware_key`] via `@moondi` set
/// multibinding.
pub fn middleware_module(
  mw : &Middleware,
  lifetime~ : @moondi.Lifetime = @moondi.Lifetime::Singleton,
) -> @moondi.Module {
  @moondi.Module::new().into_set(middleware_key, _ => mw, lifetime~)
}

///|
/// Register optional [`saver_key`] and/or [`store_key`] bindings for agent
/// checkpointing and cross-thread memory.
pub fn memory_module(
  saver? : &@moonstate.Saver,
  store? : &@moonstate.Store,
  lifetime~ : @moondi.Lifetime = @moondi.Lifetime::Scoped,
) -> @moondi.Module {
  let mut mod = @moondi.Module::new()
  match saver {
    Some(s) => mod = mod.provide(saver_key, _ => s, lifetime~)
    None => ()
  }
  match store {
    Some(st) => mod = mod.provide(store_key, _ => st, lifetime~)
    None => ()
  }
  mod
}
