///|
/// Provenance metadata stored with a [`CompiledProfile`].
#derive(Eq, @debug.Debug)
pub(all) struct CompileMeta {
  optimizer : String
  score : Double
  baseline_score : Double
  trials : Int32
  seed : UInt64
  notes : String
}

///|
/// Empty compilation metadata.
pub fn CompileMeta::empty() -> CompileMeta {
  {
    optimizer: "",
    score: 0.0,
    baseline_score: 0.0,
    trials: 0,
    seed: 0UL,
    notes: "",
  }
}

///|
/// Serialize metadata as JSON.
pub fn CompileMeta::to_json(self : CompileMeta) -> Json {
  Json::object(
    Map([
      ("optimizer", Json::string(self.optimizer)),
      ("score", Json::number(self.score)),
      ("baseline_score", Json::number(self.baseline_score)),
      ("trials", Json::number(self.trials.to_double())),
      ("seed", Json::string(self.seed.to_string())),
      ("notes", Json::string(self.notes)),
    ]),
  )
}

///|
/// Parse an unsigned base-10 integer string without raising.
fn parse_u64(s : String) -> UInt64 {
  let mut acc = 0UL
  for ch in s {
    if ch >= '0' && ch <= '9' {
      acc = acc * 10UL + (ch.to_int() - '0'.to_int()).to_uint64()
    } else {
      break
    }
  }
  acc
}

///|
/// Decode metadata from JSON.
pub fn CompileMeta::from_json(json : Json) -> CompileMeta {
  match json {
    Object(obj) => {
      let optimizer = match obj.get("optimizer") {
        Some(String(s)) => s
        _ => ""
      }
      let score = match obj.get("score") {
        Some(Number(n, ..)) => n
        _ => 0.0
      }
      let baseline_score = match obj.get("baseline_score") {
        Some(Number(n, ..)) => n
        _ => 0.0
      }
      let trials = match obj.get("trials") {
        Some(Number(n, ..)) => n.to_int()
        _ => 0
      }
      let seed = match obj.get("seed") {
        Some(String(s)) => parse_u64(s)
        Some(Number(n, ..)) => n.to_int64().reinterpret_as_uint64()
        _ => 0UL
      }
      let notes = match obj.get("notes") {
        Some(String(s)) => s
        _ => ""
      }
      { optimizer, score, baseline_score, trials, seed, notes, }
    }
    _ => CompileMeta::empty()
  }
}

///|
/// Lightweight, training-dependency-free artifact emitted by `moonkoog/tune`
/// and consumed directly by any `moonkoog` agent at runtime.
pub(all) struct CompiledProfile {
  slots : Map[String, SlotPatch]
  meta : CompileMeta
}

///|
/// Empty profile with no slot overrides.
pub fn CompiledProfile::empty() -> CompiledProfile {
  { slots: Map([]), meta: CompileMeta::empty(), }
}

///|
/// Create a profile carrying `slots` and `meta`.
pub fn CompiledProfile::new(
  slots : Map[String, SlotPatch],
  meta~ : CompileMeta = CompileMeta::empty(),
) -> CompiledProfile {
  { slots, meta, }
}

///|
/// Index a slot patch (`profile["planner"]`), returning an empty patch when absent.
#alias("_[_]")
pub fn CompiledProfile::at(self : CompiledProfile, path : String) -> SlotPatch {
  self.slots.get(path).unwrap_or(SlotPatch::empty())
}

///|
/// Optional lookup for a slot patch.
pub fn CompiledProfile::get(
  self : CompiledProfile,
  path : String,
) -> SlotPatch? {
  self.slots.get(path)
}

///|
/// Return a copy with one slot patch installed.
pub fn CompiledProfile::with_slot(
  self : CompiledProfile,
  path : String,
  patch : SlotPatch,
) -> CompiledProfile {
  let slots = self.slots.copy()
  slots[path] = patch
  { ..self, slots, }
}

///|
/// Merge another profile on top of `self` (`other` wins per slot).
pub fn CompiledProfile::merge(
  self : CompiledProfile,
  other : CompiledProfile,
) -> CompiledProfile {
  let slots = self.slots.copy()
  for k, v in other.slots {
    slots[k] = v
  }
  { slots, meta: other.meta, }
}

///|
/// Return a copy whose slot paths have `old_prefix` replaced by `new_prefix`.
pub fn CompiledProfile::remap_prefix(
  self : CompiledProfile,
  old_prefix : String,
  new_prefix : String,
) -> CompiledProfile {
  let slots : Map[String, SlotPatch] = Map([])
  for k, v in self.slots {
    let nk = if old_prefix != "" && k.has_prefix(old_prefix) {
      new_prefix + k[old_prefix.length():].to_owned()
    } else {
      k
    }
    slots[nk] = v
  }
  { slots, meta: self.meta, }
}

///|
/// Serialize the profile to strict JSON text.
pub fn CompiledProfile::save_json(self : CompiledProfile) -> String {
  let slot_obj : Map[String, Json] = Map([])
  for k, v in self.slots {
    slot_obj[k] = v.to_json()
  }
  @moonjson.dumps(
    Json::object(
      Map([("slots", Json::object(slot_obj)), ("meta", self.meta.to_json())]),
    ),
  )
}

///|
/// Deserialize a profile from JSON text.
pub fn CompiledProfile::load_json(
  text : String,
) -> CompiledProfile raise AgentError {
  let parsed = @moonjson.loads(text, flavor=@moonjson.strict) catch {
    _ => raise refused_at("CompiledProfile::load_json parse error")
  }
  guard parsed is Object(obj) else {
    raise refused_at("CompiledProfile::load_json expected an object")
  }
  let slots : Map[String, SlotPatch] = Map([])
  match obj.get("slots") {
    Some(Object(m)) =>
      for k, v in m {
        slots[k] = SlotPatch::from_json(v)
      }
    _ => ()
  }
  let meta = match obj.get("meta") {
    Some(m) => CompileMeta::from_json(m)
    None => CompileMeta::empty()
  }
  { slots, meta, }
}
