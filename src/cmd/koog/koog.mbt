///|
/// `#koog.{tool,sig,agent,handoff,guardrail}` code generator.
priv struct Koog {}

///|
impl @gen.Generator for Koog with fn name(_) {
  "moonkoog"
}

///|
/// Where `attr` is written, as `file:line:column`.
fn at(attr : @attribute.Attribute, file : String) -> String {
  "\{file}:\{attr.loc.start.lnum}:\{attr.loc.start.column()}"
}

///|
fn quoted(text : String) -> String {
  @quote.string(text).to_string()
}

///|
/// Whether a parameter is the run's context rather than an argument the model gives.
fn is_context(param : @gen.Param) -> Bool {
  param.ty is Some(ty) && ty.trim(chars=" ").has_suffix("RunContext")
}

///|
/// The expression that reads argument `name` from `args`, as the parameter's pass mode and type
/// ask: a value that may be absent reads as `None` when it is missing or `null`.
fn read(name : String, ty : String) -> (String, String) {
  let field = "args.get(\{quoted(name)})"
  let maybe = "match \{field} { None | Some(Null) => None; Some(value) => Some(@json.from_json(value)) }"
  let sure = "@json.from_json(\{field}.unwrap_or(Json::null()))"
  (if @gen.is_optional(ty) { maybe } else { sure }, maybe)
}

///|
/// The arguments of the call, in order, and the parameters the schema describes.
fn call_of(
  params : Array[@gen.Param],
  where_ : String,
) -> (String, Array[@gen.Param]) raise {
  let call = []
  let described = []
  for param in params {
    guard param.name is Some(name) && param.ty is Some(ty) else {
      fail("\{where_}: every parameter needs a name and a type")
    }
    if is_context(param) {
      call.push(
        match param.pass {
          Positional => "context"
          _ => "\{name}=context"
        },
      )
      continue
    }
    described.push(param)
    let (value, maybe) = read(name, ty)
    call.push(
      match param.pass {
        Positional => value
        Labelled => "\{name}=\{value}"
        Optional | Defaulted => "\{name}?=\{maybe}"
      },
    )
  }
  (call.join(", "), described)
}

///|
/// The `ToolSpec` for the function `handler` under `attr`.
fn spec_of(
  attr : @attribute.Attribute,
  handler : String,
  params : Array[@gen.Param],
  returns : String?,
  is_async : Bool,
  file : String,
) -> String raise {
  let where_ = at(attr, file)
  guard @attr.name_of(attr) is Some("koog.tool") else {
    fail("\{where_}: not a moonkoog annotation")
  }
  let args = @attr.Spec::new("koog.tool")
    .optional("name", Str)
    .optional("description", Str)
    .bind(attr)
  let (call, described) = call_of(params, where_)
  let schema = @gen.object_schema(described, where_)
  let body = match returns {
    Some("String") => "\{handler}(\{call})"
    _ => "@moonkoog.tool_result(\{handler}(\{call}))"
  }
  let name = args.str("name").unwrap_or(handler)
  let description = args.str("description").unwrap_or("")
  let opening = if is_async {
    "async fn(args, context) {"
  } else {
    "(args, context) => {"
  }
  "@moonkoog.ToolSpec::new(name=\{quoted(name)}, description=\{quoted(description)}, schema=\{schema}, run=\{opening} let args = match args { Object(fields) => fields; _ => Map([]) }; ignore(args); ignore(context); \{body} })"
}

///|
/// Build a `@moonkoog.SigSpec` declaration for a `#koog.sig` annotated struct.
fn sig_of(
  attr : @attribute.Attribute,
  struct_name : String,
  fields : Array[@gen.Field],
  file : String,
) -> String raise {
  let where_ = at(attr, file)
  let args = @attr.Spec::new("koog.sig")
    .optional("name", Str)
    .optional("instructions", Str)
    .optional("rationale", Str)
    .bind(attr)
  let name = args.str("name").unwrap_or(struct_name)
  let instructions = args.str("instructions").unwrap_or("")
  let field_exprs : Array[String] = []
  for f in fields {
    let role = if f.name == "rationale" || f.name == "reasoning" {
      "@moonkoog.FieldRole::Rationale"
    } else if f.name.has_prefix("out_") ||
      f.name == "answer" ||
      f.name == "output" {
      "@moonkoog.FieldRole::Output"
    } else {
      "@moonkoog.FieldRole::Input"
    }
    let req = !@gen.is_optional(f.ty)
    field_exprs.push(
      "@moonkoog.FieldSpec::new(\{quoted(f.name)}, \{role}, required=\{req})",
    )
  }
  ignore(where_)
  let joined = field_exprs.join(", ")
  let base = "@moonkoog.SigSpec::new(\{quoted(name)}, instructions=\{quoted(instructions)}, fields=[\{joined}])"
  let with_rat = match args.str("rationale") {
    Some("true") => base + ".with_rationale()"
    _ => base
  }
  "pub fn \{struct_name.to_lower()}_sig() -> @moonkoog.SigSpec {\n  \{with_rat}\n}"
}

///|
impl @gen.Generator for Koog with fn generate(_, decls) {
  let specs = []
  let extras = []
  let input_guards = []
  let output_guards = []
  for decl in decls {
    let found = @attr.under(decl.attrs(), "koog")
    guard found is [first, ..] else { continue }
    match @attr.name_of(first) {
      Some("koog.sig") =>
        match decl {
          Struct(name~, fields~, file~, ..) =>
            for attr in found {
              extras.push(sig_of(attr, name, fields, file))
            }
          _ => fail("\{at(first, decl.file())}: `#koog.sig` goes on a struct")
        }
      Some("koog.agent") =>
        match decl {
          Struct(name~, file~, ..) =>
            for attr in found {
              extras.push(agent_of_struct(attr, name, file))
            }
          Func(owner=None, name~, file~, ..) =>
            for attr in found {
              extras.push(agent_of_fn(attr, name, file))
            }
          _ =>
            fail(
              "\{at(first, decl.file())}: `#koog.agent` goes on a struct or free function",
            )
        }
      Some("koog.handoff") =>
        match decl {
          Struct(name~, fields~, file~, ..) =>
            for attr in found {
              extras.push(handoff_of(attr, name, fields, file))
            }
          _ =>
            fail("\{at(first, decl.file())}: `#koog.handoff` goes on a struct")
        }
      Some("koog.guardrail") =>
        match decl {
          Func(owner=None, name~, returns~, file~, ..) =>
            for attr in found {
              let (code, stage, helper_name) = guardrail_of(
                attr, name, returns, file,
              )
              extras.push(code)
              if stage == "output" {
                output_guards.push("\{helper_name}()")
              } else {
                input_guards.push("\{helper_name}()")
              }
            }
          _ =>
            fail(
              "\{at(first, decl.file())}: `#koog.guardrail` goes on a free function",
            )
        }
      _ => {
        guard decl
          is Func(owner=None, name~, params~, returns~, is_async~, file~, ..) else {
          fail(
            "\{at(first, decl.file())}: `#koog.tool` goes on a free function",
          )
        }
        for attr in found {
          specs.push(spec_of(attr, name, params, returns, is_async, file))
        }
      }
    }
  }
  let parts : Array[String] = []
  if specs.length() > 0 || extras.length() == 0 {
    parts.push(
      "pub fn tools() -> Array[@moonkoog.ToolSpec] {\n  [\n" +
      specs.join(",\n") +
      "\n  ]\n}",
    )
  }
  for item in extras {
    parts.push(item)
  }
  if input_guards.length() > 0 || output_guards.length() > 0 {
    let inputs = input_guards.join(", ")
    let outputs = output_guards.join(", ")
    parts.push(
      "pub fn guardrails() -> @middleware.GuardrailMiddleware {\n  @middleware.GuardrailMiddleware::new(inputs=[\{inputs}], outputs=[\{outputs}])\n}",
    )
  }
  @quote.items(parts.join("\n\n")).render()
}
