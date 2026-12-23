module durable

// One owner serializes publication, registry and close events. Callbacks
// may detach. They must return errors, not panic or publish recursively.
pub struct TaskGraphObserver {
pub:
	advance   fn (TaskGraphFrame) ! @[required]
	end       fn (string) !         @[required]
	watch     bool
	cancelled bool
}

pub struct TaskGraphAttachment {
pub:
	token i64
	value TaskGraph
}

@[heap]
pub struct TaskGraphView {
mut:
	mount      TaskGraphMount
	listeners  map[i64]TaskGraphObserver
	serial     i64
	closed     bool
	publishing bool
	errors     int
}

pub fn (v &TaskGraphView) observers() int {
	return v.listeners.len
}

pub fn (v &TaskGraphView) errors() int {
	return v.errors
}

// A cold attachment requires a complete authorized read of the session.
// The owner assembles this seed from all storage pages on the same line.
// Later observers attach to the current graph without reading their seed.
pub fn (mut v TaskGraphView) attach(seed TaskGraphCommit, registry TaskGraphRegistry, observer TaskGraphObserver) !TaskGraphAttachment {
	if v.closed || observer.cancelled || v.serial == max_graph_id || v.listeners.len >= 256 {
		return error('Graph attachment unavailable')
	}
	if v.listeners.len == 0 {
		if seed.memory { return error('Expected a durable graph snapshot') }
		cold := TaskGraphMount{}
		mount, _ := cold.project(seed, registry, true)!
		v.mount = mount
	}
	v.serial++
	v.listeners[v.serial] = observer
	return TaskGraphAttachment{ token: v.serial, value: v.mount.value }
}

fn (mut v TaskGraphView) release(token i64, reason string) {
	listener := v.listeners[token] or { return }
	v.listeners.delete(token)
	if v.listeners.len == 0 { v.mount = TaskGraphMount{} }
	if reason != '' {
		listener.end(reason) or { v.errors++ }
	}
}

pub fn (mut v TaskGraphView) detach(token i64) {
	listener := v.listeners[token] or { return }
	v.release(token, if listener.watch { 'stopped' } else { '' })
}

pub fn (mut v TaskGraphView) abort_watch(token i64) {
	listener := v.listeners[token] or { return }
	if listener.watch { v.release(token, 'aborted') }
}

pub fn (mut v TaskGraphView) close(failed bool) {
	if v.closed { return }
	v.closed = true
	for token in v.listeners.keys() {
		listener := v.listeners[token] or { continue }
		v.release(token, if listener.watch && !failed { 'ended' } else { 'failed' })
	}
}

fn (mut v TaskGraphView) publish(mount TaskGraphMount, ops []TaskGraphOp) {
	v.mount = mount
	if ops.len == 0 { return }
	frame := TaskGraphFrame{ value: mount.value, ops: ops }
	v.publishing = true
	defer { v.publishing = false }
	for token in v.listeners.keys() {
		listener := v.listeners[token] or { continue }
		listener.advance(frame) or {
			v.errors++
			v.release(token, 'listener_error')
		}
	}
}

pub fn (mut v TaskGraphView) commit(change TaskGraphCommit, registry TaskGraphRegistry) ! {
	if v.listeners.len == 0 || v.closed || change.memory { return }
	if v.publishing { return error('Nested task graph publication') }
	mount, ops := v.mount.project(change, registry, false)!
	v.publish(mount, ops)
}

pub fn (mut v TaskGraphView) refresh_blocked(registry TaskGraphRegistry) ! {
	if v.listeners.len == 0 || v.closed { return }
	if v.publishing { return error('Nested task graph publication') }
	mount, ops := v.mount.refresh(registry)
	v.publish(mount, ops)
}
