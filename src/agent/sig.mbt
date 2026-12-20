///|
/// Role of a field in a declarative signature.
#derive(Eq, @debug.Debug)
pub(all) enum FieldRole {
  Input
  Rationale
  Output
}

///|
/// Media carrier of a signature field.
#derive(Eq, @debug.Debug)
pub(all) enum FieldMedia {
  Text
  Json
  History
  Image
  Audio
  ToolCalls
  Citations
  Code
}

///|
/// One named field inside a [`SigSpec`].
pub(all) struct FieldSpec {
  name : String
  role : FieldRole
  media : FieldMedia
  description : String
  prefix : String
  required : Bool
  model_type : @moonmodel.Type?
}

///|
/// Build a required text field with the given `name` and `role`.
pub fn FieldSpec::new(
  name : String,
  role : FieldRole,
  media~ : FieldMedia = Text,
  description~ : String = "",
  prefix~ : String = "",
  required~ : Bool = true,
  model_type? : @moonmodel.Type,
) -> FieldSpec {
  {
    name,
    role,
    media,
    description,
    prefix: if prefix == "" {
      name
    } else {
      prefix
    },
    required,
    model_type,
  }
}

///|
/// A copy with a different media carrier.
pub fn FieldSpec::with_media(self : FieldSpec, media : FieldMedia) -> FieldSpec {
  { ..self, media, }
}

///|
/// A copy with a description added.
pub fn FieldSpec::with_desc(
  self : FieldSpec,
  description : String,
) -> FieldSpec {
  { ..self, description, }
}

///|
/// A copy marking the field optional.
pub fn FieldSpec::optional(self : FieldSpec) -> FieldSpec {
  { ..self, required: false, }
}

///|
/// Convert a field's media/type hint to a JSON Schema fragment.
fn field_schema(field : FieldSpec) -> Json {
  let base_type = match field.model_type {
    Some(ty) =>
      match ty {
        @moonmodel.Type::Bool => "boolean"
        @moonmodel.Type::Int | @moonmodel.Type::Big => "integer"
        @moonmodel.Type::Real => "number"
        @moonmodel.Type::List(_) => "array"
        @moonmodel.Type::Dict(_) | @moonmodel.Type::Nest(_) => "object"
        _ => "string"
      }
    None =>
      match field.media {
        Json => "object"
        History | ToolCalls | Citations => "array"
        _ => "string"
      }
  }
  let props : Map[String, Json] = Map([("type", Json::string(base_type))])
  if field.description != "" {
    props["description"] = Json::string(field.description)
  }
  Json::object(props)
}

///|
/// A named declarative constraint attached to a signature output.
/// Lowered automatically to a feedback-driven [`refine`] check at runtime.
pub(all) struct SigConstraint {
  name : String
  check : (Prediction) -> Bool
  feedback : String
}

///|
/// Build a signature constraint.
pub fn SigConstraint::new(
  name : String,
  feedback : String,
  check : (Prediction) -> Bool,
) -> SigConstraint {
  { name, check, feedback, }
}

///|
/// Declarative input -> rationale -> output contract for a model call or agent slot.
pub(all) struct SigSpec {
  name : String
  instructions : String
  fields : Array[FieldSpec]
  constraints : Array[SigConstraint]
}

///|
/// Create an empty signature specification.
pub fn SigSpec::new(
  name : String,
  instructions~ : String = "",
  fields~ : Array[FieldSpec] = [],
  constraints~ : Array[SigConstraint] = [],
) -> SigSpec {
  { name, instructions, fields, constraints, }
}

///|
/// Parse an inline shorthand such as `"history, question -> rationale, answer"`.
/// A field named `rationale`, `reasoning`, or `thought` on the right-hand side is given
/// role [`FieldRole::Rationale`].
pub fn SigSpec::parse(
  spec : String,
  name~ : String = "signature",
  instructions~ : String = "",
) -> SigSpec raise AgentError {
  let parts : Array[String] = []
  for chunk in spec.split("->") {
    parts.push(chunk.trim().to_owned())
  }
  guard parts.length() == 2 else {
    raise refused_at("SigSpec::parse expects exactly one '->' separator")
  }
  let fields : Array[FieldSpec] = []
  for raw in parts[0].split(",") {
    let fname = raw.trim().to_owned()
    if fname != "" {
      let media = if fname == "history" {
        FieldMedia::History
      } else if fname == "image" {
        FieldMedia::Image
      } else if fname == "audio" {
        FieldMedia::Audio
      } else {
        FieldMedia::Text
      }
      fields.push(FieldSpec::new(fname, Input, media~))
    }
  }
  for raw in parts[1].split(",") {
    let fname = raw.trim().to_owned()
    if fname != "" {
      let role = if fname == "rationale" ||
        fname == "reasoning" ||
        fname == "thought" {
        FieldRole::Rationale
      } else {
        FieldRole::Output
      }
      let media = if fname == "citations" {
        FieldMedia::Citations
      } else if fname == "tool_calls" {
        FieldMedia::ToolCalls
      } else if fname == "code" {
        FieldMedia::Code
      } else {
        FieldMedia::Text
      }
      fields.push(FieldSpec::new(fname, role, media~))
    }
  }
  guard fields.any(f => f.role == Output || f.role == Rationale) else {
    raise refused_at("SigSpec::parse requires at least one output field")
  }
  { name, instructions, fields, constraints: [], }
}

///|
/// A copy with updated instructions.
pub fn SigSpec::with_instructions(
  self : SigSpec,
  instructions : String,
) -> SigSpec {
  { ..self, instructions, }
}

///|
/// A copy with a reasoning rationale slot prepended before outputs if not already present.
pub fn SigSpec::with_rationale(
  self : SigSpec,
  name~ : String = "rationale",
  description~ : String = "Step-by-step reasoning before answering",
) -> SigSpec {
  if self.fields.any(f => f.role == Rationale) {
    return self
  }
  let fields : Array[FieldSpec] = []
  let mut inserted = false
  for f in self.fields {
    if !inserted && f.role == Output {
      fields.push(FieldSpec::new(name, Rationale, description~))
      inserted = true
    }
    fields.push(f)
  }
  if !inserted {
    fields.push(FieldSpec::new(name, Rationale, description~))
  }
  { ..self, fields, }
}

///|
/// A copy with one more runtime constraint appended.
pub fn SigSpec::with_constraint(
  self : SigSpec,
  constraint : SigConstraint,
) -> SigSpec {
  let constraints = self.constraints.copy()
  constraints.push(constraint)
  { ..self, constraints, }
}

///|
/// Input fields in declaration order.
pub fn SigSpec::inputs(self : SigSpec) -> Array[FieldSpec] {
  self.fields.filter(f => f.role == Input)
}

///|
/// Rationale fields in declaration order.
pub fn SigSpec::rationales(self : SigSpec) -> Array[FieldSpec] {
  self.fields.filter(f => f.role == Rationale)
}

///|
/// Output fields in declaration order.
pub fn SigSpec::outputs(self : SigSpec) -> Array[FieldSpec] {
  self.fields.filter(f => f.role == Output)
}

///|
/// Both rationale and output fields in wire order.
pub fn SigSpec::target_fields(self : SigSpec) -> Array[FieldSpec] {
  self.fields.filter(f => f.role == Rationale || f.role == Output)
}

///|
/// Project output and rationale fields into a JSON Schema object.
pub fn SigSpec::to_json_schema(self : SigSpec) -> Json {
  let properties : Map[String, Json] = Map([])
  let required : Array[Json] = []
  for f in self.target_fields() {
    properties[f.name] = field_schema(f)
    if f.required {
      required.push(Json::string(f.name))
    }
  }
  Json::object(
    Map([
      ("type", Json::string("object")),
      ("properties", Json::object(properties)),
      ("required", Json::array(required)),
    ]),
  )
}

///|
/// Build a [`SigSpec`] from an existing legacy [`Structured`] descriptor.
pub fn SigSpec::from_structured(spec : Structured) -> SigSpec {
  let fields : Array[FieldSpec] = [FieldSpec::new("input", Input)]
  match spec.schema {
    Object(root) =>
      match root.get("properties") {
        Some(Object(props)) => {
          let req : Array[String] = match root.get("required") {
            Some(Array(items)) =>
              items.filter_map(item => {
                match item {
                  String(s) => Some(s)
                  _ => None
                }
              })
            _ => []
          }
          for k, _ in props {
            fields.push(FieldSpec::new(k, Output, required=req.contains(k)))
          }
        }
        _ => fields.push(FieldSpec::new("json", Output, media=Json))
      }
    _ => fields.push(FieldSpec::new("json", Output, media=Json))
  }
  SigSpec::new(spec.name, fields~)
}

///|
/// A typed signature binding input/output codecs onto a [`SigSpec`].
pub struct Signature[In, Out] {
  spec : SigSpec
  encode : (In) -> Map[String, Json]
  decode : (Prediction) -> Out raise AgentError
}

///|
/// Construct a typed signature from a [`SigSpec`] and codecs.
pub fn[In, Out] Signature::new(
  spec : SigSpec,
  encode : (In) -> Map[String, Json],
  decode : (Prediction) -> Out raise AgentError,
) -> Signature[In, Out] {
  { spec, encode, decode, }
}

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
