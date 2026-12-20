///|
/// Wire-format bridge between a [`SigSpec`] and provider [`@moonmuse.Request`] / [`@moonmuse.Reply`].
pub(open) trait Adapter {
  fn name(Self) -> String
  fn format_request(
    Self,
    model : String,
    sig : SigSpec,
    inputs : Map[String, Json],
    demos~ : Array[Demo],
    instructions? : String,
    feedback? : String,
    options~ : Options,
  ) -> @moonmuse.Request
  fn parse_reply(Self, sig : SigSpec, reply : @moonmuse.Reply) -> Prediction raise AgentError
}

///|
/// Render a JSON value cleanly for prompt fields.
fn render_field_value(value : Json) -> String {
  match value {
    String(s) => s
    Null => ""
    other => @moonjson.dumps(other)
  }
}

///|
/// Resolve effective instructions (explicit override wins over signature default).
fn effective_instructions(sig : SigSpec, override_ : String?) -> String {
  match override_ {
    Some(s) if s != "" => s
    _ => sig.instructions
  }
}

///|
/// Parse a text field back into JSON, keeping plain strings intact.
fn decode_field_text(field : FieldSpec, raw : String) -> Json {
  let trimmed = raw.trim().to_owned()
  match field.media {
    Json | History | ToolCalls | Citations =>
      @moonjson.loads(trimmed, @moonjson.strict) catch {
        _ => Json::string(trimmed)
      }
    _ =>
      match field.model_type {
        Some(@moonmodel.Type::Int | @moonmodel.Type::Big) =>
          @moonjson.loads(trimmed, @moonjson.strict) catch {
            _ => Json::string(trimmed)
          }
        Some(@moonmodel.Type::Real | @moonmodel.Type::Bool) =>
          @moonjson.loads(trimmed, @moonjson.strict) catch {
            _ => Json::string(trimmed)
          }
        Some(@moonmodel.Type::List(_) | @moonmodel.Type::Dict(_)) =>
          @moonjson.loads(trimmed, @moonjson.strict) catch {
            _ => Json::string(trimmed)
          }
        _ => Json::string(trimmed)
      }
  }
}

///|
/// Build a `@moonmuse.Request` from options and messages.
fn build_request(
  model : String,
  messages : Array[@moonmuse.Message],
  options : Options,
  tools~ : Array[@moonmuse.Tool] = [],
  choice~ : @moonmuse.ToolChoice = @moonmuse.ToolChoice::Auto,
) -> @moonmuse.Request {
  match (options.temperature, options.max_tokens) {
    (Some(temperature), Some(max_tokens)) =>
      @moonmuse.Request::new(
        model,
        messages,
        tools~,
        choice~,
        temperature~,
        max_tokens~,
        stop=options.stop,
        extra=options.extra,
      )
    (Some(temperature), None) =>
      @moonmuse.Request::new(
        model,
        messages,
        tools~,
        choice~,
        temperature~,
        stop=options.stop,
        extra=options.extra,
      )
    (None, Some(max_tokens)) =>
      @moonmuse.Request::new(
        model,
        messages,
        tools~,
        choice~,
        max_tokens~,
        stop=options.stop,
        extra=options.extra,
      )
    (None, None) =>
      @moonmuse.Request::new(
        model,
        messages,
        tools~,
        choice~,
        stop=options.stop,
        extra=options.extra,
      )
  }
}

///|
/// Count total tokens reported in reply usage.
fn usage_tokens(usage : @moonmuse.Usage) -> Int32 {
  usage.input.unwrap_or(0) + usage.output.unwrap_or(0)
}

///|
/// Delimited `[[ ## field ## ]]` chat adapter with automatic fallback to [`JsonAdapter`].
pub struct ChatAdapter {
  fallback_json : Bool
}

///|
/// Construct a [`ChatAdapter`].
pub fn ChatAdapter::new(fallback_json~ : Bool = true) -> ChatAdapter {
  { fallback_json, }
}

///|
pub extend ChatAdapter with Adapter::{name, format_request, parse_reply}

///|
fn format_chat_block(name : String, value : String) -> String {
  "[[ ## " + name + " ## ]]\n" + value
}

///|
pub impl Adapter for ChatAdapter with fn name(_self) {
  "chat"
}

///|
pub impl Adapter for ChatAdapter with fn format_request(
  _self,
  model,
  sig,
  inputs,
  demos~,
  instructions?,
  feedback?,
  options~,
) {
  let sys = StringBuilder()
  let inst = effective_instructions(sig, instructions)
  if inst != "" {
    sys.write_string(inst + "\n\n")
  }
  sys.write_string("Respond using the exact field markers:\n")
  for f in sig.target_fields() {
    sys.write_string("[[ ## " + f.name + " ## ]]\n")
    if f.description != "" {
      sys.write_string("(" + f.description + ")\n")
    }
  }
  sys.write_string("[[ ## completed ## ]]")
  let messages : Array[@moonmuse.Message] = [
    @moonmuse.Message::system(sys.to_string()),
  ]
  for demo in demos {
    let user_parts : Array[String] = []
    for f in sig.inputs() {
      match demo.inputs.get(f.name) {
        Some(v) =>
          user_parts.push(format_chat_block(f.name, render_field_value(v)))
        None => ()
      }
    }
    let asst_parts : Array[String] = []
    for f in sig.target_fields() {
      if f.role == Rationale {
        match demo.rationale {
          Some(r) => asst_parts.push(format_chat_block(f.name, r))
          None => ()
        }
      } else {
        match demo.outputs.get(f.name) {
          Some(v) =>
            asst_parts.push(format_chat_block(f.name, render_field_value(v)))
          None => ()
        }
      }
    }
    asst_parts.push("[[ ## completed ## ]]")
    messages.push(@moonmuse.Message::user(user_parts.join("\n\n")))
    messages.push(@moonmuse.Message::assistant(asst_parts.join("\n\n")))
  }
  let cur_parts : Array[String] = []
  for f in sig.inputs() {
    match inputs.get(f.name) {
      Some(v) =>
        cur_parts.push(format_chat_block(f.name, render_field_value(v)))
      None => ()
    }
  }
  match feedback {
    Some(fb) if fb != "" =>
      cur_parts.push("Feedback from previous attempt:\n" + fb)
    _ => ()
  }
  messages.push(@moonmuse.Message::user(cur_parts.join("\n\n")))
  build_request(model, messages, options)
}

///|
fn parse_chat_markers(text : String) -> Map[String, String] {
  let sections : Map[String, String] = Map([])
  let mut current : String? = None
  let buf = StringBuilder()
  for raw_line in text.split("\n") {
    let line = raw_line.trim().to_owned()
    if line.has_prefix("[[ ## ") && line.has_suffix(" ## ]]") {
      match current {
        Some(k) => sections[k] = buf.to_string().trim().to_owned()
        None => ()
      }
      buf.reset()
      let key = line[6:line.length() - 6].trim().to_owned()
      if key == "completed" {
        current = None
      } else {
        current = Some(key)
      }
    } else if current is Some(_) {
      if buf.to_string().length() > 0 {
        buf.write_string("\n")
      }
      buf.write_string(raw_line.to_owned())
    }
  }
  match current {
    Some(k) => sections[k] = buf.to_string().trim().to_owned()
    None => ()
  }
  sections
}

///|
pub impl Adapter for ChatAdapter with fn parse_reply(self, sig, reply) {
  let text = reply.text()
  let sections = parse_chat_markers(text)
  if sections.length() == 0 && self.fallback_json {
    return JsonAdapter::new().parse_reply(sig, reply)
  }
  let fields : Map[String, Json] = Map([])
  let mut rationale : String? = None
  for f in sig.target_fields() {
    match sections.get(f.name) {
      Some(v) => {
        if f.role == Rationale {
          rationale = Some(v)
        }
        fields[f.name] = decode_field_text(f, v)
      }
      None => ()
    }
  }
  if fields.length() == 0 && self.fallback_json {
    return JsonAdapter::new().parse_reply(sig, reply)
  }
  Prediction::new(
    fields,
    rationale?,
    raw=text,
    tokens=usage_tokens(reply.usage),
  )
}

///|
/// XML tag adapter (`<field>...</field>`), safe for code blocks and unescaped prose.
pub struct XmlAdapter {}

///|
/// Construct an [`XmlAdapter`].
pub fn XmlAdapter::new() -> XmlAdapter {
  XmlAdapter::{ }
}

///|
pub extend XmlAdapter with Adapter::{name, format_request, parse_reply}

///|
pub impl Adapter for XmlAdapter with fn name(_self) {
  "xml"
}

///|
fn wrap_xml(tag : String, body : String) -> String {
  "<" + tag + ">\n" + body + "\n</" + tag + ">"
}

///|
fn extract_xml(text : String, tag : String) -> String? {
  let open = "<" + tag + ">"
  let close = "</" + tag + ">"
  match text.find(open) {
    Some(start) => {
      let body_start = start + open.length()
      let rest = text[body_start:].to_owned()
      match rest.find(close) {
        Some(end) => Some(rest[:end].trim().to_owned())
        None => None
      }
    }
    None => None
  }
}

///|
pub impl Adapter for XmlAdapter with fn format_request(
  _self,
  model,
  sig,
  inputs,
  demos~,
  instructions?,
  feedback?,
  options~,
) {
  let sys = StringBuilder()
  let inst = effective_instructions(sig, instructions)
  if inst != "" {
    sys.write_string(inst + "\n\n")
  }
  sys.write_string("Wrap each output field in XML tags:\n")
  for f in sig.target_fields() {
    sys.write_string("<" + f.name + ">...</" + f.name + ">\n")
  }
  let messages : Array[@moonmuse.Message] = [
    @moonmuse.Message::system(sys.to_string()),
  ]
  for demo in demos {
    let u = StringBuilder()
    for f in sig.inputs() {
      match demo.inputs.get(f.name) {
        Some(v) =>
          u.write_string(wrap_xml(f.name, render_field_value(v)) + "\n")
        None => ()
      }
    }
    let a = StringBuilder()
    for f in sig.target_fields() {
      if f.role == Rationale {
        match demo.rationale {
          Some(r) => a.write_string(wrap_xml(f.name, r) + "\n")
          None => ()
        }
      } else {
        match demo.outputs.get(f.name) {
          Some(v) =>
            a.write_string(wrap_xml(f.name, render_field_value(v)) + "\n")
          None => ()
        }
      }
    }
    messages.push(@moonmuse.Message::user(u.to_string()))
    messages.push(@moonmuse.Message::assistant(a.to_string()))
  }
  let cur = StringBuilder()
  for f in sig.inputs() {
    match inputs.get(f.name) {
      Some(v) =>
        cur.write_string(wrap_xml(f.name, render_field_value(v)) + "\n")
      None => ()
    }
  }
  match feedback {
    Some(fb) if fb != "" => cur.write_string(wrap_xml("feedback", fb))
    _ => ()
  }
  messages.push(@moonmuse.Message::user(cur.to_string()))
  build_request(model, messages, options)
}

///|
pub impl Adapter for XmlAdapter with fn parse_reply(_self, sig, reply) {
  let text = reply.text()
  let fields : Map[String, Json] = Map([])
  let mut rationale : String? = None
  for f in sig.target_fields() {
    match extract_xml(text, f.name) {
      Some(v) => {
        if f.role == Rationale {
          rationale = Some(v)
        }
        fields[f.name] = decode_field_text(f, v)
      }
      None => ()
    }
  }
  Prediction::new(
    fields,
    rationale?,
    raw=text,
    tokens=usage_tokens(reply.usage),
  )
}

///|
/// Strict JSON object adapter backed by `@structured.instruction` and `@structured.extract_object`.
pub struct JsonAdapter {}

///|
/// Construct a [`JsonAdapter`].
pub fn JsonAdapter::new() -> JsonAdapter {
  JsonAdapter::{ }
}

///|
pub extend JsonAdapter with Adapter::{name, format_request, parse_reply}

///|
pub impl Adapter for JsonAdapter with fn name(_self) {
  "json"
}

///|
pub impl Adapter for JsonAdapter with fn format_request(
  _self,
  model,
  sig,
  inputs,
  demos~,
  instructions?,
  feedback?,
  options~,
) {
  let inst = effective_instructions(sig, instructions)
  let schema_note = @structured.instruction(sig.name, sig.to_json_schema())
  let sys = if inst != "" { inst + "\n\n" + schema_note } else { schema_note }
  let messages : Array[@moonmuse.Message] = [@moonmuse.Message::system(sys)]
  for demo in demos {
    let out_obj = demo.outputs.copy()
    match demo.rationale {
      Some(r) =>
        for f in sig.rationales() {
          out_obj[f.name] = Json::string(r)
        }
      None => ()
    }
    messages.push(
      @moonmuse.Message::user(@moonjson.dumps(Json::object(demo.inputs))),
    )
    messages.push(
      @moonmuse.Message::assistant(@moonjson.dumps(Json::object(out_obj))),
    )
  }
  let payload = inputs.copy()
  match feedback {
    Some(fb) if fb != "" => payload["_feedback"] = Json::string(fb)
    _ => ()
  }
  messages.push(@moonmuse.Message::user(@moonjson.dumps(Json::object(payload))))
  build_request(model, messages, options)
}

///|
pub impl Adapter for JsonAdapter with fn parse_reply(_self, sig, reply) {
  let text = reply.text()
  let candidate = @structured.extract_object(text).unwrap_or(text)
  let parsed = @moonjson.loads(candidate, @moonjson.strict) catch {
    _ => raise refused_at("JsonAdapter decode failed: invalid JSON")
  }
  guard parsed is Object(obj) else {
    raise refused_at("JsonAdapter expected a JSON object reply")
  }
  let fields : Map[String, Json] = Map([])
  let mut rationale : String? = None
  for f in sig.target_fields() {
    match obj.get(f.name) {
      Some(v) => {
        if f.role == Rationale {
          rationale = Some(render_field_value(v))
        }
        fields[f.name] = v
      }
      None => ()
    }
  }
  Prediction::new(
    fields,
    rationale?,
    raw=text,
    tokens=usage_tokens(reply.usage),
  )
}

///|
/// Forced single-tool-call adapter compatible with providers lacking native JSON schema mode.
pub struct ToolAdapter {}

///|
/// Construct a [`ToolAdapter`].
pub fn ToolAdapter::new() -> ToolAdapter {
  ToolAdapter::{ }
}

///|
pub extend ToolAdapter with Adapter::{name, format_request, parse_reply}

///|
pub impl Adapter for ToolAdapter with fn name(_self) {
  "tool"
}

///|
pub impl Adapter for ToolAdapter with fn format_request(
  _self,
  model,
  sig,
  inputs,
  demos~,
  instructions?,
  feedback?,
  options~,
) {
  let inst = effective_instructions(sig, instructions)
  let messages : Array[@moonmuse.Message] = []
  if inst != "" {
    messages.push(@moonmuse.Message::system(inst))
  }
  for demo in demos {
    messages.push(
      @moonmuse.Message::user(@moonjson.dumps(Json::object(demo.inputs))),
    )
    messages.push(
      @moonmuse.Message::assistant(@moonjson.dumps(Json::object(demo.outputs))),
    )
  }
  let payload = inputs.copy()
  match feedback {
    Some(fb) if fb != "" => payload["_feedback"] = Json::string(fb)
    _ => ()
  }
  messages.push(@moonmuse.Message::user(@moonjson.dumps(Json::object(payload))))
  let tool = @moonmuse.Tool::new(
    sig.name,
    "Submit the structured answer for " + sig.name,
    schema=sig.to_json_schema(),
  )
  build_request(
    model,
    messages,
    options,
    tools=[tool],
    choice=@moonmuse.ToolChoice::Named(sig.name),
  )
}

///|
pub impl Adapter for ToolAdapter with fn parse_reply(_self, sig, reply) {
  let calls = reply.calls()
  for call in calls {
    match call {
      @moonmuse.Part::Call(args=Object(obj), ..) => {
        let fields : Map[String, Json] = Map([])
        let mut rationale : String? = None
        for f in sig.target_fields() {
          match obj.get(f.name) {
            Some(v) => {
              if f.role == Rationale {
                rationale = Some(render_field_value(v))
              }
              fields[f.name] = v
            }
            None => ()
          }
        }
        return Prediction::new(
          fields,
          rationale?,
          raw=@moonjson.dumps(Json::object(obj)),
          tokens=usage_tokens(reply.usage),
        )
      }
      _ => ()
    }
  }
  JsonAdapter::new().parse_reply(sig, reply)
}

///|
/// Two-step adapter: free-form reasoning followed by structured extraction via `extractor`.
pub struct TwoStepAdapter {
  extractor : &Adapter
}

///|
/// Construct a [`TwoStepAdapter`], defaulting the extractor to [`JsonAdapter`].
pub fn TwoStepAdapter::new(
  extractor~ : &Adapter = JsonAdapter::new(),
) -> TwoStepAdapter {
  { extractor, }
}

///|
pub extend TwoStepAdapter with Adapter::{name, format_request, parse_reply}

///|
pub impl Adapter for TwoStepAdapter with fn name(_self) {
  "two_step"
}

///|
pub impl Adapter for TwoStepAdapter with fn format_request(
  _self,
  model,
  sig,
  inputs,
  demos~,
  instructions?,
  feedback?,
  options~,
) {
  let inst = effective_instructions(sig, instructions)
  let messages : Array[@moonmuse.Message] = []
  if inst != "" {
    messages.push(@moonmuse.Message::system(inst))
  }
  ignore(demos)
  let buf = StringBuilder()
  for f in sig.inputs() {
    match inputs.get(f.name) {
      Some(v) => buf.write_string(f.name + ": " + render_field_value(v) + "\n")
      None => ()
    }
  }
  match feedback {
    Some(fb) if fb != "" => buf.write_string("Feedback: " + fb + "\n")
    _ => ()
  }
  buf.write_string("Think freely and produce the best answer.")
  messages.push(@moonmuse.Message::user(buf.to_string()))
  build_request(model, messages, options)
}

///|
pub impl Adapter for TwoStepAdapter with fn parse_reply(self, sig, reply) {
  self.extractor.parse_reply(sig, reply)
}

///|
/// Thin wrapper enabling custom adapters to plug into the uniform [`Adapter`] contract.
pub struct CustomAdapter {
  inner : &Adapter
}

///|
/// Wrap a user-supplied [`Adapter`] implementation.
pub fn CustomAdapter::new(inner : &Adapter) -> CustomAdapter {
  { inner, }
}

///|
pub extend CustomAdapter with Adapter::{name, format_request, parse_reply}

///|
pub impl Adapter for CustomAdapter with fn name(self) {
  self.inner.name()
}

///|
pub impl Adapter for CustomAdapter with fn format_request(
  self,
  model,
  sig,
  inputs,
  demos~,
  instructions?,
  feedback?,
  options~,
) {
  self.inner.format_request(
    model,
    sig,
    inputs,
    demos~,
    instructions?,
    feedback?,
    options~,
  )
}

///|
pub impl Adapter for CustomAdapter with fn parse_reply(self, sig, reply) {
  self.inner.parse_reply(sig, reply)
}

///|
/// Lookup a built-in adapter by its serialized name.
pub fn adapter_by_name(name : String) -> &Adapter {
  match name {
    "xml" => (XmlAdapter::new() : &Adapter)
    "json" => (JsonAdapter::new() : &Adapter)
    "tool" => (ToolAdapter::new() : &Adapter)
    "two_step" => (TwoStepAdapter::new() : &Adapter)
    _ => (ChatAdapter::new() : &Adapter)
  }
}
