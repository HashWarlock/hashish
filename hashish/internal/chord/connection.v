module chord

import hashish.internal.contracts

// Port of Pi packages/chord/src/surfaces/connection.ts (MIT, docs/vroom/PI-LICENSE).
// The owner serializes callbacks and executes intents in order. This loop
// has no clock, link handles, timers, or policy callbacks of its own.
const connection_first_ms = 250
const connection_timeout_ms = 20_000

pub enum ConnectionState {
	idle
	connecting
	connected
	waiting
}

pub enum ConnectionEventKind {
	start
	opened
	received
	closed
	timer
	wake
	retry_allowed
	retry_denied
	retry_rejected
	stop
}

// The ID comes from open for link events, schedule for timers, can_retry
// for answers. Start, wake and stop use zero. Time is the delivery time
// in monotonic milliseconds. Offline means known offline at that instant.
pub struct ConnectionEvent {
pub:
	kind    ConnectionEventKind
	at_ms   i64
	id      u64
	offline bool
}

pub enum ConnectionAction {
	watch
	unwatch
	report
	open
	close
	schedule
	cancel
	can_retry
}

pub struct ConnectionIntent {
pub:
	kind   ConnectionAction
	id     u64
	due_ms i64
	state  ConnectionState
}

// One link, one live timer and at most one retry question. All three use
// the same ID sequence so a delayed callback cannot target a different job.
pub struct ConnectionLoop {
mut:
	state      ConnectionState
	stopped    bool
	now_ms     i64
	serial     u64
	link       u64
	timer      u64
	due_ms     i64
	question   u64
	opened_at  i64 = -1
	last_frame i64
	woken_at   i64 = -1
	backoff    int = connection_first_ms
}

pub fn (c &ConnectionLoop) status() ConnectionState {
	return c.state
}

pub fn (c &ConnectionLoop) stopped() bool {
	return c.stopped
}

fn (mut c ConnectionLoop) report(state ConnectionState, mut out []ConnectionIntent) {
	c.state = state
	out << ConnectionIntent{ kind: .report, state: state }
}

fn (mut c ConnectionLoop) schedule(due_ms i64, mut out []ConnectionIntent) {
	c.serial++
	c.timer = c.serial
	c.due_ms = due_ms
	out << ConnectionIntent{ kind: .schedule, id: c.timer, due_ms: due_ms }
}

fn (mut c ConnectionLoop) cancel(mut out []ConnectionIntent) {
	if c.timer == 0 { return }
	out << ConnectionIntent{ kind: .cancel, id: c.timer }
	c.timer = 0
}

fn (mut c ConnectionLoop) connect(mut out []ConnectionIntent) {
	c.serial++
	c.link = c.serial
	c.opened_at = -1
	c.last_frame = c.now_ms
	c.report(.connecting, mut out)
	out << ConnectionIntent{ kind: .open, id: c.link }
	c.schedule(c.now_ms + connection_timeout_ms, mut out)
}

// Closing a link ends it immediately. Its later close notification is
// harmless, as is an open or a frame delivered after replacement.
fn (mut c ConnectionLoop) disconnect(local bool, offline bool, mut out []ConnectionIntent) {
	if local { out << ConnectionIntent{ kind: .close, id: c.link } }
	c.link = 0
	c.cancel(mut out)
	c.report(.waiting, mut out)
	if c.stopped { return }
	due, following := contracts.connection_retry(c.now_ms, c.opened_at, c.woken_at, offline, c.backoff)
	c.woken_at = -1
	c.backoff = following
	c.schedule(due, mut out)
	if c.question == 0 {
		c.serial++
		c.question = c.serial
		out << ConnectionIntent{ kind: .can_retry, id: c.question }
	}
}

fn (mut c ConnectionLoop) stop(mut out []ConnectionIntent) {
	c.stopped = true
	c.question = 0
	out << ConnectionIntent{ kind: .unwatch }
	if c.link != 0 {
		c.disconnect(true, false, mut out)
	} else {
		c.cancel(mut out)
	}
}

// advance processes exactly one input. A zero-delay timer is still a
// separate event, so stop or a retry denial can win before the next open.
pub fn (mut c ConnectionLoop) advance(e ConnectionEvent) ![]ConnectionIntent {
	mut out := []ConnectionIntent{}
	if c.stopped { return out }
	if !contracts.connection_clock(c.now_ms, e.at_ms) {
		return error('Invalid connection clock')
	}
	if c.serial > max_u64 - 2 && e.kind !in [.stop, .retry_denied] {
		return error('Connection IDs exhausted')
	}
	if e.kind in [.start, .stop, .wake] && e.id != 0 {
		return error('Unexpected connection event ID')
	}
	if c.state == .idle && e.kind != .start {
		if e.kind == .stop { c.stopped = true }
		return out
	}
	c.now_ms = e.at_ms
	match e.kind {
		.start {
			if c.state == .idle {
				out << ConnectionIntent{ kind: .watch }
				c.connect(mut out)
			}
		}
		.opened, .received, .closed {
			if !contracts.connection_callback(c.link, e.id) { return out }
			if e.kind == .closed {
				c.disconnect(false, e.offline, mut out)
			} else {
				c.last_frame = c.now_ms
				if e.kind == .opened {
					if c.state == .connecting { c.cancel(mut out) }
					c.opened_at = c.now_ms
					c.report(.connected, mut out)
				}
			}
		}
		.timer {
			action := contracts.connection_timer(c.timer, e.id, c.now_ms, c.due_ms, c.last_frame,
				c.state == .waiting, c.state == .connecting)
			if action == 0 { return out }
			c.timer = 0
			if action == 1 {
				c.connect(mut out)
			} else if action == 2 {
				c.disconnect(true, e.offline, mut out)
			}
		}
		.wake {
			c.woken_at = c.now_ms
			if c.state == .waiting {
				c.cancel(mut out)
				c.connect(mut out)
			} else if c.state == .connected {
				c.cancel(mut out)
				c.schedule(contracts.connection_wake(c.now_ms, c.last_frame), mut out)
			}
		}
		.retry_allowed, .retry_denied, .retry_rejected {
			if !contracts.connection_callback(c.question, e.id) { return out }
			c.question = 0
			if e.kind == .retry_denied { c.stop(mut out) }
		}
		.stop {
			c.stop(mut out)
		}
	}
	return out
}
