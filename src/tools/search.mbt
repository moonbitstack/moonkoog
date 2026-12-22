// Controlled in-memory document search preset tool for agents.

///|
/// Build a bounded keyword-scoring `search` tool over an explicit document
/// corpus `(id, text)` with deterministic top-`limit` ranking and zero network I/O.
pub fn search_corpus(
  corpus : ArrayView[(String, String)],
  limit~ : Int32 = 3,
) -> @agent.ToolSpec {
  let docs = corpus.to_owned()
  @agent.ToolSpec::new(
    name="search",
    description="Search the supplied document corpus by keywords and return top matching snippets.",
    schema=Json::object(
      Map([
        ("type", Json::string("object")),
        (
          "properties",
          Json::object(
            Map([
              ("query", Json::object(Map([("type", Json::string("string"))]))),
            ]),
          ),
        ),
        ("required", Json::array([Json::string("query")])),
      ]),
    ),
    run=fn(args, _context) {
      let query = arg_string(args, "query").unwrap_or("").trim().to_lower()
      if query.length() == 0 {
        return "error: query must be non-empty"
      }
      let terms : Array[String] = []
      for part in query.split(" ") {
        let t = part.to_owned().trim().to_owned()
        if t.length() > 0 {
          terms.push(t)
        }
      }
      let scored : Array[(Int32, String, String)] = []
      for doc in docs {
        let low = doc.1.to_lower()
        let mut hits = 0
        for t in terms {
          if low.contains(t) {
            hits = hits + 1
          }
        }
        if hits > 0 {
          scored.push((hits, doc.0, doc.1))
        }
      }
      scored.sort_by(fn(a, b) { b.0.compare(a.0) })
      let cap = if limit < 1 { 1 } else { limit }
      let lines : Array[String] = []
      let n = if scored.length() < cap { scored.length() } else { cap }
      for i = 0; i < n; i = i + 1 {
        lines.push("[" + scored[i].1 + "] " + scored[i].2)
      }
      if lines.length() == 0 {
        "no matches"
      } else {
        lines.join("\n")
      }
    },
  )
}
