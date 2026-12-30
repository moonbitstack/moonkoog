///|
/// Map a MoonBit type annotation string to a JSON Schema fragment for struct fields.
fn field_json_schema(ty : String) -> String {
  let clean = ty.trim(chars=" ").to_owned()
  let inner = if clean.has_suffix("?") {
    clean[:clean.length() - 1].trim(chars=" ").to_owned()
  } else {
    clean
  }
  let kind = match inner {
    "String" => "string"
    "Bool" => "boolean"
    "Int" | "Int32" | "Int64" | "UInt" | "UInt32" | "UInt64" => "integer"
    "Double" | "Float" => "number"
    _ => if inner.has_prefix("Array[") { "array" } else { "object" }
  }
  "{ \"type\": \{quoted(kind)} }"
}

///|
/// Build an object JSON Schema literal from struct fields.
fn struct_schema(fields : Array[@gen.Field]) -> String {
  let props : Array[String] = []
  let req : Array[String] = []
  for f in fields {
    props.push("\{quoted(f.name)}: \{field_json_schema(f.ty)}")
    if !@gen.is_optional(f.ty) {
      req.push(quoted(f.name))
    }
  }
  "{ \"type\": \"object\", \"properties\": { " +
  props.join(", ") +
  " }, \"required\": [" +
  req.join(", ") +
  "] }"
}

///|
/// Emit `<lower>_config()` and `<lower>_module()` (`@moondi.Module`) for `#koog.agent` on a struct.
fn agent_of_struct(
  attr : @attribute.Attribute,
  struct_name : String,
  file : String,
) -> String raise {
  let where_ = at(attr, file)
  guard @attr.name_of(attr) is Some("koog.agent") else {
    fail("\{where_}: expected `#koog.agent`")
  }
  let args = @attr.Spec::new("koog.agent")
    .optional("name", Str)
    .optional("model", Str)
    .optional("instructions", Str)
    .bind(attr)
  let name = args.str("name").unwrap_or(struct_name.to_lower())
  let model = args.str("model").unwrap_or("default")
  let base = "@moonkoog.AgentConfig::new(\{quoted(model)}, name=\{quoted(name)})"
  let cfg_expr = match args.str("instructions") {
    Some(inst) => "\{base}.with_instructions(\{quoted(inst)})"
    None => base
  }
  let prefix = struct_name.to_lower()
  "pub fn \{prefix}_config() -> @moonkoog.AgentConfig {\n  \{cfg_expr}\n}\n\npub fn \{prefix}_module(lifetime~ : @moondi.Lifetime = @moondi.Lifetime::Scoped) -> @moondi.Module {\n  let base = @moondi.Module::new().provide(@moonkoog.config_key, _ => \{prefix}_config())\n  @moondi.Module::merge(base, @moonkoog.agent_module(lifetime~))\n}"
}

///|
/// Emit `<name>_module()` (`@moondi.Module`) for `#koog.agent` on a factory function returning `AgentConfig`.
fn agent_of_fn(
  attr : @attribute.Attribute,
  fn_name : String,
  file : String,
) -> String raise {
  let where_ = at(attr, file)
  guard @attr.name_of(attr) is Some("koog.agent") else {
    fail("\{where_}: expected `#koog.agent`")
  }
  let _ = @attr.Spec::new("koog.agent")
    .optional("name", Str)
    .optional("model", Str)
    .optional("instructions", Str)
    .bind(attr)
  "pub fn \{fn_name}_module(lifetime~ : @moondi.Lifetime = @moondi.Lifetime::Scoped) -> @moondi.Module {\n  let base = @moondi.Module::new().provide(@moonkoog.config_key, _ => \{fn_name}())\n  @moondi.Module::merge(base, @moonkoog.agent_module(lifetime~))\n}"
}

///|
/// Emit typed handoff descriptor, `Handoff[P]`, and `ToolSpec` helpers for `#koog.handoff` on a struct.
fn handoff_of(
  attr : @attribute.Attribute,
  struct_name : String,
  fields : Array[@gen.Field],
  file : String,
) -> String raise {
  let where_ = at(attr, file)
  guard @attr.name_of(attr) is Some("koog.handoff") else {
    fail("\{where_}: expected `#koog.handoff`")
  }
  let args = @attr.Spec::new("koog.handoff")
    .optional("target", Str)
    .optional("description", Str)
    .bind(attr)
  let prefix = struct_name.to_lower()
  let target = args.str("target").unwrap_or(prefix)
  let description = args.str("description").unwrap_or("Handoff to " + target)
  let schema = struct_schema(fields)
  let desc_fn = "pub fn \{prefix}_handoff_descriptor() -> @multi.HandoffDescriptor {\n  @multi.HandoffDescriptor::new(\{quoted(target)}, \{quoted(description)}, \{schema})\n}"
  let handoff_fn = "pub fn \{prefix}_handoff() -> @multi.Handoff[\{struct_name}] {\n  @multi.Handoff::new(\{quoted(target)}, \{quoted(description)}, \{schema}, fn(raw) {\n    @json.from_json(raw) catch {\n      err => raise @agent.refused_at(\"invalid handoff payload for \{target}: \" + err.to_string())\n    }\n  })\n}"
  let tool_fn = "pub fn \{prefix}_handoff_tool(on_handoff : (\{struct_name}) -> String) -> @agent.ToolSpec {\n  @multi.typed_handoff_tool(\{prefix}_handoff(), on_handoff)\n}"
  desc_fn + "\n\n" + handoff_fn + "\n\n" + tool_fn
}

///|
/// Emit a `@middleware.Guardrail` wrapper for `#koog.guardrail` on a free function.
/// Returns `(code, stage, helper_fn_name)`.
fn guardrail_of(
  attr : @attribute.Attribute,
  fn_name : String,
  returns : String?,
  file : String,
) -> (String, String, String) raise {
  let where_ = at(attr, file)
  guard @attr.name_of(attr) is Some("koog.guardrail") else {
    fail("\{where_}: expected `#koog.guardrail`")
  }
  let args = @attr.Spec::new("koog.guardrail")
    .optional("name", Str)
    .optional("stage", Str)
    .optional("description", Str)
    .bind(attr)
  let name = args.str("name").unwrap_or(fn_name)
  let stage = args.str("stage").unwrap_or("input")
  let description = args.str("description").unwrap_or(name + " tripped")
  let helper = fn_name + "_guardrail"
  let struct_id = "KoogGuardrail_" + fn_name
  let check_body = match returns {
    Some("Bool") =>
      "if \{fn_name}(text) { @middleware.GuardrailVerdict::Allow } else { @middleware.GuardrailVerdict::Tripwire(reason=\{quoted(description)}) }"
    _ => "\{fn_name}(text)"
  }
  let code = "struct \{struct_id} {}\n\nimpl @middleware.Guardrail for \{struct_id} with fn name(_self) {\n  \{quoted(name)}\n}\n\nimpl @middleware.Guardrail for \{struct_id} with fn check(_self, text) {\n  \{check_body}\n}\n\npub fn \{helper}() -> &@middleware.Guardrail {\n  \{struct_id}::{ }\n}"
  (code, stage, helper)
}
