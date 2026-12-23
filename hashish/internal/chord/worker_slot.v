module chord

// Per-address decisions from Pi packages/chord/src/node/workers/workers.ts.
// See docs/vroom/PI-LICENSE. The owner serializes events, supplies monotonic
// milliseconds and performs the returned actions. No worker code runs here.
import hashish.internal.contracts

const worker_connect_ms = 60_000
const worker_grace_ms = 5_000

pub enum WorkerStatus {
	empty
	starting
	running
	stopping
	failed
}

pub enum WorkerEventKind {
	start
	started
	ready
	idle
	rollout
	reloaded
	reload_failed
	stop
	link_lost
	link_closed
	fatal
	tick
	exited
	settled
	retry
}

// A trusted supervisor assigns increasing positive incarnation numbers
// locally. start supplies the start message's set, rollout the desired set.
// Reports carry actual runs even after a partially failed reload. On exit,
// code zero means success and any other value includes abnormal termination.
pub struct WorkerEvent {
pub:
	kind        WorkerEventKind
	incarnation u64
	at_ms       i64
	scripts     []WorkerScript
	runs        map[string]LoadedScript
	idle        bool
	exit_code   int
}

pub enum WorkerAction {
	none
	reload
	wait_turn
	shutdown
	kill
	recover
	failed
	stopped
}

enum WorkerEndCause {
	unspecified
	lost
	crash
}

// One slot survives successive generations at the same address. Keep it
// across recovery so a second lost link within the minute fails the address.
pub struct WorkerSlot {
pub:
	idle_ms int = 300_000
mut:
	state            WorkerStatus
	incarnation      u64
	now_ms           i64
	last_recovery_ms i64 = -1
	started_at       i64
	connected        bool
	ready            bool
	idle_since       i64 = -1
	grace_since      i64 = -1
	start_set        StartSet
	runs             map[string]LoadedScript
	reloading        bool
	link_down        bool
	killed           bool
	cause            WorkerEndCause
	unpublished      bool
}

pub fn (slot &WorkerSlot) status() WorkerStatus {
	return slot.state
}

pub fn (slot &WorkerSlot) awaiting_settlement() bool {
	return slot.unpublished
}

// idle_due is a read-only hint for the owner's final work scan. A busy
// report before the tick cancels an idle shutdown at the same timestamp.
pub fn (slot &WorkerSlot) idle_due(now_ms i64) bool {
	return contracts.worker_idle(slot.state == .running, slot.idle_since, now_ms, slot.idle_ms)
}

// advance consumes one event. A tick fires due timers, so the owner should
// schedule ticks even when the worker is silent. A stop is the confirmed
// shutdown after any route suspension decision. After exited the owner must
// settle outstanding commits and submit settled before starting a replacement.
pub fn (mut slot WorkerSlot) advance(event WorkerEvent) !WorkerAction {
	if slot.idle_ms < 0 || event.at_ms < slot.now_ms {
		return error('Invalid worker clock or idle interval')
	}
	current := if event.kind == .start {
		event.incarnation > slot.incarnation
	} else {
		event.incarnation == slot.incarnation
	}
	if event.incarnation == 0 || !current {
		return error('Stale worker incarnation')
	}
	result := slot.transition(event)!
	slot.now_ms = event.at_ms
	return result
}

fn (mut slot WorkerSlot) transition(event WorkerEvent) !WorkerAction {
	if slot.unpublished {
		match event.kind {
			.settled { return slot.publish_exit(event.at_ms) }
			.tick, .stop { return .none }
			.rollout { return .wait_turn }
			else { return error('Worker exit awaits settlement') }
		}
	}
	if event.kind == .start {
		if slot.state != .empty { return error('Worker address is occupied or failed') }
		slot.incarnation = event.incarnation
		slot.state = .starting
		slot.started_at = event.at_ms
		slot.start_set = start_set_of(event.scripts)
		return .none
	}
	if slot.state in [.empty, .failed] {
		if event.kind in [.rollout, .retry] && slot.state == .failed {
			slot.state = .empty
			return .recover
		}
		if event.kind in [.tick, .rollout, .retry, .stop] { return .none }
		return error('No active worker')
	}
	if slot.killed && event.kind != .exited {
		if event.kind in [.tick, .stop, .link_lost, .link_closed] { return .none }
		return error('Worker termination pending')
	}
	match event.kind {
		.start, .settled { return error('Unexpected worker lifecycle event') }
		.started {
			if slot.state != .starting || slot.connected || slot.link_down {
				return error('Unexpected worker connection')
			}
			slot.connected = true
		}
		.ready {
			if slot.state != .starting || !slot.connected || slot.link_down {
				return error('Unexpected worker ready report')
			}
			slot.state = .running
			slot.ready = true
			slot.idle_since = if event.idle { event.at_ms } else { i64(-1) }
			slot.runs = event.runs.clone()
			slot.start_set = StartSet{}
		}
		.idle {
			if slot.state != .running || slot.link_down {
				return error('Unexpected worker idle report')
			}
			if !event.idle {
				slot.idle_since = -1
			} else if slot.idle_since < 0 {
				slot.idle_since = event.at_ms
			}
		}
		.rollout { return slot.rollout(event.scripts) }
		.reloaded, .reload_failed {
			if !slot.reloading || !slot.ready || slot.link_down {
				return error('Unexpected worker reload report')
			}
			slot.runs = event.runs.clone()
			slot.reloading = false
		}
		.stop { return slot.shutdown(event.at_ms) }
		.link_lost, .link_closed {
			if slot.link_down { return .none }
			slot.link_down = true
			slot.reloading = false
			if slot.state == .stopping { return .none }
			if event.kind == .link_lost {
				// The supervisor detected a lost link. Ask for shutdown now.
				slot.record_loss()
				return slot.shutdown(event.at_ms)
			}
			// The child disconnected. Its exit may still tell us it crashed.
			slot.grace_since = event.at_ms
		}
		.fatal {
			if slot.cause == .unspecified { slot.cause = .crash }
			slot.killed = true
			return .kill
		}
		.tick { return slot.tick(event.at_ms) }
		.exited {
			if slot.state == .running && event.exit_code == 0 { slot.record_loss() }
			if slot.state != .stopping && slot.cause == .unspecified { slot.cause = .crash }
			slot.reloading = false
			slot.unpublished = true
		}
		.retry {}
	}
	return .none
}

// One outstanding reload. A waiting caller retries its turn in order after
// the report, deciding against the actual result of the preceding turn.
fn (mut slot WorkerSlot) rollout(scripts []WorkerScript) WorkerAction {
	if slot.state == .stopping || slot.link_down { return .none }
	if slot.reloading { return .wait_turn }
	matches := if slot.ready {
		runs_all(slot.runs, scripts)
	} else {
		same_start(slot.start_set, scripts)
	}
	if matches { return .none }
	slot.reloading = true
	return .reload
}

fn (mut slot WorkerSlot) shutdown(at_ms i64) WorkerAction {
	if slot.state == .stopping { return .none }
	slot.state = .stopping
	slot.grace_since = at_ms
	return .shutdown
}

fn (mut slot WorkerSlot) record_loss() {
	if slot.cause == .unspecified {
		slot.cause = if slot.ready { WorkerEndCause.lost } else { WorkerEndCause.crash }
	}
}

fn (mut slot WorkerSlot) tick(now_ms i64) WorkerAction {
	if slot.grace_since >= 0 && now_ms - slot.grace_since >= worker_grace_ms {
		if slot.state != .stopping { slot.record_loss() }
		slot.killed = true
		return .kill
	}
	// The start timer ends at started. Loading until ready is unbounded.
	if slot.state == .starting && !slot.connected && now_ms - slot.started_at >= worker_connect_ms {
		slot.cause = .crash
		slot.killed = true
		return .kill
	}
	if slot.idle_due(now_ms) {
		return slot.shutdown(now_ms)
	}
	return .none
}

fn (mut slot WorkerSlot) publish_exit(now_ms i64) WorkerAction {
	// Measure the recovery window at publication, after the store barrier.
	can_recover := contracts.worker_recover(slot.ready, slot.cause == .lost, slot.last_recovery_ms, now_ms)
	clean := slot.cause == .unspecified
	slot.state = if clean || can_recover { WorkerStatus.empty } else { WorkerStatus.failed }
	slot.connected = false
	slot.ready = false
	slot.idle_since = -1
	slot.grace_since = -1
	slot.start_set = StartSet{}
	slot.runs = map[string]LoadedScript{}
	slot.link_down = false
	slot.killed = false
	slot.cause = .unspecified
	slot.unpublished = false
	if can_recover {
		slot.last_recovery_ms = now_ms
		return .recover
	}
	return if clean { WorkerAction.stopped } else { WorkerAction.failed }
}
