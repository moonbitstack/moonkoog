///|
/// A conversation the protocol keeps: an identifier, when it started, and whatever the client
/// wants remembered about it.
pub(all) struct Thread {
  thread_id : String
  created_at : Int64
  metadata : Json
}

///|
/// One execution of an agent on a thread.
pub(all) struct Run {
  run_id : String
  thread_id : String
  status : String
  answer : String?
  reason : String?
}

///|
/// The Agent Protocol's two resources: threads and the runs that use them.
///
/// The store is in memory and per server; a deployment that needs runs to outlive the process
/// passes a saver to the agent instead, because the conversation is checkpointed there and the
/// protocol's records are a view of it.
pub struct Server {
  agent : @agent.Agent
  threads : Map[String, Thread]
  runs : Map[String, Run]
  mut counter : Int32
}

///|
/// A server over `agent`.
pub fn Server::new(agent : @agent.Agent) -> Server {
  { agent, threads: Map([]), runs: Map([]), counter: 0, }
}

///|
/// The next identifier of this server. No clock is involved, which is why two servers number
/// their threads from one and a client should not read meaning into the number.
fn Server::next_id(self : Server, prefix : String) -> String {
  self.counter = self.counter + 1
  prefix + "-" + self.counter.to_string()
}

///|
/// Start a thread.
pub fn Server::create_thread(self : Server, metadata : Json) -> Thread {
  let thread : Thread = {
    thread_id: self.next_id("thread"),
    created_at: @env.now().reinterpret_as_int64(),
    metadata,
  }
  self.threads[thread.thread_id] = thread
  thread
}

///|
/// A thread by identifier.
pub fn Server::thread(self : Server, id : String) -> Thread? {
  self.threads.get(id)
}

///|
/// A run by identifier.
pub fn Server::run(self : Server, id : String) -> Run? {
  self.runs.get(id)
}

///|
/// Run the agent on `input` and record the run under `thread_id`.
///
/// The run is executed before the call returns, so its status is `completed` or `failed` by the
/// time a client reads it. A protocol whose runs are long-lived would hand back `queued` and
/// poll; that step belongs to whatever schedules the work, not to this adapter.
pub async fn Server::create_run(
  self : Server,
  thread_id : String,
  input : String,
) -> Run raise @agent.AgentError {
  guard self.threads.get(thread_id) is Some(_) else {
    raise @agent.Refused(reason="there is no thread named " + thread_id)
  }
  let run_id = self.next_id("run")
  let answered = Ok(self.agent.run(input, thread=thread_id)) catch {
    error => Err(error)
  }
  let run : Run = match answered {
    Ok(answer) =>
      {
        run_id,
        thread_id,
        status: "completed",
        answer: Some(answer),
        reason: None,
      }
    Err(error) =>
      {
        run_id,
        thread_id,
        status: "failed",
        answer: None,
        reason: Some(@agent.describe(error)),
      }
  }
  self.runs[run_id] = run
  run
}

///|
/// The thread as a client reads it.
pub extend Thread with @json.ToJson::{to_json}

///|
pub impl @json.ToJson for Thread with fn to_json(self : Thread) -> Json {
  Json::object(
    Map([
      ("id", Json::string(self.thread_id)),
      ("object", Json::string("thread")),
      ("created_at", Json::number(self.created_at.to_double())),
      ("metadata", self.metadata),
    ]),
  )
}

///|
/// The run as a client reads it.
pub extend Run with @json.ToJson::{to_json}

///|
pub impl @json.ToJson for Run with fn to_json(self : Run) -> Json {
  let fields : Map[String, Json] = Map([
    ("id", Json::string(self.run_id)),
    ("object", Json::string("thread.run")),
    ("thread_id", Json::string(self.thread_id)),
    ("status", Json::string(self.status)),
  ])
  match self.answer {
    Some(answer) => fields["answer"] = Json::string(answer)
    None => ()
  }
  match self.reason {
    Some(reason) => fields["reason"] = Json::string(reason)
    None => ()
  }
  Json::object(fields)
}

///|
/// Send one JSON response over ASGI.
async fn send_json(send : @moonasgi.Send, status : Int32, body : Json) -> Unit {
  for event in @asgi_http.Response::json(status~, body).events() {
    send(event)
  }
}

///|
/// Send an error JSON document.
async fn send_error(
  send : @moonasgi.Send,
  status : Int32,
  message : String,
) -> Unit {
  send_json(send, status, Json::object(Map([("error", Json::string(message))])))
}

///|
/// Collect the HTTP request body from ASGI `receive` events.
async fn read_body(receive : @moonasgi.Receive) -> Bytes {
  let bytes : Array[Byte] = []
  while true {
    match receive() {
      @spec.Event::HttpRequest(body~, more_body~) => {
        for b in body {
          bytes.push(b)
        }
        if !more_body {
          break
        }
      }
      @spec.Event::HttpDisconnect => break
      _ => break
    }
  }
  Bytes::from_array(bytes)
}

///|
/// Decode the request body as JSON, falling back to `None` on invalid UTF-8 or malformed JSON.
fn parse_json_body(raw : Bytes) -> Json? {
  if raw.length() == 0 {
    return None
  }
  let text = @utf8.decode(raw) catch { _ => return None }
  let parsed = @moonjson.loads(text, flavor=@moonjson.strict) catch {
    _ => return None
  }
  Some(parsed)
}

///|
/// Extract the `input` string field from a run request JSON payload.
fn extract_input(body : Json?) -> String {
  match body {
    Some(Object(fields)) =>
      match fields.get("input") {
        Some(String(input)) => input
        _ => ""
      }
    _ => ""
  }
}

///|
/// Split a request path into non-empty segments.
fn path_segments(path : String) -> Array[String] {
  let out : Array[String] = []
  for part in path.split("/") {
    let s = part.to_owned()
    if s != "" {
      out.push(s)
    }
  }
  out
}

///|
/// The routes an Agent Protocol client expects: create a thread, read it, run on it (blocking
/// or streaming over SSE), and read the run.
///
/// The adapter exports a pure `moonasgi.AsgiApp`, so any ASGI server (`mooncat`, `moonapi`, or a
/// custom host) can mount it directly without pulling in `moonapi`.
pub fn app(server : Server) -> @moonasgi.AsgiApp {
  async fn(scope, receive, send) {
    let http = match scope {
      @spec.Scope::Http(http) => http
      _ => return
    }
    let raw = read_body(receive)
    let segments = path_segments(http.path)
    match (http.http_method, segments) {
      ("POST", ["threads"]) => {
        let metadata = parse_json_body(raw).unwrap_or(Json::null())
        send_json(send, 200, server.create_thread(metadata).to_json())
      }
      ("GET", ["threads", thread_id]) =>
        match server.thread(thread_id) {
          Some(thread) => send_json(send, 200, thread.to_json())
          None => send_error(send, 404, "no such thread")
        }
      ("POST", ["threads", thread_id, "runs"]) => {
        let input = extract_input(parse_json_body(raw))
        if input == "" {
          return send_error(send, 400, "no input was given")
        }
        let ran = Ok(server.create_run(thread_id, input)) catch {
          error => Err(error)
        }
        match ran {
          Ok(run) => send_json(send, 200, run.to_json())
          Err(@agent.Refused(reason~)) => send_error(send, 404, reason)
          Err(error) => send_error(send, 500, @agent.describe(error))
        }
      }
      ("POST", ["threads", thread_id, "runs", "stream"]) => {
        let input = extract_input(parse_json_body(raw))
        if input == "" {
          return send_error(send, 400, "no input was given")
        }
        @asgi_sse.start(send)
        let ran = Ok(server.create_run(thread_id, input)) catch {
          error => Err(error)
        }
        match ran {
          Ok(run) =>
            @asgi_sse.push(
              send,
              @http_sse.Event::new(
                data=@moonjson.dumps(run.to_json()),
                kind="run",
                id=run.run_id,
              ),
              more_body=false,
            )
          Err(@agent.Refused(reason~)) =>
            @asgi_sse.push(
              send,
              @http_sse.Event::new(
                data=@moonjson.dumps(
                  Json::object(Map([("error", Json::string(reason))])),
                ),
                kind="error",
              ),
              more_body=false,
            )
          Err(error) =>
            @asgi_sse.push(
              send,
              @http_sse.Event::new(
                data=@moonjson.dumps(
                  Json::object(
                    Map([("error", Json::string(@agent.describe(error)))]),
                  ),
                ),
                kind="error",
              ),
              more_body=false,
            )
        }
        @asgi_sse.finish(send)
      }
      ("GET", ["threads", _thread_id, "runs", run_id]) =>
        match server.run(run_id) {
          Some(run) => send_json(send, 200, run.to_json())
          None => send_error(send, 404, "no such run")
        }
      _ => send_error(send, 404, "not found")
    }
  }
}
