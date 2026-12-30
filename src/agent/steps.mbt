///|
/// The run-start node.
pub async fn node_agent(
  runtime : Runtime,
  then : String,
  state : AgentState,
  run : @moonstate.Run,
) -> Array[@moonstate.Step[AgentState, Update]] {
  // A new turn starts clean: the failure the last turn recorded, if any, is not this turn's.
  let steps : Array[@moonstate.Step[AgentState, Update]] = [
    @moonstate.Step::Write(Forget(key=error_key)),
  ]
  match runtime.instructions {
    Some(instructions) =>
      if !has_system_message(state.messages) {
        let messages = [@moonmuse.Message::system(instructions)]
        for message in state.messages {
          messages.push(message)
        }
        steps.push(@moonstate.Step::Write(Replace(messages)))
      }
    None => ()
  }
  let context = runtime.context(run, state)
  for update in before_agent_hooks(runtime, context) {
    steps.push(@moonstate.Step::Write(update))
  }
  steps.push(@moonstate.Step::Goto(then))
  steps
}

///|
/// The model node: one call, then route on what came back.
pub async fn node_request(
  runtime : Runtime,
  mode : RequestMode,
  state : AgentState,
  run : @moonstate.Run,
) -> Array[@moonstate.Step[AgentState, Update]] {
  node_request_to(runtime, mode, finish_node, state, run)
}

///|
/// The model node with a different destination for a prose answer.
pub async fn node_request_to(
  runtime : Runtime,
  mode : RequestMode,
  then : String,
  state : AgentState,
  run : @moonstate.Run,
) -> Array[@moonstate.Step[AgentState, Update]] {
  if state.model_calls >= runtime.limits.iterations {
    return exhausted(runtime.limits.iterations)
  }
  let context = runtime.context(run, state)
  runtime.events.report(ModelStarted(name=runtime.name, model=runtime.model))
  let outcome = match mode {
    Choice(count) => choose_reply(runtime, context, state, mode, count)
    _ => {
      let request = runtime.request_for(mode, state)
      let call : ModelCall = { request, }
      pipeline_model(runtime, context, call, mode)
    }
  }
  match outcome {
    Replied(reply) => {
      runtime.events.report(ModelFinished(name=runtime.name, usage=reply.usage))
      let calls = reply.calls()
      let steps : Array[@moonstate.Step[AgentState, Update]] = [
        @moonstate.Step::Write(Append([reply.message])),
        @moonstate.Step::Write(Spend(model_calls=1, tool_calls=0)),
      ]
      for update in context.pending {
        steps.push(@moonstate.Step::Write(update))
      }
      if calls.length() > 0 {
        steps.push(@moonstate.Step::Goto(tools_node))
      } else {
        steps.push(@moonstate.Step::Goto(then))
      }
      steps
    }
    Halted(text) =>
      [@moonstate.Step::Write(Answer(text)), @moonstate.Step::Goto(finish_node)]
    Failed(reason~, ..) => failed(reason)
  }
}

///|
/// Ask `count` times, then keep the candidate the agent's chooser prefers.
async fn choose_reply(
  runtime : Runtime,
  context : RunContext,
  state : AgentState,
  mode : RequestMode,
  count : Int32,
) -> ModelOutcome {
  let candidates : Array[@moonmuse.Reply] = []
  let rounds = if count > 0 { count } else { 1 }
  for _ in 0..<rounds {
    let request = runtime.request_for(RequestMode::Tools, state)
    let call : ModelCall = { request, }
    match pipeline_model(runtime, context, call, mode) {
      Replied(reply) => candidates.push(reply)
      Halted(text) => return Halted(text)
      Failed(reason~, retryable~) => return Failed(reason~, retryable~)
    }
  }
  match runtime.chooser {
    Some(chooser) => {
      let reply = chooser.choose(candidates)
      Replied(reply)
    }
    None =>
      match candidates {
        [first, ..] => Replied(first)
        [] =>
          Replied(
            @moonmuse.Reply::new(
              @moonmuse.Message::assistant(""),
              finish=@moonmuse.Finish::Stop,
            ),
          )
      }
  }
}

///|
/// The tool node: run the calls, feed the results back, and route to the next agent when a tool
/// asked for a handover.
pub async fn node_execute(
  runtime : Runtime,
  mode : ExecuteMode,
  state : AgentState,
  run : @moonstate.Run,
) -> Array[@moonstate.Step[AgentState, Update]] {
  let calls = pending_calls(state)
  let context = runtime.context(run, state)
  let results : Array[@moonmuse.Part] = []
  let counts : Map[String, Int32] = Map([])
  let mut executed = 0
  if state.tool_calls >= runtime.limits.tool_calls {
    return exhausted(runtime.limits.tool_calls)
  }
  for index, part in calls {
    let selected = match mode {
      All => true
      Single(at) => at == index
    }
    if selected {
      match part {
        @moonmuse.Part::Call(id~, name~, args~) => {
          runtime.events.report(ToolStarted(name~, call_id=id))
          let args = (runtime.events.on_tool_call_starting)(name, args)
          let call : ToolCall = {
            part: @moonmuse.Part::Call(id~, name~, args~),
          }
          let (content, failed) = match pipeline_tool(runtime, context, call) {
            Done(content) => (content, false)
            Failed(reason) => (reason, true)
            Suspend(value) => return [@moonstate.Step::Interrupt(value)]
          }
          let content = (runtime.events.on_tool_call_completed)(name, content)
          if failed {
            (runtime.events.on_tool_call_failed)(name, content)
          }
          runtime.events.report(ToolFinished(name~, call_id=id, failed~))
          results.push(@moonmuse.Part::result(id, content, error=failed))
          counts[name] = counts.get(name).unwrap_or(0) + 1
          executed = executed + 1
        }
        _ => ()
      }
    }
  }
  let steps : Array[@moonstate.Step[AgentState, Update]] = [
    @moonstate.Step::Write(Append([@moonmuse.Message::new(Tool, results)])),
    @moonstate.Step::Write(Spend(model_calls=0, tool_calls=executed)),
  ]
  for name, added in counts {
    let key = "moonkoog.tool_count." + name
    let base = match state.storage.get(key) {
      Some(Number(value, ..)) => value.to_int()
      _ => 0
    }
    steps.push(
      @moonstate.Step::Write(
        Store(key~, value=Json::number((base + added).to_double())),
      ),
    )
  }
  for update in context.pending {
    steps.push(@moonstate.Step::Write(update))
  }
  match runtime.exit_tool {
    Some(exit_tool) =>
      if called_tool(calls, exit_tool) {
        steps.push(@moonstate.Step::Write(Answer("Chat finished")))
        steps.push(@moonstate.Step::Goto(finish_node))
        return steps
      }
    None => ()
  }
  match context.handover.val {
    Some(target) => {
      runtime.events.report(HandedOver(from=runtime.name, to=target))
      if runtime.has_node(target) {
        steps.push(@moonstate.Step::Write(Forget(key=handoff_key)))
        steps.push(@moonstate.Step::Goto(target))
      } else {
        // The agent that asked for the handover is a peer of a team: its own graph has no node
        // for the target, so it ends its turn and the team's router reads the marker.
        steps.push(@moonstate.Step::Goto(finish_node))
      }
    }
    None => steps.push(@moonstate.Step::Goto(model_node))
  }
  steps
}

///|
/// The compression node: replace older messages with a summary the model wrote.
pub async fn node_compress(
  runtime : Runtime,
  policy : HistoryPolicy,
  state : AgentState,
  run : @moonstate.Run,
) -> Array[@moonstate.Step[AgentState, Update]] {
  let context = runtime.context(run, state)
  match compress(runtime, context, state.messages, policy) {
    Done(messages) => [@moonstate.Step::Write(Replace(messages))]
    Refused(reason~) => failed(reason)
  }
}

///|
/// The run-end node: settle the answer, then let the middleware add anything it kept for the
/// end. A node with no successors ends the walk.
pub async fn node_finish(
  runtime : Runtime,
  state : AgentState,
  run : @moonstate.Run,
) -> Array[@moonstate.Step[AgentState, Update]] {
  // The answer is what the model last said. `state.text()` prefers the answer a previous turn
  // recorded, which on a continued thread is the turn before this one.
  let fresh = last_assistant_text(state)
  let answer = if fresh != "" { fresh } else { state.text() }
  let steps : Array[@moonstate.Step[AgentState, Update]] = [
    @moonstate.Step::Write(Answer(answer)),
  ]
  let context = runtime.context(run, state)
  for update in after_agent_hooks(runtime, context, state) {
    steps.push(@moonstate.Step::Write(update))
  }
  steps
}

///|
/// The reasoning node: ask the model what it has learned, without tools, and keep its answer in
/// the conversation so the next action is informed by it. Skipped on rounds that are not due.
pub async fn node_think(
  runtime : Runtime,
  state : AgentState,
  run : @moonstate.Run,
  prompt~ : String,
  every~ : Int32,
) -> Array[@moonstate.Step[AgentState, Update]] {
  let interval = if every > 0 { every } else { 1 }
  if state.model_calls % interval != 0 {
    return [@moonstate.Step::Goto(model_node)]
  }
  let context = runtime.context(run, state)
  let seeded_messages = state.messages.copy()
  seeded_messages.push(@moonmuse.Message::user(prompt))
  let seeded = { ..state, messages: seeded_messages, }
  let request = runtime.request_for(RequestMode::NoTools, seeded)
  let call : ModelCall = { request, }
  match pipeline_model(runtime, context, call, RequestMode::NoTools) {
    Replied(reply) =>
      [
        @moonstate.Step::Write(
          Append([@moonmuse.Message::user(prompt), reply.message]),
        ),
        @moonstate.Step::Write(Spend(model_calls=1, tool_calls=0)),
        @moonstate.Step::Goto(model_node),
      ]
    Halted(text) =>
      [@moonstate.Step::Write(Answer(text)), @moonstate.Step::Goto(finish_node)]
    Failed(reason~, ..) => failed(reason)
  }
}

///|
/// A node the caller registered on the runtime, by name.
pub async fn node_custom(
  runtime : Runtime,
  name : String,
  state : AgentState,
  run : @moonstate.Run,
) -> Array[@moonstate.Step[AgentState, Update]] {
  match runtime.custom.get(name) {
    Some(body) => body(runtime, state, run)
    None => failed("no node named \"" + name + "\" is registered")
  }
}
