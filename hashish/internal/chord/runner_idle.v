module chord

// A serial owner advances this clock. Like Pi's runner worker, it watches
// both host activity and plugin busy reports, and rechecks them at expiry.
import hashish.internal.contracts

pub enum ActivityKind {
	reference
	call
	job
	busy
}

pub struct WorkerActivity {
pub mut:
	references int
	calls      int
	jobs       int
	lingering  int
	busy       i64
	ending     bool
}

fn (a WorkerActivity) quiet() bool {
	return contracts.runner_quiet(a.ending, a.references, a.calls, a.jobs, a.lingering, a.busy)
}

struct ActivityLease {
	kind  ActivityKind
	since i64 = -1
	delay int
}

pub struct RunnerIdle {
	idle_ms  int
	declared i64
mut:
	clock  i64
	armed  i64 = -1
	ending bool
	serial i64
	held   map[i64]ActivityLease
}

pub fn runner_idle(idle_ms int, busy i64) !RunnerIdle {
	if idle_ms <= 0 || busy < 0 || busy > 9007199254740991 {
		return error('Invalid runner settings')
	}
	mut r := RunnerIdle{ idle_ms: idle_ms, declared: busy }
	r.changed()
	return r
}

pub fn (r &RunnerIdle) activity() WorkerActivity {
	mut a := WorkerActivity{ busy: r.declared, ending: r.ending }
	for _, hold in r.held {
		if hold.since >= 0 {
			a.lingering++
			continue
		}
		match hold.kind {
			.reference { a.references++ }
			.call { a.calls++ }
			.job { a.jobs++ }
			.busy { a.busy++ }
		}
	}
	return a
}

fn (mut r RunnerIdle) changed() {
	quiet := r.activity().quiet()
	action := contracts.runner_idle_action(r.clock, r.clock, r.idle_ms, true, quiet, false)
	r.armed = if action == 2 { r.clock } else { i64(-1) }
}

pub fn (mut r RunnerIdle) hold(kind ActivityKind) !i64 {
	id := contracts.runner_activity_id(r.ending, r.held.len, r.serial)
	if id == 0 { return error('Worker activity refused') }
	r.serial = id
	r.held[id] = ActivityLease{ kind: kind }
	r.changed()
	return id
}

pub fn (mut r RunnerIdle) release(id i64, linger_ms int) ! {
	hold := r.held[id]
	match contracts.runner_release_activity(id in r.held, hold.kind == .reference,
		hold.since >= 0, linger_ms) {
		0 { r.held.delete(id) }
		1 { r.held[id] = ActivityLease{hold.kind, r.clock, linger_ms} }
		else { return error('Invalid worker activity release') }
	}
	r.changed()
}

// Expiry of the last lingering object publishes a new activity snapshot.
// Like a delayed host watch, the idle interval starts when it is observed.
pub fn (mut r RunnerIdle) advance(now_ms i64) !bool {
	if now_ms < r.clock { return error('Invalid worker clock') }
	mut expired := []i64{}
	for id, hold in r.held {
		if contracts.worker_idle(hold.since >= 0, hold.since, now_ms, hold.delay) {
			expired << id
		}
	}
	for id in expired { r.held.delete(id) }
	due := contracts.worker_idle(!r.ending, r.armed, now_ms, r.idle_ms)
	action := contracts.runner_idle_action(r.clock, now_ms, r.idle_ms, expired.len > 0,
		r.activity().quiet(), due)
	match action {
		0, 3 { r.armed = -1 }
		1 {}
		2 { r.armed = now_ms }
		else { return error('Invalid worker clock') }
	}
	r.clock = now_ms
	return action == 3
}

pub fn (mut r RunnerIdle) end() {
	r.ending = true
	r.armed = -1
}
