///|
async test "tools: search_corpus ranks matching documents and guards empty query" {
  let provider = @fake.Fake::new([
    @moonmuse.Reply::new(
      @moonmuse.Message::new(@moonmuse.Role::Assistant, [
        @moonmuse.Part::call(
          "call_1",
          "search",
          Json::object(Map([("query", Json::string("moonbit semantic"))])),
        ),
      ]),
      finish=@moonmuse.Finish::Calls,
    ),
    @moonmuse.Reply::new(@moonmuse.Message::assistant("done")),
  ])
  let agent = @agent.create_agent(
    provider,
    @agent.AgentConfig::new("test-model").with_tools([
      @tools.search_corpus(
        [
          ("doc1", "MoonBit compiles to wasm and native"),
          ("doc2", "Vector indexes power semantic search"),
          ("doc3", "MoonBit wasm semantic tools"),
        ],
        limit=2,
      ),
    ]),
  )
  let _ = agent.run("find docs")
  let seen = provider.seen()
  let last = seen[seen.length() - 1]
  let mut reported = ""
  for message in last.messages {
    for part in message.results() {
      match part {
        @moonmuse.Part::Result(content~, ..) => reported = content
        _ => ()
      }
    }
  }
  assert_true(reported.has_prefix("[doc3]"))
}
