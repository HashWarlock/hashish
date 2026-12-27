module durable

// Single private scheduler on top of Durable StoreStorage. Cross-process
// ownership uses the same OS-backed lease as a registered Vroom worker.
// Copied handles serialize admission. User callbacks run outside the mutex.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2
import sync

@[noinit]
pub struct TaskSession {
	owner &TaskRunner
}

struct TaskAddress {
	request string
	index   int
}

struct TaskRunner {
	store    ChordStore
	tools    map[string]TaskBinding
	writable bool
mut:
	gate    &sync.Mutex = sync.new_mutex()
	lease   ?chord.WorkerLock
	closed  bool
	busy    bool
	failed  bool
	total   int
	groups  map[string]TaskGroup
	routes  map[string]TaskAddress
	view    TaskGraphView
}

pub fn open_task_session(root string, name string, mode string, owner string, tools []TaskTool) !TaskSession {
	if mode !in ['create','write','read'] { return error(task_invalid) }
	bindings := task_tools(tools)!
	valid := new_store_owner(root, name, mode, owner)!
	mut lease := ?chord.WorkerLock(none)
	if mode != 'read' { lease = chord.lock_worker(valid.root, 'durable', name, 'tasks', 'local')! }
	store := open_chord_store(root, name, mode, owner) or {
		if mut held := lease { held.release() }
		return error(task_invalid)
	}
	mut runner := &TaskRunner{store: store, writable: mode != 'read', tools: bindings, lease: lease}
	runner.recover() or {
		runner.shutdown()
		return error(task_invalid)
	}
	return TaskSession{runner}
}

fn (mut r TaskRunner) enter() ! {
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closed || r.busy { return error(task_invalid) }
	r.busy = true
}

fn (mut r TaskRunner) shutdown() {
	r.store.close()
	if mut held := r.lease { held.release() }
	r.view.close(r.failed)
}

fn (mut r TaskRunner) leave() {
	r.gate.lock()
	r.busy = false
	if r.failed { r.closed = true }
	release := r.closed
	r.gate.unlock()
	if release { r.shutdown() }
}

pub fn (session TaskSession) close() {
	mut r := session.owner
	r.gate.lock()
	release := !r.closed && !r.busy
	r.closed = true
	r.gate.unlock()
	if release { r.shutdown() }
}

pub fn (session TaskSession) is_closed() bool {
	mut r := session.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	return r.closed
}

fn (r &TaskRunner) seq() i64 {
	return r.store.owner.projection.memory.state.seq
}

fn task_write(value json2.Any) json2.Any {
	return {'type': json2.Any('task'), 'value': value}
}

// Commit a whole plan, a delivered memo, or one continuation with its
// parent checkpoint. No pending write is ever installed in the graph.
fn (mut r TaskRunner) publish(group TaskGroup, indices []int, parent bool) ! {
	group.check()!
	head := r.seq()
	mut writes := []json2.Any{}
	if head == 1 { writes << json2.Any({'type': json2.Any('conversation'), 'value': task_root()}) }
	if parent { writes << task_write(group.row()) }
	for i in indices { writes << task_write(group.calls[i].row(group.id)) }
	frame := encode({'expectedSequence': json2.Any(head), 'batches': [json2.Any(writes)]})
	published := r.store.commit(frame, ignore_memory_receipt) or {
		r.failed = true
		return error(task_invalid)
	}
	if published.refused || published.receipts.len != 1 { return error(task_invalid) }
	visible := parent || indices.any(group.calls[it].ended)
	r.install(group)
	if contracts.task_notify(head, published.sequence(), visible, published.receipts.len == 1) {
		r.view.commit(TaskGraphCommit{tasks: group.graph()}, r.registry()) or {
			r.failed = true
			return error(task_invalid)
		}
	}
}

fn (mut r TaskRunner) start(request map[string]json2.Any) !json2.Any {
	query_keys(request, ['op','requestId','policy','calls'])!
	key := str_field(request, 'requestId')
	policy := str_field(request, 'policy')
	raw := field(request, 'calls')
	if raw !is []json2.Any { return error(task_invalid) }
	items := raw.as_array()
	if group := r.groups[key] {
		if policy != group.policy { return error(task_invalid) }
		store_same(raw, group.calls.map(it.definition()))!
		return group.summary()
	}
	parent := r.store.owner.projection.next
	if !contracts.task_capacity(r.total, items.len, parent) { return error(task_invalid) }
	mut calls := []TaskSlot{}
	mut indices := []int{}
	for i, item in items {
		calls << task_slot(parent + 1 + i, item, r.tools)!
		indices << i
	}
	group := TaskGroup{id: parent, request: key, policy: policy, calls: calls}
	r.unique(group)!
	r.publish(group, indices, true)!
	return group.summary()
}

fn (mut r TaskRunner) event(request map[string]json2.Any) !json2.Any {
	if !r.writable { return error(task_invalid) }
	route := str_field(request, 'match')
	if !task_label(route) || 'payload' !in request { return error(task_invalid) }
	address := r.routes[route] or { return json2.Any('not_found') }
	g := r.groups[address.request]!
	slot := g.calls[address.index]
	payload := field(request, 'payload')
	if !task_value(payload) { return error(task_invalid) }
	tool := slot.binding.tool
	delivery := deliver_signal(SignalTarget{state: slot.listing(), memos: slot.memos},
		slot.binding.token, tool.key, payload, 0)!
	decision := contracts.task_route(slot.route == route, slot.ended, delivery.result != 'invalid',
		slot.memos.len != 0, r.writable)
	if decision != 4 { return json2.Any(['not_found','closed','invalid','duplicate'][decision]) }
	if !delivery.changed || delivery.result != 'delivered' { return error(task_invalid) }
	mut calls := g.calls.clone()
	calls[address.index] = TaskSlot{...slot, memos: delivery.memos}
	r.publish(TaskGroup{...g, calls: calls}, [address.index], false)!
	return json2.Any('delivered')
}

// Separate ingress for a trusted host after authenticating the sender.
// No caller-controlled operation, task ID, token, path or executable.
pub fn (session TaskSession) ingest(text string) !json2.Any {
	mut r := session.owner
	r.enter()!
	defer { r.leave() }
	request, _, _ := parse_memory_frame(text)!
	query_keys(request, ['match','payload'])!
	return r.event(request)!
}

fn (slot TaskSlot) resume() !TaskSlot {
	tool := slot.binding.tool
	wake := sleep_wake(slot.listing(), slot.memos, 0)!
	memo := signal_memo(slot.memos, signal_memo_name(tool.signal, tool.key))!
	if !contracts.task_continue(slot.ended, int(wake.reason == 'signal'),
		wake.signal == tool.signal && wake.key == tool.key, memo.consumed) { return error(task_invalid) }
	value := read_signal(slot.memos, slot.binding.token, tool.key)!
	if value.kind != 'value' { return error(task_invalid) }
	result := tool.finish(tail_snapshot(slot.input), value.value) or { return error(task_invalid) }
	if !task_value(result) { return error(task_invalid) }
	// Terminal rows no longer carry memos. The result and the parent's
	// completed set become visible in the very same publication.
	return TaskSlot{...slot, ended: true, result: tail_snapshot(result), memos: map[string]json2.Any{}}
}

// A single step takes every ready child of one group in declaration
// order. Other groups are untouched, even when they have messages ready.
fn (mut r TaskRunner) step(g TaskGroup) !json2.Any {
	mut calls := g.calls.clone()
	mut indices := []int{}
	mut ended := []i64{}
	for i, slot in g.calls {
		if slot.ended && slot.id !in g.done { ended << slot.id }
		if slot.ended || !sleep_due(slot.listing(), slot.memos, 0)! { continue }
		calls[i] = slot.resume()!
		indices << i
		ended << slot.id
	}
	if indices.len == 0 { return json2.null }
	decision := contracts.task_join(g.policy == 'any', g.waiting().len, ended.len)
	if decision < 0 { return error(task_invalid) }
	mut done := g.done.clone()
	mut wake := json2.Any(json2.null)
	if decision > 0 {
		done << ended
		wake = {'reason': json2.Any('tasks'), 'ended': ended.map(json2.Any(it))}
	}
	group := TaskGroup{...g, calls: calls, done: done}
	r.publish(group, indices, decision > 0)!
	return {'wake': wake, 'task': group.summary()}
}

pub fn (session TaskSession) exchange(text string) !json2.Any {
	mut r := session.owner
	r.enter()!
	defer { r.leave() }
	request, _, _ := parse_memory_frame(text)!
	op := str_field(request, 'op')
	if !r.writable && op !in ['get','graph'] { return error(task_invalid) }
	match op {
		'start' { return r.start(request)! }
		'event' {
			query_keys(request, ['op','match','payload'])!
			return r.event(request)!
		}
		'step','get' {
			query_keys(request, ['op','requestId'])!
			group := r.groups[str_field(request, 'requestId')] or { return error(task_invalid) }
			if op == 'step' { return r.step(group)! }
			return group.summary()
		}
		'graph' {
			query_keys(request, ['op'])!
			return r.snapshot()!
		}
		else { return error(task_invalid) }
	}
}
