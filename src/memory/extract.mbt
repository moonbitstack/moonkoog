///|
/// Extracted POLE+O relationship triple prior to bi-temporal insertion.
pub(all) struct FactTriple {
  subject : String
  subject_kind : PoleKind
  relation : String
  object : String
  object_kind : PoleKind
}

///|
/// Deterministic rule-based POLE+O fact extractor for simple English statements:
/// - `"<Person> lives in <Location>"`
/// - `"<Person> works at <Object>"`
/// - `"<Person> met <Person>"`
/// - `"<Object> located at <Location>"`
pub fn extract_facts(text : String) -> Array[FactTriple] {
  let out : Array[FactTriple] = []
  for raw_line in text.split(".") {
    let line = raw_line.trim().to_owned()
    if line == "" {
      continue
    }
    match line.find(" lives in ") {
      Some(idx) => {
        let s = line[:idx].trim().to_owned()
        let o = line[idx + 10:].trim().to_owned()
        if s != "" && o != "" {
          out.push({
            subject: s,
            subject_kind: Person,
            relation: "LIVES_IN",
            object: o,
            object_kind: Location,
          })
        }
        continue
      }
      None => ()
    }
    match line.find(" works at ") {
      Some(idx) => {
        let s = line[:idx].trim().to_owned()
        let o = line[idx + 10:].trim().to_owned()
        if s != "" && o != "" {
          out.push({
            subject: s,
            subject_kind: Person,
            relation: "WORKS_AT",
            object: o,
            object_kind: Object,
          })
        }
        continue
      }
      None => ()
    }
    match line.find(" met ") {
      Some(idx) => {
        let s = line[:idx].trim().to_owned()
        let o = line[idx + 5:].trim().to_owned()
        if s != "" && o != "" {
          out.push({
            subject: s,
            subject_kind: Person,
            relation: "MET",
            object: o,
            object_kind: Person,
          })
        }
        continue
      }
      None => ()
    }
    match line.find(" located at ") {
      Some(idx) => {
        let s = line[:idx].trim().to_owned()
        let o = line[idx + 12:].trim().to_owned()
        if s != "" && o != "" {
          out.push({
            subject: s,
            subject_kind: Object,
            relation: "LOCATED_AT",
            object: o,
            object_kind: Location,
          })
        }
      }
      None => ()
    }
  }
  out
}
