module chord

// Pi packages/chord/src/remote/calls.ts (MIT, docs/vroom/PI-LICENSE).
// A serialized owner sends each returned batch in order. Store IDs only.
// The owner retains argument payloads, imposes its own byte budget and
// disposes the whole window with the link.
import hashish.internal.contracts

pub struct RemoteCall {
pub:
	id    i64
	hold  i64
	owner i64
}

pub struct CallWindow {
mut:
	limit   int
	active  map[i64]RemoteCall
	waiting []RemoteCall
	queued  map[i64]bool
}

pub fn (w &CallWindow) count() int {
	return w.active.len + w.waiting.len
}

pub fn (w &CallWindow) running(id i64) bool {
	return id in w.active
}

fn (mut w CallWindow) drain() []RemoteCall {
	n := contracts.remote_drain(w.limit, w.active.len, w.waiting.len)
	if n == 0 { return [] }
	start := w.waiting[..n].clone()
	for item in start {
		w.queued.delete(item.id)
		w.active[item.id] = item
	}
	w.waiting.delete_many(0, n)
	return start
}

pub fn (mut w CallWindow) opened(calls ?i64) ![]RemoteCall {
	limit := contracts.remote_window(calls != none, calls or { i64(0) })
	if w.limit != 0 || limit == 0 { return error('Invalid Chord call window') }
	w.limit = limit
	return w.drain()
}

pub fn (mut w CallWindow) submit(call RemoteCall) ![]RemoteCall {
	action := contracts.remote_submit(w.limit, w.active.len, w.waiting.len,
		call.id in w.active || call.id in w.queued, call.id, call.hold)
	if action == 0 { return error('Invalid or excessive Chord call') }
	if action == 2 {
		w.active[call.id] = call
		return [call]
	}
	w.waiting << call
	w.queued[call.id] = true
	return []
}

// Remove cancelled waiters before freeing any slots in the same turn.
pub fn (mut w CallWindow) remove_where(matches fn (RemoteCall) bool) []RemoteCall {
	mut removed := []RemoteCall{}
	mut kept := []RemoteCall{}
	for item in w.waiting {
		if matches(item) {
			w.queued.delete(item.id)
			removed << item
		} else {
			kept << item
		}
	}
	w.waiting = kept
	return removed
}

pub fn (mut w CallWindow) remove(id i64) bool {
	if id !in w.queued { return false }
	return w.remove_where(fn [id] (item RemoteCall) bool { return item.id == id }).len == 1
}

pub fn (mut w CallWindow) remove_hold(hold i64) []RemoteCall {
	return w.remove_where(fn [hold] (item RemoteCall) bool { return item.hold == hold })
}

pub fn (mut w CallWindow) clear() []RemoteCall {
	removed := w.waiting.clone()
	w.queued.clear()
	w.waiting = []
	return removed
}

pub fn (mut w CallWindow) freed(id i64) ![]RemoteCall {
	if id !in w.active { return error('Unknown Chord call') }
	w.active.delete(id)
	return w.drain()
}
