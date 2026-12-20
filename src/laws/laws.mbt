///|
/// Formally proved agent harness, budget ceiling and actor mailbox invariants.
pub fn clamp_budget_remaining(
  used : Int32,
  limit : Int32,
) -> Int32 where {
  proof_require: used >= 0 && limit >= 0,
  proof_ensure: r => 0 <= r && r <= limit,
} {
  if used >= limit {
    0
  } else {
    limit - used
  }
}

///|
pub fn clamp_turn_limit(
  turns : Int32,
  max_turns : Int32,
) -> Int32 where {
  proof_require: max_turns >= 1,
  proof_ensure: r => 1 <= r && r <= max_turns,
} {
  if turns < 1 {
    1
  } else if turns > max_turns {
    max_turns
  } else {
    turns
  }
}

///|
pub fn cap_backoff_ms(
  delay : Int32,
  cap : Int32,
) -> Int32 where {
  proof_require: delay >= 0 && cap > 0,
  proof_ensure: r => 0 <= r && r <= cap,
} {
  if delay > cap {
    cap
  } else {
    delay
  }
}

///|
pub fn mailbox_pending_bounded(
  queued : Int32,
  capacity : Int32,
) -> Int32 where {
  proof_require: queued >= 0 && capacity > 0,
  proof_ensure: r => 0 <= r && r <= capacity,
} {
  if queued > capacity {
    capacity
  } else {
    queued
  }
}

///|
pub fn clamp_demo_count(
  chosen : Int32,
  max_demos : Int32,
) -> Int32 where {
  proof_require: chosen >= 0 && max_demos >= 0,
  proof_ensure: r => 0 <= r && r <= max_demos,
} {
  if chosen > max_demos {
    max_demos
  } else {
    chosen
  }
}
