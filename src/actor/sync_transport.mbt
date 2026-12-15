///|
/// Bounded actor transport combining `LocalTransport`, a backpressure/audit
/// `moonsync/chan::Mpmc[Envelope]` mailbox, and hierarchical `CancelToken`.
pub struct SyncTransport {
  inner : LocalTransport
  mailbox : @chan.Mpmc[Envelope]
  cancel : @moonsync.CancelToken
}

///|
/// Create a `SyncTransport` with bounded mailbox `capacity`.
pub fn SyncTransport::new(capacity~ : Int32 = 256) -> SyncTransport {
  {
    inner: LocalTransport::new(),
    mailbox: @chan.Mpmc::new(capacity~),
    cancel: @moonsync.CancelToken::new(),
  }
}

///|
/// Return the underlying `CancelToken` for child actor shutdown propagation.
pub fn SyncTransport::token(self : SyncTransport) -> @moonsync.CancelToken {
  self.cancel
}

///|
/// Drain up to `max` envelopes recorded in the bounded mailbox.
pub fn SyncTransport::drain_buffered(
  self : SyncTransport,
  max~ : Int32 = 64,
) -> Array[Envelope] {
  self.mailbox.recv_batch(max)
}

///|
pub extend SyncTransport with ActorTransport::{publish, subscribe}

///|
pub impl ActorTransport for SyncTransport with fn subscribe(
  self,
  topic,
  handler,
) {
  self.inner.subscribe(topic, handler)
}

///|
pub impl ActorTransport for SyncTransport with fn publish(self, envelope) {
  if self.cancel.is_cancelled() {
    raise ActorError::Transport("cancelled")
  }
  ignore(self.mailbox.try_send(envelope))
  self.inner.publish(envelope)
}

///|
pub impl @moonsync.Closable for SyncTransport with fn close_sync(self) {
  self.cancel.cancel()
  self.mailbox.close()
}
