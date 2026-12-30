///|
/// A citation attached to a grounded prediction.
#derive(Eq, @debug.Debug)
pub(all) struct Citation {
  source : String
  snippet : String
  score : Double
}

///|
/// Construct a citation.
pub fn Citation::new(
  source : String,
  snippet : String,
  score~ : Double = 1.0,
) -> Citation {
  { source, snippet, score, }
}

///|
/// Serialize a citation as JSON.
pub fn Citation::to_json(self : Citation) -> Json {
  Json::object(
    Map([
      ("source", Json::string(self.source)),
      ("snippet", Json::string(self.snippet)),
      ("score", Json::number(self.score)),
    ]),
  )
}

///|
/// A single few-shot demonstration example carrying inputs, expected outputs,
/// optional reasoning chain, and optional tool trace.
pub(all) struct Demo {
  inputs : Map[String, Json]
  outputs : Map[String, Json]
  rationale : String?
  tool_trace : Array[String]
  score : Double
}

///|
/// Build a demonstration example.
pub fn Demo::new(
  inputs : Map[String, Json],
  outputs : Map[String, Json],
  rationale? : String,
  tool_trace~ : Array[String] = [],
  score~ : Double = 1.0,
) -> Demo {
  { inputs, outputs, rationale, tool_trace, score, }
}

///|
/// Attach a reasoning rationale string.
pub fn Demo::with_rationale(self : Demo, rationale : String) -> Demo {
  { ..self, rationale: Some(rationale), }
}

///|
/// Serialize a demonstration to JSON.
pub fn Demo::to_json(self : Demo) -> Json {
  let obj : Map[String, Json] = Map([
    ("inputs", Json::object(self.inputs)),
    ("outputs", Json::object(self.outputs)),
    ("tool_trace", Json::array(self.tool_trace.map(Json::string))),
    ("score", Json::number(self.score)),
  ])
  match self.rationale {
    Some(r) => obj["rationale"] = Json::string(r)
    None => ()
  }
  Json::object(obj)
}

///|
/// Decode a demonstration from JSON.
pub fn Demo::from_json(json : Json) -> Demo raise AgentError {
  guard json is Object(obj) else {
    raise refused_at("Demo::from_json expected an object")
  }
  let inputs = match obj.get("inputs") {
    Some(Object(m)) => m
    _ => Map([])
  }
  let outputs = match obj.get("outputs") {
    Some(Object(m)) => m
    _ => Map([])
  }
  let rationale = match obj.get("rationale") {
    Some(String(s)) => Some(s)
    _ => None
  }
  let tool_trace : Array[String] = match obj.get("tool_trace") {
    Some(Array(items)) =>
      items.filter_map(item => {
        match item {
          String(s) => Some(s)
          _ => None
        }
      })
    _ => []
  }
  let score = match obj.get("score") {
    Some(Number(n, ..)) => n
    _ => 1.0
  }
  { inputs, outputs, rationale, tool_trace, score, }
}

///|
/// Structured result produced by running a signature through an [`Adapter`].
pub(all) struct Prediction {
  fields : Map[String, Json]
  rationale : String?
  citations : Array[Citation]
  raw : String
  tokens : Int32
  latency_us : Double
}

///|
/// Construct a prediction.
pub fn Prediction::new(
  fields : Map[String, Json],
  rationale? : String,
  citations~ : Array[Citation] = [],
  raw~ : String = "",
  tokens~ : Int32 = 0,
  latency_us~ : Double = 0.0,
) -> Prediction {
  { fields, rationale, citations, raw, tokens, latency_us, }
}

///|
/// Index a prediction field by name (`pred["answer"]`).
#alias("_[_]")
pub fn Prediction::at(self : Prediction, key : String) -> Json {
  self.fields.get(key).unwrap_or(Json::null())
}

///|
/// Optional lookup of a prediction field.
pub fn Prediction::get(self : Prediction, key : String) -> Json? {
  self.fields.get(key)
}

///|
/// Read a field as string, rendering non-string JSON via `@moonjson.dumps`.
pub fn Prediction::get_str(self : Prediction, key : String) -> String {
  match self.fields.get(key) {
    Some(String(s)) => s
    Some(Null) | None => ""
    Some(other) => @moonjson.dumps(other)
  }
}

///|
/// Return a copy with one field updated.
pub fn Prediction::with_field(
  self : Prediction,
  key : String,
  value : Json,
) -> Prediction {
  let fields = self.fields.copy()
  fields[key] = value
  { ..self, fields, }
}

///|
/// Convert prediction fields to a JSON object.
pub fn Prediction::to_json(self : Prediction) -> Json {
  Json::object(self.fields)
}

///|
/// Score a prediction in `[0.0, 1.0]` and optionally return diagnostic feedback for refinement.
pub type RewardFn = (Prediction) -> (Double, String?)
