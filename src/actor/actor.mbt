///|
/// Errors raised by `ActorTransport` and `ActorRuntime`.
pub(all) suberror ActorError {
  Transport(String)
  HandlerFailed(topic~ : String, reason~ : String)
}

///|
/// A named pub/sub channel for asynchronous agent-to-agent event routing.
#derive(Eq)
pub(all) struct Topic {
  name : String
}

///|
/// Create a `Topic` named `name`.
pub fn Topic::new(name : String) -> Topic {
  { name, }
}

///|
/// A message envelope routed across `ActorTransport`.
pub(all) struct Envelope {
  id : String
  topic : String
  sender : String
  payload : Json
  reply_to : String?
}

///|
/// Construct an `Envelope`.
pub fn Envelope::new(
  id : String,
  topic : String,
  sender : String,
  payload : Json,
  reply_to? : String,
) -> Envelope {
  { id, topic, sender, payload, reply_to, }
}

///|
pub extend Envelope with @json.ToJson::{to_json}

///|
pub impl @json.ToJson for Envelope with fn to_json(self : Envelope) -> Json {
  let fields : Map[String, Json] = Map([
    ("id", Json::string(self.id)),
    ("topic", Json::string(self.topic)),
    ("sender", Json::string(self.sender)),
    ("payload", self.payload),
  ])
  match self.reply_to {
    Some(target) => fields["reply_to"] = Json::string(target)
    None => ()
  }
  Json::object(fields)
}

///|
pub extend Envelope with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for Envelope with fn from_json(
  json : Json,
  path : @json.JsonPath,
) -> Envelope raise @json.JsonDecodeError {
  guard json is Object(fields) else {
    raise @json.JsonDecodeError((path, "expected Envelope object"))
  }
  let id : String = match fields.get("id") {
    Some(v) => @json.from_json(v, path=path.add_key("id"))
    None => ""
  }
  let topic : String = match fields.get("topic") {
    Some(v) => @json.from_json(v, path=path.add_key("topic"))
    None => raise @json.JsonDecodeError((path, "missing Envelope.topic"))
  }
  let sender : String = match fields.get("sender") {
    Some(v) => @json.from_json(v, path=path.add_key("sender"))
    None => ""
  }
  let payload = fields.get("payload").unwrap_or(Json::null())
  let reply_to : String? = match fields.get("reply_to") {
    Some(Null) | None => None
    Some(v) => Some(@json.from_json(v, path=path.add_key("reply_to")))
  }
  { id, topic, sender, payload, reply_to, }
}

///|
/// Pluggable transport contract for `ActorRuntime`. Local in-process mailboxes (`LocalTransport`)
/// and distributed transports (e.g. `moona2a`) share this exact trait.
pub(open) trait ActorTransport {
  async fn publish(Self, Envelope) -> Unit raise ActorError
  fn subscribe(Self, String, async (Envelope) -> Unit raise ActorError) -> Unit
}

///|
/// In-memory topic fan-out transport with fault-isolated subscriber delivery.
pub struct LocalTransport {
  subscribers : Map[String, Array[async (Envelope) -> Unit raise ActorError]]
}

///|
/// Create an empty `LocalTransport`.
pub fn LocalTransport::new() -> LocalTransport {
  { subscribers: Map([]), }
}

///|
pub extend LocalTransport with ActorTransport::{publish, subscribe}

///|
pub impl ActorTransport for LocalTransport with fn subscribe(
  self,
  topic,
  handler,
) {
  let list = match self.subscribers.get(topic) {
    Some(existing) => existing
    None => {
      let created : Array[async (Envelope) -> Unit raise ActorError] = []
      self.subscribers[topic] = created
      created
    }
  }
  list.push(handler)
}

///|
pub impl ActorTransport for LocalTransport with fn publish(self, envelope) {
  let list = match self.subscribers.get(envelope.topic) {
    Some(existing) => existing.copy()
    None => return
  }
  let mut first_error : ActorError? = None
  for handler in list {
    let ran = Ok(handler(envelope)) catch { error => Err(error) }
    if ran is Err(err) && first_error is None {
      first_error = Some(err)
    }
  }
  match first_error {
    Some(err) => raise err
    None => ()
  }
}

///|
/// Event-driven actor runtime managing topic subscriptions and agent bindings over an
/// `ActorTransport`.
pub struct ActorRuntime {
  transport : &ActorTransport
  mut seq : Int32
}

///|
/// Create an `ActorRuntime` over `transport` (defaults to `LocalTransport::new()`).
pub fn ActorRuntime::new(transport? : &ActorTransport) -> ActorRuntime {
  let tx : &ActorTransport = match transport {
    Some(t) => t
    None => LocalTransport::new()
  }
  { transport: tx, seq: 0, }
}

///|
fn ActorRuntime::next_id(self : ActorRuntime) -> String {
  self.seq = self.seq + 1
  "env-" + self.seq.to_string()
}

///|
/// Subscribe `handler` to `topic`.
pub fn ActorRuntime::subscribe(
  self : ActorRuntime,
  topic : Topic,
  handler : async (Envelope) -> Unit raise ActorError,
) -> Unit {
  self.transport.subscribe(topic.name, handler)
}

///|
/// Publish `payload` to `topic` from `sender`.
pub async fn ActorRuntime::publish(
  self : ActorRuntime,
  topic : Topic,
  sender : String,
  payload : Json,
  reply_to? : String,
) -> Unit raise ActorError {
  let envelope = Envelope::new(
    self.next_id(),
    topic.name,
    sender,
    payload,
    reply_to?,
  )
  self.transport.publish(envelope)
}

///|
/// Extract text from an `Envelope`'s payload (`String` directly, or `"text"`/`"message"` field).
fn envelope_text(payload : Json) -> String {
  match payload {
    String(s) => s
    Object(fields) =>
      match fields.get("text") {
        Some(String(s)) => s
        _ =>
          match fields.get("message") {
            Some(String(s)) => s
            _ => @moonjson.dumps(payload)
          }
      }
    _ => @moonjson.dumps(payload)
  }
}

///|
/// Bind an `@agent.Agent` to `topic`: incoming envelopes run the agent on the payload text and,
/// if `reply_to` is set, publish the answer back to that topic.
pub fn ActorRuntime::register_agent(
  self : ActorRuntime,
  topic : Topic,
  agent : @agent.Agent,
) -> Unit {
  self.transport.subscribe(topic.name, async fn(envelope) raise ActorError {
    let prompt = envelope_text(envelope.payload)
    let answer = agent.run(prompt, thread=envelope.topic + ":" + envelope.id) catch {
      error =>
        raise ActorError::HandlerFailed(
          topic=envelope.topic,
          reason=@agent.describe(error),
        )
    }
    match envelope.reply_to {
      Some(reply_topic) =>
        self.publish(
          Topic::new(reply_topic),
          agent.name(),
          Json::string(answer),
        )
      None => ()
    }
  })
}

///|
/// Convert a `@moona2a.Message` into an `Envelope` for cross-process A2A actor routing.
pub fn from_a2a_message(
  topic : Topic,
  sender : String,
  message : @moona2a.Message,
  reply_to? : String,
) -> Envelope {
  Envelope::new(
    message.context_id.unwrap_or(message.message_id),
    topic.name,
    sender,
    Json::object(Map([("text", Json::string(message.text()))])),
    reply_to?,
  )
}

///|
/// Convert an `Envelope` into a `@moona2a.Message` for outbound A2A delivery.
pub fn to_a2a_message(envelope : Envelope) -> @moona2a.Message {
  @moona2a.Message::user(envelope.id, envelope_text(envelope.payload))
}
