module testing

import hashish.internal.chord

pub type WorkerActivity = chord.WorkerActivity

pub enum WorkerHoldKind {
	reference
	job
	busy
}

// A handle belongs to exactly one worker. Releasing a copy cannot
// shorten a lingering reference or release an unrelated job.
@[noinit]
pub struct WorkerHold {
	instance &Instance
	id       i64
}

pub fn (h Host) hold_worker(kind WorkerHoldKind) !WorkerHold {
	mut s := h.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active || s.on_idle == none { return error(unavailable) }
	activity := match kind {
		.reference { chord.ActivityKind.reference }
		.job { chord.ActivityKind.job }
		.busy { chord.ActivityKind.busy }
	}
	id := s.runner.hold(activity) or { return error(unavailable) }
	return WorkerHold{s, id}
}

pub fn (hold WorkerHold) release(linger_ms int) ! {
	mut s := hold.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active { return error(unavailable) }
	s.runner.release(hold.id, linger_ms) or { return error(unavailable) }
}

pub fn (h Host) worker_activity() !WorkerActivity {
	s := h.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active || s.on_idle == none { return error(unavailable) }
	return WorkerActivity(s.runner.activity())
}

// Advance absolute virtual time. Commit the one-shot stop before calling
// the host outside the gate. The host decides whether to stop the fixture.
pub fn (h Host) advance_worker(now_ms i64) !bool {
	mut s := h.instance
	s.gate.lock()
	callback := s.on_idle or {
		s.gate.unlock()
		return error(unavailable)
	}
	if !s.active {
		s.gate.unlock()
		return error(unavailable)
	}
	stop := s.runner.advance(now_ms) or {
		s.gate.unlock()
		return error(unavailable)
	}
	s.gate.unlock()
	if stop { callback() }
	return stop
}

// End owns the final stop, even if an idle timer was armed earlier.
// Existing calls and releases can still settle.
pub fn (h Host) end_worker() ! {
	mut s := h.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active || s.on_idle == none { return error(unavailable) }
	s.runner.end()
}

fn (mut s Instance) begin_worker_call() !i64 {
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active { return error(unavailable) }
	if s.on_idle == none { return 0 }
	return s.runner.hold(.call) or { return error(unavailable) }
}

fn (mut s Instance) finish_worker_call(id i64) {
	if id == 0 { return }
	s.gate.lock()
	defer { s.gate.unlock() }
	s.runner.release(id, 0) or { s.failed = true }
}
