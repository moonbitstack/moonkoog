///|
/// Strict JSON object adapter backed by `@structured.instruction` and `@structured.extract_object`,
/// with optional provider `response_format` JSON schema pushdown.
pub struct JsonAdapter {
  pushdown : Bool
  strict : Bool
}

///|
/// Construct a [`JsonAdapter`].
pub fn JsonAdapter::new(
  pushdown~ : Bool = true,
  strict~ : Bool = true,
) -> JsonAdapter {
  { pushdown, strict, }
}

///|
pub extend JsonAdapter with Adapter::{name, format_request, parse_reply}

///|
pub impl Adapter for JsonAdapter with fn name(_self) {
  "json"
}

///|
pub impl Adapter for JsonAdapter with fn format_request(
  self,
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
  if self.pushdown {
    build_request(
      model,
      messages,
      options,
      response_format=response_format_of(sig, strict=self.strict),
    )
  } else {
    build_request(model, messages, options)
  }
}

///|
pub impl Adapter for JsonAdapter with fn parse_reply(_self, sig, reply) {
  let text = reply.text()
  let candidate = @structured.extract_object(text).unwrap_or(text)
  let parsed = @moonjson.loads(candidate, flavor=@moonjson.strict) catch {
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
