module mcpclient

// Pi keyed-line and pending-settles (MIT, docs/vroom/PI-LICENSE).
// The host shares one instance across editors of the same product.
// Independent processes also have SQLite's revision fence.
import hashish.internal.contracts
import sync
import time

@[heap]
struct RouteTurn {
	number u64
	ready chan bool = chan bool{cap: 1}
mut:
	handed bool
}

@[heap]
struct RouteQueue {
mut:
	turns []&RouteTurn
}

@[heap]
struct LinesState {
	gate &sync.Mutex = sync.new_mutex()
mut:
	serial u64
	lines map[string]&RouteQueue
}

pub struct RouteLines {
	state &LinesState = &LinesState{}
}

// A caller cancels a queued request by closing its signal. Once handed
// over, the active request must still release its turn in a defer.
fn (l RouteLines) enter(key string, signal chan int) ! {
	mut state := l.state
	state.gate.lock()
	if signal.closed {
		state.gate.unlock()
		return error(refused)
	}
	mut queue := state.lines[key] or {
		state.lines[key] = &RouteQueue{}
		state.gate.unlock()
		return
	}
	if queue.turns.len >= 256 { state.gate.unlock(); return error(refused) }
	state.serial++
	mut turn := &RouteTurn{number: state.serial}
	queue.turns << turn
	state.gate.unlock()
	for {
		select {
			_ := <-turn.ready {}
			_ := <-signal {}
			5 * time.millisecond {
				if !signal.closed { continue }
			}
		}
		break
	}
	state.gate.lock()
	defer { state.gate.unlock() }
	mut removed := false
	if !turn.handed {
		for i, waiting in queue.turns {
			if waiting.number == turn.number {
				queue.turns.delete(i)
				removed = true
				break
			}
		}
	}
	if !contracts.mcp_line_start(turn.handed, removed, !turn.handed && !removed) { return error(refused) }
}

fn (l RouteLines) leave(key string) {
	mut state := l.state
	state.gate.lock()
	defer { state.gate.unlock() }
	mut queue := state.lines[key] or { return }
	if queue.turns.len == 0 {
		state.lines.delete(key)
		return
	}
	mut next := queue.turns[0]
	queue.turns.delete(0)
	next.handed = true
	next.ready <- true
}

@[heap]
struct PendingState {
	gate &sync.Mutex = sync.new_mutex()
	round &sync.Mutex = sync.new_mutex()
mut:
	waiting map[string]bool
	stopped bool
}

// The host schedules one round on wake. A pause may itself receive new
// work. Never run host callbacks under the queue mutex.
pub struct RouteRecovery {
	state &PendingState = &PendingState{}
pub:
	wake    fn () @[required]
	pause   fn () @[required]
	report  fn (string) @[required]
	recover fn (string) !bool @[required]
}

pub fn (p RouteRecovery) close() {
	mut state := p.state
	state.gate.lock()
	state.stopped = true
	state.waiting.clear()
	state.gate.unlock()
}

pub fn (p RouteRecovery) pend(key string) {
	mut state := p.state
	state.gate.lock()
	if state.stopped { state.gate.unlock(); return }
	state.waiting[key] = true
	state.gate.unlock()
	p.wake()
}

pub fn (p RouteRecovery) round() ! {
	mut state := p.state
	if !state.round.try_lock() { return error(refused) }
	defer { state.round.unlock() }
	state.gate.lock()
	batch := state.waiting.keys()
	state.waiting = map[string]bool{}
	state.gate.unlock()
	mut failed := []string{}
	for key in batch {
		ok := p.recover(key) or {
			p.report(key)
			false
		}
		if !ok { failed << key }
	}
	if failed.len == 0 { return }
	p.pause()
	state.gate.lock()
	for key in failed {
		if contracts.mcp_requeue(true, key in state.waiting, state.stopped) { state.waiting[key] = true }
	}
	stopped := state.stopped
	state.gate.unlock()
	if !stopped { for _ in failed { p.wake() } }
}
