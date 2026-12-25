///|
test "search_flag_world delegates flag-world GOAP planning to moonmind/goap" {
  let start = @goap.WorldState::from_entries([
    ("has_key", false),
    ("door_open", false),
  ])
  let actions = [
    @goap.GoapAction::new(
      "pickup_key",
      cost=1.0,
      preconditions=@goap.WorldState::new(),
      effects=@goap.WorldState::from_entries([("has_key", true)]),
    ),
    @goap.GoapAction::new(
      "open_door",
      cost=2.0,
      preconditions=@goap.WorldState::from_entries([("has_key", true)]),
      effects=@goap.WorldState::from_entries([("door_open", true)]),
    ),
  ]
  let goal = @goap.GoapGoal::new(
    "escape",
    @goap.WorldState::from_entries([("door_open", true)]),
  )
  assert_eq(
    @plan.search_flag_world(actions, start, goal),
    Some(["pickup_key", "open_door"]),
  )
  let impossible = @goap.GoapGoal::new(
    "fly",
    @goap.WorldState::from_entries([("can_fly", true)]),
  )
  assert_eq(@plan.search_flag_world(actions, start, impossible), None)
}
