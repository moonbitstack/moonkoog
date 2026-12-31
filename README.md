<div align="center">

# moonkoog

**An agent framework for MoonBit: a run is a state graph.**

[![Check and Test](https://github.com/moonbitstack/moonkoog/actions/workflows/ci.yml/badge.svg)](https://github.com/moonbitstack/moonkoog/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](./LICENSE)

[Home](https://moonbitstack.github.io/moonkoog/) · [Guide](https://moonbitstack.github.io/moonkoog/guide.html) · [Tour](https://moonbitstack.github.io/moonkoog/tour.html) · [API](https://moonbitstack.github.io/moonkoog/api.html) · [mooncakes](https://mooncakes.io/docs/moonbitstack/moonkoog)

</div>

An agent is a loop: ask a model, run what it asked for, feed the result back, ask again. What
makes an agent usable in a real program is everything around that loop — the state it keeps, the
place it stops, the way it is retried, the budget it may spend, and how it is reached from
outside.

moonkoog puts all of that on one engine. A run is a graph whose nodes talk to a model; the graph
checkpoints, resumes, interrupts, and nests, so an agent, a planner, a team and a protocol server
are the same machinery configured differently rather than four systems that have to agree.

```bash
moon add moonbitstack/moonkoog
```

## A first run

```mbt
async test "a first run" {
  let provider = @fake.Fake::text("A run is a graph that talks to a model.")
  let agent = @moonkoog.create_agent(
    provider,
    @moonkoog.AgentConfig::new("scripted").with_instructions("Answer in one sentence."),
  )
  assert_eq(agent.run("What is a run?"), "A run is a graph that talks to a model.")
}
```

`create_agent` takes a provider — anything implementing `Provider` — and a config. The config says
which model, what the instructions are, which tools may be called, which strategy the run follows,
what it may spend, and what middleware wraps its calls.

## The model

| Piece | What it is |
|:--|:--|
| **State** | `AgentState`: the conversation, the run's scratch space, and the calls it has spent. It round-trips through JSON, which is what makes a checkpoint a checkpoint. |
| **Strategy** | Data: named nodes, what each one does, and the edges between them. `single_run`, `chat`, `react`, `answer_only`, `structured_output` and the plan-and-execute loop are presets, and `single_run(streaming = true)` asks the provider for deltas; a node that decides where to go next returns a `Goto`. |
| **Nodes** | Four kinds cover a whole family of behaviours: a request (tools on, off, forced, several candidates, streamed, structured), a tool execution (all, or one), a history compression, and the exit. |
| **Middleware** | A chain around each model and tool call, taking the rest of the chain as a function. |
| **Events** | A run reports what it did; observers watch and interceptors rewrite the value in flight. |

A strategy is data, so a composed strategy — a plan, a team — compiles against the same runtime
and gets the same checkpointing, budgets and middleware for free.

## Tools

```mbt
async test "a tool" {
  let provider = @fake.Fake::new([
    @moonmuse.Reply::new(
      @moonmuse.Message::new(@moonmuse.Role::Assistant, [
        @moonmuse.Part::call("c1", "echo", Json::object(Map([("text", Json::string("hi"))]))),
      ]),
      finish=@moonmuse.Finish::Calls,
    ),
    @moonmuse.Reply::new(@moonmuse.Message::assistant("done")),
  ])
  let tool = @moonkoog.ToolSpec::new(
    name="echo",
    description="Echo the text back.",
    schema=Json::object(Map([("type", Json::string("object"))])),
    run=fn(args, _context) {
      match args {
        Object(fields) =>
          match fields.get("text") {
            Some(String(text)) => text
            _ => ""
          }
        _ => ""
      }
    },
  )
  let agent = @moonkoog.create_agent(
    provider,
    @moonkoog.AgentConfig::new("scripted").with_tools([tool]),
  )
  assert_eq(agent.run("echo hi"), "done")
}
```

A tool's body receives the arguments and the run's context, which is what lets a tool keep state:
the todo list, the approval gate and the retrieval tool all use it.

### Tools as annotations

A tool is usually a function the model may call. `#koog.tool` makes it one: each parameter becomes
a property of the tool's input schema, typed from its MoonBit type, and the ones with a default or
an optional type are not required. A parameter whose type is `RunContext` receives the run's
context and stays out of the schema. A `String` goes back to the model as it is; any other result
goes back as JSON.

<!-- nocheck -->
```moonbit
#koog.tool(description="Multiply two numbers")
fn multiply(a : Double, b : Double) -> Double {
  a * b
}

#koog.tool(name="greet", description="Greet someone, loudly when asked")
fn hello(name : String, loud~ : Bool = false) -> String {
  if loud { "HELLO, \{name}" } else { "hello, \{name}" }
}
```

The generator writes `tools()`, which an agent takes as it is:
`AgentConfig::new("assistant").with_tools(tools())`. It shares the schema derivation with
moonmcp's `#mcp.tool`, so a function described to a model and to an MCP client is described the
same way. Wire it into the build once. In `moon.mod`:

```
rule(name: "koog", command: "moonx moonbitstack/moonkoog/cmd/koog@0.10.3 -C \"$mod_dir\" \"$input\" -o \"$output\"")
```

and in the `moon.pkg` of the package holding the functions:

```
dev_build(rule: "tool", input: "tools.mbt", output: "tools.g.mbt")
formatter(ignore: [ "tools.g.mbt" ])
```

The state of a custom graph is annotated the same way, with moonstate's `#state.patch`.
`src/examples/07-annotated-tools` runs two annotated tools through a scripted model, and
`src/examples/08-di-assembly` assembles an agent from typed `@moondi` modules
(`agent_module`, `tool_module`, `middleware_module`, `memory_module`, `resolve_agent`,
and `provider_key` / `config_key` / `tools_key` / `middleware_key` / `saver_key` /
`store_key` / `executor_key` / `agent_key`).

## Middleware

Thirteen middlewares ship with the module. Each is a type with a `new` and no hidden global:

| Middleware | What it does |
|:--|:--|
| `ModelCallLimit` | Refuses a call once the run has spent its budget. |
| `ToolCallLimit` | Refuses a tool call, in total or for one tool. |
| `ModelRetry` | Retries the failures the provider calls retryable, with growing delays. |
| `ToolRetry` | Retries a failed tool call. |
| `ModelFallback` | Tries the alternatives in order when the primary fails. |
| `Summarization` | Folds an over-long conversation into a summary before sending it. |
| `ContextEditing` | Clears older tool results, or drops the oldest turns. |
| `TodoList` | Gives the model a list it writes its plan into. |
| `HumanInTheLoop` | Stops the run on a tool call until a person answers. |
| `Pii` | Scrubs personal data out of what the provider sees. |
| `ToolSelection` | Advertises only the tools a call needs. |
| `ShellTool` | Gives the model a shell, rooted where you say. |
| `FileSearch` | Gives the model a glob and a file reader, rooted where you say. |

```mbt
async test "a pipeline" {
  let provider = @fake.Fake::text("ok")
  let agent = @moonkoog.create_agent(
    provider,
    @moonkoog.AgentConfig::new("scripted")
    .with_middleware(@middleware.ModelCallLimit::new(limit=2))
    .with_middleware(@middleware.Pii::standard()),
  )
  assert_eq(agent.run("write to leo@example.com"), "ok")
  assert_eq(provider.seen()[0].messages[1].text_content(), "write to [email]")
}
```

## Planning and teams

`plan_and_execute` is a strategy: a planner node writes the steps, the model works through them
with its tools, and a step whose tool call failed sends the run back to the planner. Goal-oriented
planning is a search over world states — `GoapAction`, `GoapGoal`, `search` — independent of any
model, for the steps that can be planned without one.

An agent can also be handed to another one as a tool: `as_tool` wraps it in a `ToolSpec` whose
argument is a message and whose result is the other agent's answer, which is how a lead agent
delegates a sub-task without a second orchestration layer.

A team is a strategy whose nodes are agents. Each member is a nested graph over the same
conversation, so a member sees what the ones before it said; a handover is a tool that records
where the conversation should go, and the team's router follows. `swarm` follows the members'
own handovers; `supervisor` asks its model which member acts next.

```mbt
async test "a team" {
  let first = @fake.Fake::new([
    @moonmuse.Reply::new(
      @moonmuse.Message::new(@moonmuse.Role::Assistant, [
        @moonmuse.Part::call("c1", "handoff", Json::object(Map([("to", Json::string("writer"))]))),
      ]),
      finish=@moonmuse.Finish::Calls,
    ),
  ])
  let second = @fake.Fake::new([@moonmuse.Reply::new(@moonmuse.Message::assistant("written"))])
  let researcher = @moonkoog.create_agent(
    first,
    @moonkoog.AgentConfig::new("scripted", name="researcher")
    .with_tools([@moonkoog.handoff_tool(["writer"])]),
  )
  let writer = @moonkoog.create_agent(second, @moonkoog.AgentConfig::new("scripted", name="writer"))
  let team = @moonkoog.create_agent(
    first,
    @moonkoog.swarm(@moonkoog.AgentConfig::new("scripted", name="team"), [researcher, writer]),
  )
  assert_eq(team.run("write a line"), "written")
}
```

## Protocols

Six adapters put an agent behind something else. Each is a translation of events, tools and
interrupts the agent already has; none keeps a second copy of that state. All three agent
protocols are checked against their official SDKs in another process — the agent as an MCP
client, as an A2A server and client, and on ACP over stdio.

| Package | Direction |
|:--|:--|
| `moonkoog/mcp` | A server's tools as this agent's tools; this agent as an MCP server (`chat`). |
| `moonkoog/a2a` | An agent as an A2A executor; a remote agent as one tool. |
| `moonkoog/acp` | An agent behind ACP: events become `session/update`, a stop becomes a refusal. |
| `moonkoog/rag` | Retrieval as a tool, and retrieval before every call. |
| `moonkoog/skills` | A skill listing in the instructions, a skill's body loaded on demand. |
| `moonkoog/serve` | The Agent Protocol's threads and runs as a `moonasgi.AsgiApp` with `moonhttp/sse` streaming. |
| `moonkoog/actor` | Async pub/sub `ActorRuntime` over pluggable `ActorTransport`, with `moona2a` message bridging. |
| `moonkoog/tune` | Optional isolated optimizer subpackage (zero compile cost unless imported): compiles any agent, planner, RAG, or team slot tree into a JSON `CompiledProfile`. |

## Declarative signatures, adapters, and tuning

The lightweight core (`moonkoog` / `moonkoog/agent`) unifies structured calls, multi-sample search, and tunable slots with zero training dependencies:

- **Signatures (`SigSpec`, `Signature`, `#koog.sig`)**: declare `Input`, `Rationale`, and `Output` fields with multimodal `FieldMedia` (`Text`, `Json`, `History`, `Image`, `Audio`, `ToolCalls`, `Citations`, `Code`), inline `SigSpec::parse("history, question -> rationale, answer")`, and runtime constraints lowered into feedback-driven `refine`.
- **Adapters (`Adapter`)**: pluggable wire-format bridges (`ChatAdapter` with automatic JSON fallback, `XmlAdapter`, `JsonAdapter`, `ToolAdapter`, `TwoStepAdapter`, and `CustomAdapter`).
- **Inference combinators**: `predict`, `chain_of_thought`, `program_of_thought`, `best_of_n`, `refine`, `multi_chain_comparison`, and `parallel_batch` with deterministic `rollout_id` derivation (`rollout_extra`) so response caches stay collision-free yet reproducible.
- **Hierarchical slots & traces**: `TuneSlot`, `SlotPatch`, `CompiledProfile` (`save_json`/`load_json`), `Tunable`, and zero-intrusion `middleware::TraceRecorder` across `agent`, `plan` (`planner`/`replanner`), `multi` (`workers.<name>.*`), `rag` (`rag.query`/`rag.limit`), `Summarization`, and `ToolSelection`.
- **Six-family compiler (`moonkoog/tune`)**: kept strictly isolated from the core runtime so callers loading a `CompiledProfile` never compile `moondl`, `moonrl`, `moonml`, or `moonopt`. Families cover static/KNN few-shot (`LabeledFewShot`, `KnnFewShot`), trace bootstrapping & rule induction (`BootstrapFewShot`, `BootstrapSearch`, `RuleInductionTune`), coordinate & surrogate search with 0-1 token knapsack (`CoordinateTune`, `SurrogateTune`), introspective variance targeting (`IntrospectiveTune`), Pareto reflective evolution with significance gating (`ParetoReflectiveTune`, `EnsembleTune`), and weight distillation / group-relative policy updates (`DistillTune`, `LocalLoraFinetuner`, `PolicyGroupTune`, `JointTune`).

## Observability

`moonkoog/otel` turns a run into the two signals a GenAI trace is made of: an `invoke_agent` span
with the tokens it spent, and an `execute_tool` span per call, with the attribute names from the
semantic conventions. The tracer is yours; the library never reads a clock of its own.

## Consistency

The test suite runs on all four targets, and every case below passes.

- The strategy graph, the presets, history compression, agent-as-tool, the middleware, the event
  stream and a checkpoint each have a case transcribed from the suite of the agent framework this
  design is measured against. The cases keep the upstream names, so a reader can compare them one
  by one; the ones this design has no counterpart for are listed in the delivery note.
- The same graph, run by that other engine with the same scripted answers, produces the same steps
  node by node. The sequence is generated by a script and replayed as a test, so a change on
  either side shows up as a difference rather than as a test that keeps passing.
- MCP, A2A and ACP are checked against their official SDKs in a separate process: the agent calls
  an MCP server's tools, answers an A2A client, delegates to an A2A server, and is driven by an
  ACP client over stdio.
- Checkpoints are checked against a real PostgreSQL: one process stops for approval, another one
  resumes the thread and runs the approved tool. A thread can be rewound to an earlier checkpoint,
  and a conversation recorded under a wider tool set is rewritten, not rejected, when the agent
  that resumes it no longer offers those tools.
- Nothing is checked against a live model provider: a key and a network are the caller's, and the
  scripted provider is what a run's own tests use.

## License

Apache-2.0.
