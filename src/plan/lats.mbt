///|
/// Configuration for Language Agent Tree Search (`LATS`).
pub(all) struct LatsConfig {
  c_uct : Double
  iterations : Int32
  rollout_limit : Int32
  seed : UInt64
}

///|
/// Create a [`LatsConfig`] with standard UCT exploration parameters.
pub fn LatsConfig::new(
  c_uct~ : Double = 1.414,
  iterations~ : Int32 = 32,
  rollout_limit~ : Int32 = 16,
  seed~ : UInt64 = 42UL,
) -> LatsConfig {
  { c_uct, iterations, rollout_limit, seed, }
}

///|
/// Result returned by [`LatsPlanner::search`].
pub(all) struct LatsResult {
  action : Int32?
  iterations : Int32
}

///|
/// Deterministic PRNG adapter satisfying `@moonrand/contract.Rng` for `@moonmind/mcts`.
priv struct LatsRng {
  mut state : UInt64
}

///|
fn LatsRng::new(seed : UInt64) -> LatsRng {
  { state: if seed == 0UL { 0x9E3779B97F4A7C15UL } else { seed }, }
}

///|
impl @contract.Rng for LatsRng with fn next_u64(self) {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
/// Language Agent Tree Search planner delegating UCT selection and backpropagation
/// to `@moonmind/mcts.Mcts`.
pub struct LatsPlanner {
  config : LatsConfig
}

///|
/// Construct a [`LatsPlanner`] from `config`.
pub fn LatsPlanner::new(
  config~ : LatsConfig = LatsConfig::new(),
) -> LatsPlanner {
  { config, }
}

///|
/// Expose tunable slots for expansion and reflection prompting.
pub fn LatsPlanner::slots(_self : LatsPlanner) -> Array[@agent.TuneSlot] {
  [
    @agent.TuneSlot::new(
      "lats.expand",
      @agent.SlotKind::Instruction,
      description="Candidate action expansion prompt for LATS",
    ),
    @agent.TuneSlot::new(
      "lats.reflect",
      @agent.SlotKind::Instruction,
      description="Self-reflection scoring prompt for LATS",
    ),
  ]
}

///|
/// Run UCT tree search from `root` over any `@moonmind/mcts.GameState` snapshot state.
pub fn[S : @mcts.GameState] LatsPlanner::search(
  self : LatsPlanner,
  root : S,
) -> LatsResult {
  let engine = @mcts.Mcts::new(
    c_uct=self.config.c_uct,
    iterations=self.config.iterations,
    rollout_limit=self.config.rollout_limit,
  )
  let rng = LatsRng::new(self.config.seed)
  let action = engine.search(root, rng)
  { action, iterations: self.config.iterations, }
}
