///|
struct LineGoalState {
  pos : Int32
  steps : Int32
}

///|
impl @mcts.GameState for LineGoalState with fn legal_moves(self) {
  if self.pos >= 3 || self.steps >= 3 {
    []
  } else {
    [1, 2]
  }
}

///|
impl @mcts.GameState for LineGoalState with fn apply_move(self, mv) {
  { pos: self.pos + mv, steps: self.steps + 1, }
}

///|
impl @mcts.GameState for LineGoalState with fn is_terminal(self) {
  self.pos >= 3 || self.steps >= 3
}

///|
impl @mcts.GameState for LineGoalState with fn evaluate(self) {
  if self.pos >= 3 {
    1.0
  } else {
    self.pos.to_double() / 3.0
  }
}

///|
impl @mcts.GameState for LineGoalState with fn turn(_self) {
  0
}

///|
impl @mcts.GameState for LineGoalState with fn state_key(self) {
  (self.pos.to_uint64() << 16) | self.steps.to_uint64()
}

///|
test "LatsPlanner selects valid winning action over GameState snapshot" {
  let planner = @plan.LatsPlanner::new(
    config=@plan.LatsConfig::new(iterations=24, rollout_limit=6, seed=7UL),
  )
  let res = planner.search(LineGoalState::{ pos: 0, steps: 0, })
  assert_true(res.action is Some(1) || res.action is Some(2))
  assert_eq(planner.slots().length(), 2)
}
