///|
/// Unified record stored and recalled across memory tiers.
pub(all) struct MemoryItem {
  id : String
  content : String
  tier : String
  timestamp : Int64
  score : Double
  meta : Map[String, String]
}

///|
/// Construct a memory item.
pub fn MemoryItem::new(
  id : String,
  content : String,
  tier~ : String = "working",
  timestamp~ : Int64 = 0L,
  score~ : Double = 1.0,
  meta~ : Map[String, String] = Map([]),
) -> MemoryItem {
  { id, content, tier, timestamp, score, meta, }
}

///|
/// Open contract for any memory tier (working buffer, episodic RAG, semantic graph, or custom).
pub(open) trait MemoryTier {
  fn name(Self) -> String
  fn remember(Self, MemoryItem) -> Unit
  fn recall(Self, query : String, limit : Int32, as_of : Int64) -> Array[
    MemoryItem,
  ]
}

///|
/// Short-term sliding-window working memory tier.
pub struct WorkingMemory {
  max_items : Int32
  items : Array[MemoryItem]
}

///|
/// Construct a [`WorkingMemory`] retaining the most recent `max_items`.
pub fn WorkingMemory::new(max_items~ : Int32 = 32) -> WorkingMemory {
  { max_items, items: [], }
}

///|
pub extend WorkingMemory with MemoryTier::{name, remember, recall}

///|
pub impl MemoryTier for WorkingMemory with fn name(_self) {
  "working"
}

///|
pub impl MemoryTier for WorkingMemory with fn remember(self, item) {
  self.items.push(item)
  if self.max_items > 0 {
    while self.items.length() > self.max_items {
      let _ = self.items.remove(0)
    }
  }
}

///|
pub impl MemoryTier for WorkingMemory with fn recall(self, query, limit, _as_of) {
  if limit <= 0 {
    return []
  }
  let q = query.trim().to_lower().to_owned()
  let out : Array[MemoryItem] = []
  let mut idx = self.items.length() - 1
  while idx >= 0 && out.length() < limit {
    let it = self.items[idx]
    if q == "" || it.content.to_lower().contains(q) {
      out.push(it)
    }
    idx = idx - 1
  }
  out
}

///|
/// Mid-term episodic memory tier backed by `@sparse.SparseIndex` (BM25).
pub struct EpisodicMemory {
  index : @sparse.SparseIndex
  by_id : Map[String, MemoryItem]
}

///|
/// Construct an [`EpisodicMemory`] tier.
pub fn EpisodicMemory::new() -> EpisodicMemory {
  { index: @sparse.SparseIndex::new(), by_id: Map([]), }
}

///|
pub extend EpisodicMemory with MemoryTier::{name, remember, recall}

///|
pub impl MemoryTier for EpisodicMemory with fn name(_self) {
  "episodic"
}

///|
pub impl MemoryTier for EpisodicMemory with fn remember(self, item) {
  self.by_id[item.id] = item
  self.index.add(@moonrag.Document::new(item.content, id=item.id))
}

///|
pub impl MemoryTier for EpisodicMemory with fn recall(
  self,
  query,
  limit,
  _as_of,
) {
  if limit <= 0 {
    return []
  }
  let hits = self.index.search(query, limit~)
  let out : Array[MemoryItem] = []
  for h in hits {
    match h.document.id {
      Some(id) =>
        match self.by_id.get(id) {
          Some(item) => out.push({ ..item, score: h.score, })
          None => ()
        }
      None => ()
    }
  }
  out
}

///|
/// Three-tier memory coordinator unifying working, episodic, semantic graph, and custom tiers.
pub struct MemoryManager {
  tiers : Array[&MemoryTier]
}

///|
/// Construct a [`MemoryManager`] over the given ordered tiers.
pub fn MemoryManager::new(tiers : Array[&MemoryTier]) -> MemoryManager {
  { tiers, }
}

///|
/// Record `item` into every registered tier.
pub fn MemoryManager::remember(self : MemoryManager, item : MemoryItem) -> Unit {
  for tier in self.tiers {
    tier.remember(item)
  }
}

///|
/// Recall items across all tiers, merging up to `limit` results per tier.
pub fn MemoryManager::recall(
  self : MemoryManager,
  query : String,
  limit~ : Int32 = 5,
  as_of~ : Int64 = 0L,
) -> Array[MemoryItem] {
  let out : Array[MemoryItem] = []
  for tier in self.tiers {
    for item in tier.recall(query, limit, as_of) {
      out.push(item)
    }
  }
  out
}
