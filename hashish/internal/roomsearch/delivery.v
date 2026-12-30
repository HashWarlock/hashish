module roomsearch

// One trusted event loop owns a server. Enqueue a one-shot callback on
// that loop after the requested milliseconds. No thread is created here.
import hashish.internal.contracts
import rand

pub type RetryScheduler = fn (int, fn ())

pub struct SearchRecovery {
pub:
	unresolved int
	scheduled  bool
	scanning   bool
	pages      u64
	attempts   u64
	failures   u64
	retries    u64
}

// Install before attaching workers. With no event loop registered,
// preserve the synchronous host's retire-on-I/O-failure behavior.
pub fn (server SessionSearch) schedule_recovery(after RetryScheduler) ! {
	mut s := server.state
	s.enter()!
	defer { s.leave() }
	if s.workers.len != 0 || s.scheduler != none { return error(search_error) }
	s.scheduler = after
}

// Aggregate observations for the host, never transcript ids, query text
// or SQLite error details. A waiting timer does not keep a worker busy.
pub fn (server SessionSearch) recovery() SearchRecovery {
	s := server.state
	return SearchRecovery{s.pending.len, s.timer != '', s.busy, s.pages, s.attempts, s.failures, s.retries}
}

fn (mut s SearchState) schedule() {
	after := s.scheduler or { return }
	delay := contracts.search_retry_delay(s.woke, s.pending.len > 0, !s.closed, s.timer != '')
	s.woke = false
	if delay == 0 { return }
	id := rand.uuid_v4()
	s.timer = id
	server := SessionSearch{s}
	after(delay, fn [server, id] () { server.retry_pending(id) })
}

fn (server SessionSearch) retry_pending(id string) {
	mut s := server.state
	if !contracts.search_timer_fire(!s.closed, s.busy, id != '' && id == s.timer, s.pending.len > 0) {
		return
	}
	s.timer = ''
	s.busy = true
	s.retries++
	for token in s.pending.keys() {
		s.sync_worker(token) or { s.detach(token) }
	}
	// No new timer for an unsuccessful retry. A real commit observed
	// during the attempt is processed separately by leave.
	s.leave()
}

fn (mut s SearchState) wake_pending() {
	s.timer = ''
	s.woke = true
	for token in s.pending.keys() { s.dirty[token] = true }
}

// A failed write can have a committed receipt. Re-read the authoritative
// bookmark before scheduling work. Never replay a cached page or payload.
fn (mut s SearchState) interrupted(token string, before Bookmark) ! {
	s.failures++
	if s.scheduler == none {
		s.stop()
		return error(search_error)
	}
	w := s.binding(token)!
	fresh := s.index.lookup(w.key) or {
		s.stop()
		return error(search_error)
	}
	if !contracts.search_retryable(true, !s.closed && token in s.workers, fresh.removed,
		before.generation == fresh.generation, before.opening == fresh.opening,
		before.through, fresh.through) {
		return error(search_error)
	}
	s.pending[token] = true
}
