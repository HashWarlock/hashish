module chord

// V binding of Chord's held address, suspend, retry and worker state.
// A serial owner performs process I/O. No route method accepts an executable,
// principal or provider. See docs/vroom/PI-LICENSE.
import hashish.internal.contracts

pub struct WorkerView {
pub:
	status     WorkerStatus
	holds      int
	idle       bool
	generation u64
}

pub struct WorkerRoute {
mut:
	slot       WorkerSlot
	holds      int
	released   i64
	suspended  bool
	idle       bool
	generation u64
	recovery   RunnerRecovery
}

pub fn worker_route(idle_ms int) WorkerRoute {
	return WorkerRoute{ slot: WorkerSlot{ idle_ms: idle_ms } }
}

pub fn (r &WorkerRoute) view() WorkerView {
	return WorkerView{
		status:     r.slot.status()
		holds:      r.holds
		idle:       r.slot.status() == .running && r.idle
		generation: r.generation
	}
}

pub fn (r &WorkerRoute) reserved() bool {
	return r.holds > 0 || r.slot.status() in [.starting, .running, .stopping]
}

// Preserve the lost-link recovery window across the last release. Forget
// only clean, unheld addresses after the last exit has been published.
pub fn (r &WorkerRoute) forgettable(now i64) bool {
	return r.holds == 0 && r.slot.status() == .empty && now >= r.slot.now_ms
		&& now - r.slot.now_ms >= 60_000
}

// Browser tabs can disappear without ever issuing retry. Retain an
// abandoned failure for one minute after both release and settlement,
// then free its address. Timed owners keep the slot until the retry is due.
pub fn (r &WorkerRoute) abandoned(now i64) bool {
	return r.holds == 0 && r.slot.status() == .failed && now >= r.slot.now_ms
		&& now >= r.released && now - r.slot.now_ms >= 60_000 && now - r.released >= 60_000
}

pub fn (r &WorkerRoute) wants_worker() bool {
	return r.holds > 0 && !r.suspended && r.slot.status() == .empty
}

fn (mut r WorkerRoute) deliver(kind WorkerEventKind, now i64) !WorkerAction {
	return r.slot.advance(WorkerEvent{
		incarnation: r.generation
		kind:        kind
		at_ms:       now
		idle:        r.idle && r.holds == 0
	})
}

// Recheck admission before every generation, including lost-link recovery.
// A denied automatic replacement is parked as a failed start by the owner.
pub fn (mut r WorkerRoute) begin(authorized bool, closing bool, now i64) ! {
	if !contracts.worker_launch(authorized, r.suspended, r.slot.status() == .empty, r.holds, closing)
		|| now < r.slot.now_ms || r.generation == max_u64 {
		return error('Worker start refused')
	}
	r.generation++
	r.idle = false
	r.deliver(.start, now)!
}

pub fn (mut r WorkerRoute) request(kind string, now i64) !WorkerAction {
	if now < r.slot.now_ms { return error('Invalid worker clock') }
	match kind {
		'hold', 'release' {
			change := if kind == 'hold' { 1 } else { -1 }
			next := contracts.worker_holds(r.holds, change)
			if next < 0 { return error('Invalid worker hold count') }
			if r.slot.status() == .running && !r.slot.killed && (next == 0 || r.holds == 0) {
				// A held reference keeps the address busy even with no task.
				// Start the idle timer on the last release, never retroactively.
				r.slot.advance(WorkerEvent{
					incarnation: r.generation
					kind:        .idle
					at_ms:       now
					idle:        r.idle && next == 0
				})!
			}
			r.holds = next
			if next == 0 {
				r.suspended = false
				r.released = now
			}
		}
		'stop' {
			r.suspended = r.holds > 0
			if r.slot.status() in [.starting, .running] { return r.deliver(.stop, now)! }
		}
		'retry' {
			if r.slot.status() == .failed { r.deliver(.retry, now)! }
			r.recovery = RunnerRecovery{}
			r.suspended = false
		}
		'status' {}
		else { return error('Unexpected worker request') }
	}
	return .none
}

// Only messages emitted by the locally launched worker are accepted here.
// A process may still flush its last messages after receiving a stop.
pub fn (mut r WorkerRoute) report(generation u64, kind WorkerEventKind, idle bool, now i64) !WorkerAction {
	if generation != r.generation || kind !in [.started, .ready, .idle, .fatal] {
		return error('Unexpected worker report')
	}
	if r.slot.status() == .stopping { return .none }
	action := r.slot.advance(WorkerEvent{
		incarnation: generation
		kind:        kind
		at_ms:       now
		idle:        idle && r.holds == 0
	})!
	if kind in [.ready, .idle] { r.idle = idle }
	return action
}

// Ask the owner to check for newly queued work before committing to an
// idle stop. A held, busy, or explicitly stopped route never needs a scan.
pub fn (r &WorkerRoute) idle_due(now i64) bool {
	return !r.slot.killed && !r.slot.link_down && r.slot.idle_due(now)
}

// A queued turn is not yet a claim. Give the child another polling window
// without publishing a false busy transition or changing the hold count.
pub fn (mut r WorkerRoute) defer_idle(now i64) ! {
	if now < r.slot.now_ms || !r.idle_due(now) { return error('Unexpected idle deferral') }
	r.slot.advance(WorkerEvent{ incarnation: r.generation, kind: .idle, at_ms: now })!
	r.deliver(.idle, now)!
}

pub fn (mut r WorkerRoute) tick(now i64) !WorkerAction {
	return r.deliver(.tick, now)!
}

// The V child commits synchronously in its own process. Call only after
// draining the pipes, reaping that child and closing its process handles.
// A failed generation stays parked until an explicit retry or the owner's
// recovery timer. A single lost link can recover immediately.
pub fn (mut r WorkerRoute) reaped(generation u64, code int, now i64) !WorkerAction {
	r.slot.advance(WorkerEvent{
		kind:        .exited
		incarnation: generation
		at_ms:       now
		exit_code:   code
	})!
	r.idle = false
	action := r.deliver(.settled, now)!
	if action == .failed { r.recovery.fail(now) }
	return action
}
