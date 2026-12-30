///|
/// Formally proved agent harness, budget, bi-temporal memory, LATS, guardrail,
/// and profile optimization invariants.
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

///|
/// Bi-temporal fact closure never produces an inverted interval (`valid_until >= old_from`).
pub fn close_fact_until(
  old_from : Int32,
  new_from : Int32,
) -> Int32 where {
  proof_require: old_from >= 0 && new_from >= 0,
  proof_ensure: r => r >= old_from,
} {
  if new_from > old_from {
    new_from
  } else {
    old_from
  }
}

///|
/// Replaced bi-temporal intervals never overlap (`old_until <= new_from`).
pub fn intervals_disjoint(
  old_from : Int32,
  old_until : Int32,
  new_from : Int32,
) -> Bool where {
  proof_require: old_from >= 0 && old_until >= old_from && old_until <= new_from,
  proof_ensure: r => r == true,
} {
  old_until <= new_from
}

///|
/// A point-in-time query inside `[valid_from, valid_until)` reports active.
pub fn interval_contains(
  valid_from : Int32,
  valid_until : Int32,
  as_of : Int32,
) -> Bool where {
  proof_require: valid_from <= as_of && as_of < valid_until,
  proof_ensure: r => r == true,
} {
  as_of >= valid_from && as_of < valid_until
}

///|
/// LATS node visit count strictly increases by 1 on backpropagation.
pub fn lats_visit_step(
  visits : Int32,
) -> Int32 where {
  proof_require: visits >= 0 && visits < 2147483647,
  proof_ensure: r => r > visits && r >= 1,
} {
  visits + 1
}

///|
/// Input Tripwire guard enforces zero additional tool executions once tripped.
pub fn tool_calls_after_tripwire(
  before : Int32,
  tripped : Bool,
  requested : Int32,
) -> Int32 where {
  proof_require: before >= 0 &&
  requested >= 0 &&
  tripped == true &&
  before <= 1000000 &&
  requested <= 1000000,
  proof_ensure: r => r == before,
} {
  if tripped {
    before
  } else {
    before + requested
  }
}

///|
/// Adding a knapsack item never exceeds the remaining token budget.
pub fn knapsack_budget_safe(
  used : Int32,
  cost : Int32,
  budget : Int32,
) -> Int32 where {
  proof_require: used >= 0 &&
  cost >= 0 &&
  budget >= used &&
  used <= 1000000 &&
  cost <= 1000000,
  proof_ensure: r => used <= r && r <= budget,
} {
  if used + cost <= budget {
    used + cost
  } else {
    used
  }
}

///|
/// Pareto dominance is irreflexive on integer objectives `(score, tokens)`.
pub fn pareto_irreflexive(
  score : Int32,
  tokens : Int32,
) -> Bool where {
  proof_ensure: r => r == false,
} {
  (score >= score && tokens <= tokens) && (score > score || tokens < tokens)
}

///|
/// Merging two profiles yields at most the sum of their slot counts.
pub fn merge_slot_bound(
  left_slots : Int32,
  right_slots : Int32,
  overlap : Int32,
) -> Int32 where {
  proof_require: left_slots >= 0 &&
  right_slots >= 0 &&
  overlap >= 0 &&
  overlap <= left_slots &&
  overlap <= right_slots &&
  left_slots <= 1000000 &&
  right_slots <= 1000000,
  proof_ensure: r => {
    r >= left_slots && r >= right_slots && r <= left_slots + right_slots
  },
} {
  left_slots + right_slots - overlap
}
