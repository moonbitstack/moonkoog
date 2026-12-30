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
