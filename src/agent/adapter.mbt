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
      @moonjson.loads(trimmed, flavor=@moonjson.strict) catch {
        _ => Json::string(trimmed)
      }
    _ =>
      match field.model_type {
        Some(@moonmodel.Type::Int | @moonmodel.Type::Big) =>
          @moonjson.loads(trimmed, flavor=@moonjson.strict) catch {
            _ => Json::string(trimmed)
          }
        Some(@moonmodel.Type::Real | @moonmodel.Type::Bool) =>
          @moonjson.loads(trimmed, flavor=@moonjson.strict) catch {
            _ => Json::string(trimmed)
          }
        Some(@moonmodel.Type::List(_) | @moonmodel.Type::Dict(_)) =>
          @moonjson.loads(trimmed, flavor=@moonjson.strict) catch {
            _ => Json::string(trimmed)
          }
        _ => Json::string(trimmed)
      }
  }
}

///|
/// Build an OpenAI-compatible `response_format` JSON schema payload for constrained decoding.
pub fn response_format_of(sig : SigSpec, strict~ : Bool = true) -> Json {
  Json::object(
    Map([
      ("type", Json::string("json_schema")),
      (
        "json_schema",
        Json::object(
          Map([
            ("name", Json::string(sig.name)),
            ("strict", Json::boolean(strict)),
            ("schema", sig.to_json_schema()),
          ]),
        ),
      ),
    ]),
  )
}

///|
/// Build a `@moonmuse.Request` from options and messages, optionally pushing down a JSON schema.
fn build_request(
  model : String,
  messages : Array[@moonmuse.Message],
  options : Options,
  tools~ : Array[@moonmuse.Tool] = [],
  choice~ : @moonmuse.ToolChoice = @moonmuse.ToolChoice::Auto,
  response_format? : Json,
) -> @moonmuse.Request {
  let extra = match response_format {
    Some(fmt) =>
      if options.extra.contains("response_format") {
        options.extra
      } else {
        let copy = options.extra.copy()
        copy["response_format"] = fmt
        copy
      }
    None => options.extra
  }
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
        extra~,
      )
    (Some(temperature), None) =>
      @moonmuse.Request::new(
        model,
        messages,
        tools~,
        choice~,
        temperature~,
        stop=options.stop,
        extra~,
      )
    (None, Some(max_tokens)) =>
      @moonmuse.Request::new(
        model,
        messages,
        tools~,
        choice~,
        max_tokens~,
        stop=options.stop,
        extra~,
      )
    (None, None) =>
      @moonmuse.Request::new(
        model,
        messages,
        tools~,
        choice~,
        stop=options.stop,
        extra~,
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
