module roommentions

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { encode, field, sha }
import json2
import os
import sync
import time

fn never() bool { return false }

@[params]
pub struct Options {
pub:
	timeout_ms int        = 10000
	cancelled  fn () bool = never
}

pub struct Delivery {
pub:
	duplicate  bool
	id         i64
	entry      json2.Any = json2.null
	expansions int
	cuts       int
}

struct State {
mut:
	gate     &sync.Mutex = sync.new_mutex()
	host     Host
	busy     bool
	loading  bool
	closed   bool
	stop     chan bool
	finished chan bool
}

@[noinit]
pub struct Worker {
	scope Scope
	store durable.SqliteStore
	state &State
	slots chan bool = chan bool{cap: 20}
}

// Use a private durable stream per actor, product, session and
// conversation. The root is chosen by the host, never by a message.
pub fn open(root string, scope Scope, host Host) !Worker {
	if !scope.valid() { return error(invalid) }
	host.grant(scope)!
	identity := encode(model.strings_any([scope.principal, scope.product, scope.room, scope.session,
		scope.conversation.str()]))
	name := 'mentions-' + sha(identity)[7..] + '.sqlite'
	mode := if os.exists(os.join_path(root, name)) { 'write' } else { 'create' }
	store := durable.open_pi_sqlite(root, name, mode, '')!
	return Worker{ scope: scope, store: store, state: &State{ host: host } }
}

struct Call {
	host    Host
	control Control
}

fn (w Worker) begin(options Options) !Call {
	if options.timeout_ms !in 0 .. 10001 { return error(invalid) }
	mut state := w.state
	state.gate.lock()
	defer { state.gate.unlock() }
	if state.closed || state.loading || state.busy { return error(released) }
	state.busy = true
	state.stop = chan bool{cap: 1}
	state.finished = chan bool{cap: 1}
	return Call{state.host, Control{
		timer:      time.new_stopwatch()
		timeout_ms: options.timeout_ms
		stop:       state.stop
		done:       chan bool{cap: 1}
		cancelled:  options.cancelled
	}}
}

fn (w Worker) finish(c Control) {
	c.done <- true
	mut state := w.state
	state.gate.lock()
	defer { state.gate.unlock() }
	state.busy = false
	state.finished <- true
}

fn (w Worker) close_gate() {
	mut state := w.state
	state.gate.lock()
	defer { state.gate.unlock() }
	state.closed = true
	if state.busy && state.stop.len == 0 { state.stop <- true }
}

pub fn (w Worker) close() {
	w.close_gate()
	w.store.close()
}

// A replacement cannot race a commit. Give the original worker a
// grace interval, then signal cancellation and wait for its call to
// release. A blocked external reader retains a slot until it returns.
pub fn (w Worker) reload(next Host, grace_ms int) ! {
	if grace_ms !in 0 .. 10001 { return error(invalid) }
	mut state := w.state
	state.gate.lock()
	if state.closed || state.loading {
		state.gate.unlock()
		return error(released)
	}
	state.loading = true
	busy := state.busy
	finished := state.finished
	state.gate.unlock()
	if busy {
		select {
			_ := <-finished {
			}
			grace_ms * time.millisecond {
				state.gate.lock()
				if state.busy && state.stop.len == 0 { state.stop <- true }
				state.gate.unlock()
				_ := <-finished
			}
		}
	}
	state.gate.lock()
	defer { state.gate.unlock() }
	state.loading = false
	if state.closed { return error(released) }
	state.host = next
}

fn (c Control) released() bool {
	return c.stop.len > 0 || c.cancelled()
}

pub fn (w Worker) check(items []json2.Any) ![]string {
	call := w.begin(Options{})!
	defer { w.finish(call.control) }
	g := call.host.grant(w.scope)!
	if items.len > 100 { return error(invalid) }
	mut statuses := []string{}
	for item in items {
		statuses << 'unavailable'
		if item !is map[string]json2.Any || item.as_map().len != 2 { continue }
		r := request(w.scope, item.as_map()) or { continue }
		sub := call.host.lookup(r) or { continue }
		if sub.readable { statuses[statuses.len - 1] = 'readable' }
	}
	call.host.verify(w.scope, g, call.control.released(), w.store.is_closed())!
	return statuses
}

fn (w Worker) duplicate(key string) !bool {
	found := w.store.query({
		'op':             json2.Any('submissionByRequest')
		'conversationId': 1
		'requestId':      key
	})!
	return found !is json2.Null
}

pub fn (w Worker) submit(request_id string, parts []json2.Any, options Options) !Delivery {
	if !word(request_id, 256) { return error(invalid) }
	call := w.begin(options)!
	c := call.control
	defer { w.finish(c) }
	g := call.host.grant(w.scope)!
	if c.released() { return error(released) }
	key := sha(encode(model.strings_any([g.person, request_id])))
	// Submissions in this stream are append-only. A previously observed
	// request never needs a disk scan or a second expansion. On a miss,
	// refresh before opening a file so other writers are visible too.
	if w.duplicate(key)! { return Delivery{ duplicate: true } }
	seq := w.store.refresh()!
	if w.duplicate(key)! { return Delivery{ duplicate: true } }
	typed := call.host.said(w.scope, parts)!
	said := w.rewrite(call, typed)!
	answers := w.read_all(call, said)!
	draft := said.draft(g, answers)!
	if c.released() { return error(released) }
	said.recheck(call.host)!
	call.host.verify(w.scope, g, c.released(), w.store.is_closed())!
	result := w.commit(key, seq, draft, c)!
	if !result.duplicate {
		call.host.emit('expansions', draft.expansions)
		call.host.emit('cut', draft.cuts)
	}
	return result
}

fn (w Worker) commit(key string, seq i64, draft Draft, c Control) !Delivery {
	cancelled := c.cancelled()
	mut state := w.state
	state.gate.lock()
	defer { state.gate.unlock() }
	if state.closed || c.stop.len > 0 || cancelled { return error(released) }
	duplicate := w.duplicate(key)!
	if !contracts.mention_commit(state.busy, duplicate, c.stop.len > 0 || cancelled,
		field(w.store.status()!.as_map(), 'lastSequence').i64() == seq) {
		if duplicate { return Delivery{ duplicate: true } }
		return error('conflict')
	}
	section := $embed_file('@VMODROOT/hashish/internal/roommentions/section.txt').to_string()
	id := w.store.append_input(seq, key, section, draft.entry) or {
		// Another process can win after the expansion. Only its durable
		// request receipt can convert a failed write to a duplicate.
		w.store.refresh()!
		if w.duplicate(key)! { return Delivery{ duplicate: true } }
		return error('conflict')
	}
	return Delivery{false, id, draft.entry, draft.expansions, draft.cuts}
}
