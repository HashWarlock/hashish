module chord

// Roam's process owner has a readiness deadline. A plain Chord slot
// instead times only the initial connection. Keep that policy separate.
// See apps/roam/plugins/runner/worker-process.ts and docs/vroom/PI-LICENSE.
import hashish.internal.contracts

pub fn (r &WorkerRoute) waiting_for_lock() bool {
	return r.slot.status() == .starting && !r.slot.connected && !r.slot.unpublished
}

pub fn (r &WorkerRoute) awaiting_settlement() bool {
	return r.slot.awaiting_settlement()
}

// The owner observes the first endpoint to close. A link closing after
// exit, or its other end reporting the same close, cannot arm a timer.
pub fn (mut r WorkerRoute) link_ended(generation u64, server bool, cancelled bool, now i64) ! {
	if generation == 0 || generation != r.generation || now < r.slot.now_ms {
		return error('Invalid worker link event')
	}
	live := r.slot.status() in [.starting, .running, .stopping]
		&& !r.slot.unpublished && !r.slot.killed && !r.slot.link_down
	step := contracts.runner_disconnect(live, r.slot.status() == .stopping, server, cancelled)
	if step == 0 { return }
	r.slot.link_down = true
	r.slot.grace_since = contracts.runner_grace(true, r.slot.grace_since, now)
	r.slot.now_ms = now
	if step == 1 {
		r.slot.state = .stopping
	} else if step == 2 && r.slot.ready {
		r.slot.cause = .lost
	}
}

// A late stop takes ownership of an uncounted link loss but leaves
// the original deadline intact. There is no IPC request on a dead link.
fn (mut r WorkerRoute) stop_process(now i64) !WorkerAction {
	if r.slot.link_down && !r.slot.unpublished {
		r.slot.state = .stopping
		r.slot.grace_since = contracts.runner_grace(true, r.slot.grace_since, now)
		r.slot.now_ms = now
		return .none
	}
	return r.deliver(.stop, now)!
}

pub fn (mut r WorkerRoute) tick(now i64) !WorkerAction {
	if now < r.slot.now_ms { return error('Invalid worker clock') }
	active := r.slot.status() in [.starting, .running, .stopping] && !r.slot.killed && !r.slot.unpublished
	if contracts.runner_terminate(active, r.slot.ready, r.slot.started_at, r.slot.grace_since, now) {
		r.slot.killed = true
		r.slot.now_ms = now
		if r.slot.state == .running && r.slot.link_down { r.slot.cause = .lost }
		return .kill
	}
	// Once disconnected, an idle hint cannot change a loss to a stop.
	if active && r.slot.link_down {
		r.slot.now_ms = now
		return .none
	}
	return r.deliver(.tick, now)!
}

// Observe the exit before waiting on storage. A nonzero return is
// different from a signal, even when a shutdown was requested. The
// native adapter supplies the signal bit separately from the exit code.
pub fn (mut r WorkerRoute) process_exited(generation u64, code int, signal bool, now i64) ! {
	result := contracts.runner_exit(r.slot.ready, r.slot.status() == .stopping, code == 0,
		signal, r.slot.cause == .lost, r.slot.cause == .crash)
	r.slot.advance(WorkerEvent{
		kind: .exited
		incarnation: generation
		at_ms: now
		exit_code: code
	})!
	r.slot.cause = match result {
		1 { WorkerEndCause.unspecified }
		2 { WorkerEndCause.lost }
		else { WorkerEndCause.crash }
	}
	r.idle = false
}

// Called by the same owner once the generation's store and input
// staging have settled. Only this transition may start a retry timer.
pub fn (mut r WorkerRoute) settled(generation u64, now i64) !WorkerAction {
	if generation != r.generation || !r.slot.unpublished { return error('Unexpected worker settlement') }
	action := r.deliver(.settled, now)!
	if action == .failed { r.recovery.fail(now) }
	return action
}

// Already drained workers with a normal return code. Even 137 can
// be an ordinary nonzero exit. Only the process owner can attest a signal.
pub fn (mut r WorkerRoute) reaped(generation u64, code int, now i64) !WorkerAction {
	r.process_exited(generation, code, false, now)!
	return r.settled(generation, now)!
}
