///|
test "Options::resolve respects Wins::Base and Wins::Extra symmetrically" {
  let base : @agent.Options = {
    temperature: Some(0.2),
    max_tokens: Some(128),
    choice: @moonmuse.ToolChoice::NoTools,
    stop: ["END"],
    extra: Map([("k", Json::string("base")), ("only_base", Json::number(1.0))]),
  }
  let keep_base = @agent.Options::resolve(
    config=base,
    temperature=0.9,
    max_tokens=512,
    choice=@moonmuse.ToolChoice::Required,
    stop=["STOP"],
    extra=Map([("k", Json::string("extra")), ("only_extra", Json::number(2.0))]),
    wins=@moonknob.Wins::Base,
  )
  assert_eq(keep_base.temperature, Some(0.2))
  assert_eq(keep_base.max_tokens, Some(128))
  assert_eq(keep_base.choice, @moonmuse.ToolChoice::NoTools)
  assert_eq(keep_base.stop, ["END"])
  assert_eq(keep_base.extra.get("k"), Some(Json::string("base")))
  assert_eq(keep_base.extra.get("only_base"), Some(Json::number(1.0)))
  assert_eq(keep_base.extra.get("only_extra"), Some(Json::number(2.0)))

  let keep_extra = @agent.Options::resolve(
    config=base,
    temperature=0.9,
    max_tokens=512,
    choice=@moonmuse.ToolChoice::Required,
    stop=["STOP"],
    extra=Map([("k", Json::string("extra"))]),
    wins=@moonknob.Wins::Extra,
  )
  assert_eq(keep_extra.temperature, Some(0.9))
  assert_eq(keep_extra.max_tokens, Some(512))
  assert_eq(keep_extra.choice, @moonmuse.ToolChoice::Required)
  assert_eq(keep_extra.stop, ["STOP"])
  assert_eq(keep_extra.extra.get("k"), Some(Json::string("extra")))
}

///|
test "Options::resolve and Limits::resolve invoke OnClash::Handle" {
  let base_opts : @agent.Options = {
    ..@agent.default_options,
    temperature: Some(0.1),
  }
  let seen_opt_names : Array[String] = []
  let settled_opts = @agent.Options::resolve(
    config=base_opts,
    temperature=0.8,
    clash=@moonknob.OnClash::Handle(clash => {
      for n in clash.names {
        seen_opt_names.push(n)
      }
      { ..clash.merged, temperature: Some(0.5), }
    }),
  )
  assert_eq(seen_opt_names.contains("temperature"), true)
  assert_eq(settled_opts.temperature, Some(0.5))

  let base_lim = @agent.default_limits.with_iterations(10)
  let seen_lim_names : Array[String] = []
  let settled_lim = @agent.Limits::resolve(
    config=base_lim,
    iterations=25,
    clash=@moonknob.OnClash::Handle(clash => {
      for n in clash.names {
        seen_lim_names.push(n)
      }
      { ..clash.base, iterations: 15, }
    }),
  )
  assert_eq(seen_lim_names.contains("iterations"), true)
  assert_eq(settled_lim.iterations, 15)
}

///|
test "AgentConfig::resolve handles Wins::Base, Wins::Extra, and OnClash::Handle" {
  let base = @agent.AgentConfig::new("base-model", name="alpha").with_instructions(
    "base rule",
  )
  let keep_base = @agent.AgentConfig::resolve(
    config=base,
    name="beta",
    model="override-model",
    instructions="new rule",
    wins=@moonknob.Wins::Base,
  )
  assert_eq(keep_base.name, "alpha")
  assert_eq(keep_base.model, "base-model")
  assert_eq(keep_base.instructions, Some("base rule"))

  let clash_names : Array[String] = []
  let resolved = @agent.AgentConfig::resolve(
    config=base,
    name="beta",
    model="override-model",
    clash=@moonknob.OnClash::Handle(clash => {
      for n in clash.names {
        clash_names.push(n)
      }
      { ..clash.merged, model: "settled-model", }
    }),
  )
  assert_eq(clash_names.contains("name"), true)
  assert_eq(clash_names.contains("model"), true)
  assert_eq(resolved.name, "beta")
  assert_eq(resolved.model, "settled-model")
}
