module roomfiles

import crypto.rand
import hashish.internal.contracts

// Readers share one server's change feed. Only the exact path and its
// containing folder are invalidated. No callbacks run under the lock.
struct WatchEntry {
	machine string
	path    string
	pending bool
}

@[noinit]
pub struct FileWatch {
	hold   FileHold
	access Access
	id     string
}

pub fn (h FileHold) watch(path string) !FileWatch {
	selected := h.select_path(path, 'info')!
	req := selected.access.lease.request
	id := rand.bytes(16)!.hex()
	mut tickets := h.server.tickets
	tickets.gate.lock()
	defer { tickets.gate.unlock() }
	if tickets.watches.len >= 512 || id in tickets.watches { return error(unavailable) }
	tickets.watches[id] = WatchEntry{req.machine, req.path, false}
	return FileWatch{h, selected.access, id}
}

pub fn (watch FileWatch) close() {
	mut tickets := watch.hold.server.tickets
	tickets.gate.lock()
	tickets.watches.delete(watch.id)
	tickets.gate.unlock()
}

// Coalesce multiple commits into a single invalidation. The consumer
// calls show/read or refresh for a freshly authorized view.
pub fn (watch FileWatch) poll() !bool {
	mut tickets := watch.hold.server.tickets
	tickets.gate.lock()
	row := tickets.watches[watch.id] or {
		tickets.gate.unlock()
		return error(unavailable)
	}
	if row.pending { tickets.watches[watch.id] = WatchEntry{ ...row, pending: false } }
	tickets.gate.unlock()
	if !watch.hold.server.allowed(watch.access) {
		watch.close()
		return error(unavailable)
	}
	return row.pending
}

fn (s FileServer) tell(req Request) {
	mut tickets := s.tickets
	parent := req.path.all_before_last('/')
	parent_path := if parent == '' { '/' } else { parent }
	tickets.gate.lock()
	defer { tickets.gate.unlock() }
	tickets.clock++
	// Bound revision storage independent of the number of commits.
	// After eviction older snapshots must refresh once before exposure.
	if tickets.changes.len >= 4096 {
		tickets.changes.clear()
		tickets.floor = tickets.clock
	}
	tickets.changes[req.machine + parent_path] = tickets.clock
	for id, row in tickets.watches {
		if contracts.upload_changed(true, row.machine == req.machine, row.path == req.path, row.path == parent_path) {
			tickets.watches[id] = WatchEntry{ ...row, pending: true }
		}
	}
}

fn (s FileServer) revision(req Request) u64 {
	mut tickets := s.tickets
	tickets.gate.lock()
	defer { tickets.gate.unlock() }
	return tickets.changes[req.machine + req.path] or { tickets.floor }
}
