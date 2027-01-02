module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import json2
import sync

const sub_store = 'durable:subagents:v1'

@[noinit]
pub struct Subagents {
	owner &SubRunner
}

struct SubRunner {
	root    string
	name    string
	binding SubBinding
mut:
	lease    chord.WorkerLock
	gate     &sync.Mutex     = sync.new_mutex()
	drained  &sync.WaitGroup = sync.new_waitgroup()
	busy     map[int]bool
	closing  bool
	released bool
	state    SubState
}

pub fn open_subagents(root string, name string, mode string, owner string, host SubagentHost,
	tools []SubagentTool) !Subagents {
	if mode !in ['create', 'write'] { return error(sub_unavailable) }
	store := new_store_owner(root, name, mode, owner) or { return error(sub_unavailable) }
	b := sub_binding(host, tools, name, owner)!
	lease := chord.lock_worker(store.root, 'durable', name, 'subagents', 'local') or { return error(sub_unavailable) }
	mut r := &SubRunner{ root: store.root, name: name, lease: lease, binding: b }
	r.drained.add(1)
	r.restore(mode) or {
		r.lease.release()
		return error(sub_unavailable)
	}
	return Subagents{r}
}

fn (mut r SubRunner) restore(mode string) ! {
	r.load_history(mode)!
	if mode == 'create' {
		r.publish(SubEvent{ op: 'open', text: r.binding.manifest })!
	} else if r.state.rev < 1 || !r.active() {
		return error(sub_unavailable)
	}
}

fn (mut r SubRunner) load_history(mode string) ! {
	mut view := chord.read_view(r.root)!
	defer { view.close() }
	for {
		page := view.watch(sub_store, r.name, r.state.rev, 100)!
		if page.len == 0 { break }
		if mode == 'create' { return error(sub_unavailable) }
		for row in page {
			if row.put.len != 1 || row.remove.len != 0 || model.field(row.put, 'event') !is string {
				return error(sub_unavailable)
			}
			payload := model.str_field(row.put, 'event')
			event := json2.decode[SubEvent](payload)!
			saved := view.lookup(sub_store, r.name, row.revision.str(), model.sha(payload))!
			if !contracts.sub_replay(r.state.rev, row.revision, saved.duplicate && saved.revision == row.revision,
				event.op == 'open', payload == json2.encode(event)) {
				return error(sub_unavailable)
			}
			next, _ := r.state.reduce(r.binding, event)!
			r.state = next
		}
	}
}

fn (r &SubRunner) active() bool {
	return !r.closing && r.binding.allowed(SubagentAddress{}, 'session', r.name)
}

fn (r &SubRunner) access(state SubState, id int, action string, target string) bool {
	if !r.active() || !state.check(r.binding, id) { return false }
	if id == 0 { return r.binding.allowed(SubagentAddress{}, action, target) }
	child := state.get(id) or { return false }
	return r.binding.allowed(child.scope.address, action, target)
}

fn (r &SubRunner) approve(s SubState, id int, event SubEvent) bool {
	if event.op == 'open' { return r.active() }
	action := if event.op in ['model', 'tools', 'failure'] { 'step' } else { event.op }
	if event.op == 'stop' {
		if !r.active() || !s.check(r.binding, id) { return false }
		child := s.get(id) or { return false }
		grant := r.binding.host.grant(child.scope.address, 'stop', event.name)
		by_user := event.person && r.access(s, id, 'person', 'stop')
		if !contracts.sub_stop_allowed(event.person, r.binding.fresh(grant, false), by_user,
			grant.use && grant.enabled) {
			return false
		}
	} else if event.person || !r.access(s, id, action, event.name) {
		return false
	}
	if event.sender != 0 && !r.access(s, event.sender, 'send', event.id.str()) { return false }
	if event.op == 'send' && event.id > 0 {
		old := r.state.get(event.id) or { return false }
		if old.archived && !r.binding.allowed(old.scope.address, 'archive', 'restore') {
			return false
		}
	}
	if event.op in ['ack', 'relay'] {
		idx := s.reports.map(it.key).index(event.text)
		if idx < 0 || !r.ready(s.reports[idx]) { return false }
	}
	if event.archive && !r.access(s, id, 'archive', 'archive') { return false }
	if event.op == 'update' && !r.access(r.state, id, 'update', '') { return false }
	if event.op == 'tools' && event.observed.len > 0 {
		for source in event.observed {
			if !r.access(s, source, 'answer', id.str()) { return false }
		}
	}
	return true
}

// Serialize admission, the conditional write and publication. Chord
// rechecks the grants inside the writer transaction, after contention.
fn (mut r SubRunner) publish(e SubEvent) !int {
	if !r.active() { return error(sub_unavailable) }
	payload := json2.encode(e)
	if payload.len > 65536 { return error(sub_unavailable) }
	if e.request != '' {
		old := r.state.receipts[e.request] or { SubReceipt{} }
		decision := contracts.sub_admit(e.request in r.state.receipts, old.fingerprint == e.request_digest(),
			r.state.rev < 4096, r.active())
		if decision == 0 { return error(sub_unavailable) }
		if decision == 1 {
			if !r.approve(r.state, old.id, e) { return error(sub_unavailable) }
			return old.id
		}
	}
	next, id := r.state.reduce(r.binding, e) or { return error(sub_unavailable) }
	if !r.approve(next, id, e) { return error(sub_unavailable) }
	owner := r
	saved := chord.commit_checked(r.root, sub_store, r.name, r.state.rev, next.rev.str(),
		model.sha(payload), {
			'event': json2.Any(payload)
		}, [], fn [owner, next, id, e] () ! {
			if !owner.approve(next, id, e) { return error(sub_unavailable) }
		}) or {
		r.closing = true
		r.release()
		return error(sub_unavailable)
	}
	if saved.duplicate || saved.revision != next.rev {
		r.closing = true
		r.release()
		return error(sub_unavailable)
	}
	r.state = next
	return id
}

fn (mut r SubRunner) release() {
	if r.closing && !r.released && r.busy.len == 0 {
		r.released = true
		r.lease.release()
		r.drained.done()
	}
}

pub fn (s Subagents) request_close() {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	r.closing = true
	r.release()
}

pub fn (s Subagents) close() {
	s.request_close()
	s.owner.drained.wait()
}
