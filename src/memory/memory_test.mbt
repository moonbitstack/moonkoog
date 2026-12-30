///|
test "ContextGraph bi-temporal POLE+O facts close on superseding update" {
  let g = @memory.ContextGraph::new()
  let _ = g.assert_fact(
    "Alice",
    @memory.PoleKind::Person,
    "LIVES_IN",
    "Paris",
    @memory.PoleKind::Location,
    10L,
  )
  let _ = g.assert_fact(
    "Alice",
    @memory.PoleKind::Person,
    "LIVES_IN",
    "Berlin",
    @memory.PoleKind::Location,
    20L,
  )
  let at15 = g.facts_at(15L, subject="Alice")
  assert_eq(at15.length(), 1)
  assert_eq(at15[0].object, "Paris")
  let at25 = g.facts_at(25L, subject="Alice")
  assert_eq(at25.length(), 1)
  assert_eq(at25[0].object, "Berlin")
  let (verts, edges) = g.counts()
  assert_eq(verts, 3)
  assert_eq(edges, 2)
}

///|
test "MemoryManager coordinates working, episodic, and graph tiers" {
  let mgr = @memory.MemoryManager::new([
    @memory.WorkingMemory::new(max_items=4),
    @memory.EpisodicMemory::new(),
    @memory.ContextGraph::new(),
  ])
  mgr.remember(
    @memory.MemoryItem::new("m1", "Alice lives in Tokyo.", timestamp=100L),
  )
  mgr.remember(
    @memory.MemoryItem::new("m2", "Alice lives in Kyoto.", timestamp=200L),
  )
  let hits = mgr.recall("Tokyo", limit=5, as_of=150L)
  assert_true(
    hits.any(it => it.tier == "graph" && it.content.contains("Tokyo")),
  )
  let later = mgr.recall("Kyoto", limit=5, as_of=250L)
  assert_true(
    later.any(it => it.tier == "graph" && it.content.contains("Kyoto")),
  )
  let extracted = @memory.extract_facts("Bob works at Acme. Bob met Alice.")
  assert_eq(extracted.length(), 2)
  assert_eq(extracted[0].relation, "WORKS_AT")
  assert_eq(extracted[1].relation, "MET")
}
