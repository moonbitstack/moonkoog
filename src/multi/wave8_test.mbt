///|
async test "multi: parallel_fanout, reviewer loop, and debate consensus" {
  let w1 = @agent.create_agent(
    @fake.Fake::new([@moonmuse.Reply::new(@moonmuse.Message::assistant("A"))]),
    @agent.AgentConfig::new("m", name="w1"),
  )
  let w2 = @agent.create_agent(
    @fake.Fake::new([@moonmuse.Reply::new(@moonmuse.Message::assistant("B"))]),
    @agent.AgentConfig::new("m", name="w2"),
  )
  let fan = @agent.create_agent(
    @fake.Fake::new([]),
    @multi.parallel_fanout(
      @agent.AgentConfig::new("m", name="fan"),
      [w1, w2],
      separator="|",
    ),
  )
  assert_eq(fan.run("go"), "A|B")

  let gen = @agent.create_agent(
    @fake.Fake::new([
      @moonmuse.Reply::new(@moonmuse.Message::assistant("draft-1")),
      @moonmuse.Reply::new(@moonmuse.Message::assistant("draft-2")),
    ]),
    @agent.AgentConfig::new("m", name="gen"),
  )
  let eval_a = @agent.create_agent(
    @fake.Fake::new([
      @moonmuse.Reply::new(@moonmuse.Message::assistant("needs detail")),
      @moonmuse.Reply::new(@moonmuse.Message::assistant("PASS")),
    ]),
    @agent.AgentConfig::new("m", name="eval"),
  )
  let rev = @agent.create_agent(
    @fake.Fake::new([]),
    @multi.reviewer(
      @agent.AgentConfig::new("m", name="rev"),
      gen,
      eval_a,
      max_rounds=3,
    ),
  )
  assert_eq(rev.run("write"), "draft-2")

  let d1 = @agent.create_agent(
    @fake.Fake::new([@moonmuse.Reply::new(@moonmuse.Message::assistant("42"))]),
    @agent.AgentConfig::new("m", name="d1"),
  )
  let d2 = @agent.create_agent(
    @fake.Fake::new([@moonmuse.Reply::new(@moonmuse.Message::assistant("41"))]),
    @agent.AgentConfig::new("m", name="d2"),
  )
  let d3 = @agent.create_agent(
    @fake.Fake::new([@moonmuse.Reply::new(@moonmuse.Message::assistant("42"))]),
    @agent.AgentConfig::new("m", name="d3"),
  )
  let deb = @agent.create_agent(
    @fake.Fake::new([]),
    @multi.debate(@agent.AgentConfig::new("m", name="deb"), [d1, d2, d3]),
  )
  assert_eq(deb.run("q"), "42")
}
