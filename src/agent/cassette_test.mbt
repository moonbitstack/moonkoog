///|
async test "AgentCassette records and replays multi-turn run deterministically" {
  let live = @fake.Fake::new([
    @moonmuse.Reply::new(@moonmuse.Message::assistant("recorded answer")),
  ])
  let cassette = @agent.AgentCassette::new()
  let rec_agent = @agent.create_agent(
    @agent.CassetteProvider::new(live, cassette),
    @agent.AgentConfig::new("test-model"),
  )
  let ans1 = rec_agent.run("hello")
  assert_eq(ans1, "recorded answer")
  assert_eq(cassette.length(), 1)
  assert_eq(live.hits(), 1)

  let unused = @fake.Fake::text("wrong")
  let replay_agent = @agent.create_agent(
    @agent.CassetteProvider::new(unused, cassette.into_replay()),
    @agent.AgentConfig::new("test-model"),
  )
  let ans2 = replay_agent.run("hello")
  assert_eq(ans2, "recorded answer")
  assert_eq(unused.hits(), 0)
}
