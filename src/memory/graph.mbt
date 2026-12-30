///|
/// POLE+O ontology node kinds for the bi-temporal [`ContextGraph`].
#derive(Eq, @debug.Debug)
pub(all) enum PoleKind {
  Person
  Object
  Location
  Event
  Observation
}

///|
/// Label string stored on a `@moonpgq` vertex for a [`PoleKind`].
pub fn PoleKind::label(self : PoleKind) -> String {
  match self {
    Person => "Person"
    Object => "Object"
    Location => "Location"
    Event => "Event"
    Observation => "Observation"
  }
}

///|
/// A bi-temporal fact edge connecting two POLE+O entities.
/// `valid_until == None` indicates the fact is currently open/active.
pub(all) struct TemporalFact {
  subject : String
  subject_kind : PoleKind
  relation : String
  object : String
  object_kind : PoleKind
  valid_from : Int64
  valid_until : Int64?
  edge_id : @moonpgq.Value
}

///|
/// Whether this fact is active at timestamp `as_of`.
pub fn TemporalFact::active_at(self : TemporalFact, as_of : Int64) -> Bool {
  if as_of < self.valid_from {
    return false
  }
  match self.valid_until {
    Some(until) => as_of < until
    None => true
  }
}

///|
/// Bi-temporal POLE+O semantic memory graph backed by `@moonpgq/memory.Store`.
pub struct ContextGraph {
  store : @pgq_mem.Store
  facts : Array[TemporalFact]
  mut next_edge : Int64
}

///|
/// Create an empty [`ContextGraph`].
pub fn ContextGraph::new() -> ContextGraph {
  { store: @pgq_mem.Store::new(), facts: [], next_edge: 1L, }
}

///|
/// Ensure a POLE+O vertex exists in the underlying `@moonpgq` store.
fn ContextGraph::ensure_vertex(
  self : ContextGraph,
  id : String,
  kind : PoleKind,
) -> @moonpgq.Value {
  let vid = @moonpgq.Value::Text(id)
  match self.store.vertex(vid) {
    Some(_) => ()
    None => {
      let v = self.store.add_vertex(kind.label(), Some(vid))
      self.store.put_property(
        @moonpgq.Element::Vertex(v),
        "name",
        @moonpgq.Value::Text(id),
      )
    }
  }
  vid
}

///|
/// Assert a new bi-temporal fact, closing any previously active conflicting fact for
/// `(subject, relation)` by setting its `valid_until = valid_from`.
pub fn ContextGraph::assert_fact(
  self : ContextGraph,
  subject : String,
  subject_kind : PoleKind,
  relation : String,
  object : String,
  object_kind : PoleKind,
  valid_from : Int64,
) -> TemporalFact {
  // Close conflicting active facts for the same (subject, relation).
  for i, f in self.facts {
    if f.subject == subject && f.relation == relation && f.valid_until is None {
      let closed_until = if valid_from > f.valid_from {
        valid_from
      } else {
        f.valid_from
      }
      self.facts[i] = { ..f, valid_until: Some(closed_until), }
      match self.store.edge(f.edge_id) {
        Some(e) =>
          self.store.put_property(
            @moonpgq.Element::Edge(e),
            "valid_until",
            @moonpgq.Value::Int(closed_until),
          )
        None => ()
      }
    }
  }
  let src = self.ensure_vertex(subject, subject_kind)
  let dst = self.ensure_vertex(object, object_kind)
  let eid = @moonpgq.Value::Int(self.next_edge)
  self.next_edge = self.next_edge + 1L
  let edge = self.store.add_edge(src, relation, dst, Some(eid))
  self.store.put_property(
    @moonpgq.Element::Edge(edge),
    "valid_from",
    @moonpgq.Value::Int(valid_from),
  )
  let fact : TemporalFact = {
    subject,
    subject_kind,
    relation,
    object,
    object_kind,
    valid_from,
    valid_until: None,
    edge_id: eid,
  }
  self.facts.push(fact)
  fact
}

///|
/// Return all facts active at timestamp `as_of`, optionally filtered by `subject`.
pub fn ContextGraph::facts_at(
  self : ContextGraph,
  as_of : Int64,
  subject? : String,
) -> Array[TemporalFact] {
  self.facts.filter(f => {
    f.active_at(as_of) &&
    (match subject {
      Some(s) => f.subject == s
      None => true
    })
  })
}

///|
/// Return the underlying `@moonpgq` store size as `(vertices, edges)`.
pub fn ContextGraph::counts(self : ContextGraph) -> (Int32, Int32) {
  (self.store.vertex_count(), self.store.edge_count())
}

///|
/// Execute a Cypher query against the underlying `@moonpgq` store.
pub fn ContextGraph::query(
  self : ContextGraph,
  cypher : StringView,
) -> @cypher.Table raise @moonpgq.Refused {
  @cypher.run(self.store, cypher)
}

///|
pub extend ContextGraph with MemoryTier::{name, remember, recall}

///|
pub impl MemoryTier for ContextGraph with fn name(_self) {
  "graph"
}

///|
pub impl MemoryTier for ContextGraph with fn remember(self, item) {
  for triple in extract_facts(item.content) {
    let _ = self.assert_fact(
      triple.subject,
      triple.subject_kind,
      triple.relation,
      triple.object,
      triple.object_kind,
      item.timestamp,
    )
  }
}

///|
pub impl MemoryTier for ContextGraph with fn recall(self, query, limit, as_of) {
  if limit <= 0 {
    return []
  }
  let q = query.trim().to_lower().to_owned()
  let out : Array[MemoryItem] = []
  for i, f in self.facts {
    if out.length() >= limit {
      break
    }
    if as_of > 0L && !f.active_at(as_of) {
      continue
    }
    let text = f.subject + " " + f.relation + " " + f.object
    if q == "" || text.to_lower().contains(q) {
      out.push(
        MemoryItem::new(
          "fact-" + i.to_string(),
          text,
          tier="graph",
          timestamp=f.valid_from,
        ),
      )
    }
  }
  out
}
