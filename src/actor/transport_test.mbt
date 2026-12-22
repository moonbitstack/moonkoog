///|
async test "SyncTransport delivers envelopes, buffers mailbox, and honours Closable" {
  let tr = @actor.SyncTransport::new(capacity=16)
  let seen : Array[String] = []
  tr.subscribe("ping", fn(env) { seen.push(env.id) })
  let env = @actor.Envelope::new("m1", "ping", "sender", Json::number(1.0))
  tr.publish(env)
  assert_eq(seen, ["m1"])
  let buffered = tr.drain_buffered(max=8)
  assert_eq(buffered.length(), 1)
  assert_eq(buffered[0].id, "m1")
  let child = tr.token().child()
  @moonsync.Closable::close_sync(tr)
  assert_true(child.is_cancelled())
  let after = Ok(tr.publish(env)) catch { err => Err(err) }
  assert_true(after is Err(_))
}
