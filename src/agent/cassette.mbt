///|
/// Mode governing whether an [`AgentCassette`] records live calls or replays cached turns.
#derive(Eq, @debug.Debug)
pub(all) enum CassetteMode {
  Record
  Replay
}

///|
/// One recorded model request/reply turn inside an [`AgentCassette`].
pub(all) struct CassetteTurn {
  fingerprint : String
  reply : @moonmuse.Reply
}

///|
/// Compute a deterministic fingerprint for a `@moonmuse.Request` (model + messages + tool names).
pub fn request_fingerprint(req : @moonmuse.Request) -> String {
  let buf = StringBuilder()
  buf.write_string(req.model)
  buf.write_string("|")
  for msg in req.messages {
    buf.write_string(role_code(msg.role))
    buf.write_string(":")
    buf.write_string(msg.text_content())
    for c in msg.calls() {
      match c {
        @moonmuse.Part::Call(name~, args~, ..) => {
          buf.write_string("[call:")
          buf.write_string(name)
          buf.write_string("=")
          buf.write_string(@moonjson.dumps(args))
          buf.write_string("]")
        }
        _ => ()
      }
    }
    for r in msg.results() {
      match r {
        @moonmuse.Part::Result(id~, content~, ..) => {
          buf.write_string("[res:")
          buf.write_string(id)
          buf.write_string("=")
          buf.write_string(content)
          buf.write_string("]")
        }
        _ => ()
      }
    }
    buf.write_string(";")
  }
  buf.write_string("|tools:")
  for t in req.tools {
    buf.write_string(t.name)
    buf.write_string(",")
  }
  buf.to_string()
}

///|
/// Deterministic multi-turn trace tape for offline, zero-network replay across all targets.
pub struct AgentCassette {
  turns : Array[CassetteTurn]
  mut cursor : Int32
  mode : CassetteMode
}

///|
/// Create a new cassette in `mode` (`Record` by default).
pub fn AgentCassette::new(
  mode~ : CassetteMode = Record,
  turns~ : Array[CassetteTurn] = [],
) -> AgentCassette {
  { turns, cursor: 0, mode, }
}

///|
/// Switch this cassette to replay mode starting from turn `0`.
pub fn AgentCassette::into_replay(self : AgentCassette) -> AgentCassette {
  { turns: self.turns.copy(), cursor: 0, mode: Replay, }
}

///|
/// Number of recorded turns.
pub fn AgentCassette::length(self : AgentCassette) -> Int32 {
  self.turns.length()
}

///|
/// Reset replay cursor back to the first turn.
pub fn AgentCassette::rewind(self : AgentCassette) -> Unit {
  self.cursor = 0
}

///|
/// Record a turn.
pub fn AgentCassette::record(
  self : AgentCassette,
  req : @moonmuse.Request,
  reply : @moonmuse.Reply,
) -> Unit {
  self.turns.push({ fingerprint: request_fingerprint(req), reply, })
}

///|
/// Look up the next matching recorded reply in replay mode.
pub fn AgentCassette::replay_next(
  self : AgentCassette,
  req : @moonmuse.Request,
) -> @moonmuse.Reply? {
  let fp = request_fingerprint(req)
  if self.cursor < self.turns.length() &&
    self.turns[self.cursor].fingerprint == fp {
    let reply = self.turns[self.cursor].reply
    self.cursor = self.cursor + 1
    return Some(reply)
  }
  for i, turn in self.turns {
    if turn.fingerprint == fp {
      self.cursor = i + 1
      return Some(turn.reply)
    }
  }
  None
}

///|
/// Provider wrapper backed by an [`AgentCassette`] for deterministic multi-turn recording/replay.
pub struct CassetteProvider {
  inner : &@moonmuse.Provider
  cassette : AgentCassette
}

///|
/// Wrap `inner` with `cassette`.
pub fn CassetteProvider::new(
  inner : &@moonmuse.Provider,
  cassette : AgentCassette,
) -> CassetteProvider {
  { inner, cassette, }
}

///|
pub extend CassetteProvider with @moonmuse.Provider::{
  chat,
  stream,
  embed,
  models,
}

///|
pub impl @moonmuse.Provider for CassetteProvider with fn chat(self, req) {
  match self.cassette.mode {
    Record => {
      let reply = self.inner.chat(req)
      self.cassette.record(req, reply)
      reply
    }
    Replay =>
      match self.cassette.replay_next(req) {
        Some(reply) => reply
        None =>
          raise @moonmuse.LlmError::Stream(
            "cassette miss: no recorded turn matches request fingerprint",
          )
      }
  }
}

///|
pub impl @moonmuse.Provider for CassetteProvider with fn stream(
  self,
  req,
  on_delta,
) {
  let reply = self.chat(req)
  let text = reply.text()
  if text != "" {
    on_delta(@moonmuse.Delta::Text(text))
  }
  reply
}

///|
pub impl @moonmuse.Provider for CassetteProvider with fn embed(
  self,
  model,
  texts,
) {
  self.inner.embed(model, texts)
}

///|
pub impl @moonmuse.Provider for CassetteProvider with fn models(self) {
  self.inner.models()
}
