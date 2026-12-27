module durable

// A single leased, private conversation. Serialize the short admission
// and commit paths. No model, tool or hook runs under the session mutex.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2
import sync

@[noinit]
pub struct TurnSession {
	owner &TurnRunner
}

struct TurnRunner {
	store    ChordStore
	bindings TurnBindings
mut:
	gate     &sync.Mutex = sync.new_mutex()
	drained  &sync.WaitGroup = sync.new_waitgroup()
	lease    chord.WorkerLock
	driver   ?TurnSummaryDriver
	summary_busy bool
	closing  bool
	busy     bool
	released bool
	state    TurnState
}

// Revalidate the entire scope before using historical model input.
// An old result must not cross a revoked capability boundary.
fn (b TurnBindings) allowed() bool {
	if !b.host.authorize('model',b.host.model) { return false }
	for name, _ in b.tools {
		if !b.host.authorize('tool',name) { return false }
	}
	if cfg := b.host.compaction {
		if !cfg.allowed(b.host) { return false }
	}
	return b.host.after_tools == none || b.host.authorize('hook','afterTools')
}

pub fn open_turn_session(root string, name string, mode string, owner string, host TurnHost, tools []TurnTool) !TurnSession {
	return open_turn_session_with_driver(root,name,mode,owner,host,tools,none)!
}

pub fn open_turn_session_with_driver(root string, name string, mode string, owner string, host TurnHost, tools []TurnTool, driver ?TurnSummaryDriver) !TurnSession {
	if mode !in ['create','write'] { return error(turn_invalid) }
	b := turn_bind(host,tools) or { return error(turn_invalid) }
	if !b.allowed() { return error(turn_invalid) }
	valid := new_store_owner(root,name,mode,owner)!
	mut lease := chord.lock_worker(valid.root,'durable',name,'turns','local')!
	store := open_chord_store(valid.root,name,mode,owner) or {
		lease.release()
		return error(turn_invalid)
	}
	mut r := &TurnRunner{store: store, bindings: b, lease: lease, driver:driver}
	r.drained.add(1)
	session := TurnSession{r}
	r.restore(mode == 'create') or {
		session.close()
		return error(turn_invalid)
	}
	return session
}

fn (mut r TurnRunner) release_if_ready() {
	if contracts.turn_release(r.closing,r.busy || r.summary_busy,r.released) {
		r.released = true
		r.store.close()
		r.lease.release()
		r.drained.done()
	}
}

// Safe from a callback. Refuse new admissions and discard any late reply.
pub fn (s TurnSession) request_close() {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	r.closing = true
	r.release_if_ready()
}

// Wait for every outstanding callback before releasing storage. A callback
// must use request_close instead of waiting for itself.
pub fn (s TurnSession) close() {
	mut r := s.owner
	s.request_close()
	r.drained.wait()
}

fn (mut r TurnRunner) write_batch(seq i64, writes []json2.Any) ! {
	frame := encode({'expectedSequence': json2.Any(seq), 'batches': [json2.Any(writes)]})
	published := r.store.commit(frame,ignore_memory_receipt)!
	if published.refused || published.previous != seq || published.receipts != [seq + 1] {
		return error(turn_invalid)
	}
}

// Chord has already validated every row, claim and revision. Now replay
// the domain events and reject any mismatch with their derived effects.
// No effectful callback is ever replayed here.
fn (mut r TurnRunner) restore(create bool) ! {
	p := r.store.owner.projection
	declaration := [json2.Any({'type': json2.Any('conversation'), 'value': r.bindings.manifest})]
	r.state = TurnState{queue: inbox_snapshot(1,[])!}
	if create {
		r.write_batch(1,declaration)!
		return
	}
	if p.floor != 0 || p.commits.len < 2 { return error(turn_invalid) }
	for i in 1 .. p.commits.len {
		packet := p.commits[i].as_map()
		batch := store_primary(p.owner,field(packet,'writes').as_array())!
		if i == 1 {
			store_same(batch,declaration)!
		} else {
			first := batch[0] or { return error(turn_invalid) }
			event := query_object(query_object(first.as_map(),'value')!,'data')!
			draft := r.bindings.reduce(r.state,str_field(event,'op'),field(event,'value'))!
			store_same(batch,draft.writes)!
			r.state = draft.state
		}
		if r.state.seq != query_id(packet,'seq')! || r.state.next != query_id(packet,'nextId')! {
			return error(turn_invalid)
		}
	}
}

fn (mut r TurnRunner) publish(op string, raw json2.Any) ! {
	draft := r.bindings.reduce(r.state,op,raw) or { return error(turn_invalid) }
	r.write_batch(r.state.seq,draft.writes) or {
		// A failed persistence attempt must be reconciled by reopening.
		r.closing = true
		r.release_if_ready()
		return error(turn_invalid)
	}
	r.state = draft.state
}

pub fn (s TurnSession) submit(request_id string, content string, mode string) !json2.Any {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	index := r.state.admission(!r.closing && r.bindings.allowed(),request_id,content,mode)!
	if index >= 0 { return r.state.requests[index].view() }
	r.publish('submit',{'requestId': json2.Any(request_id),'content': content,'mode': mode})!
	return r.state.requests.last().view()
}

pub fn (s TurnSession) view() !json2.Any {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closing || !r.bindings.allowed() { return error(turn_invalid) }
	return r.state.view()
}

// Only the final assistant entry for a completed submission is visible.
pub fn (s TurnSession) answer(request_id string) !json2.Any {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closing || !r.bindings.allowed() { return error(turn_invalid) }
	for item in r.state.requests {
		if item.key == request_id && item.answer > 0 {
			entry := r.store.owner.projection.memory.state.entries[item.answer] or { return error(turn_invalid) }
			return tail_snapshot(entry)
		}
	}
	return error(turn_invalid)
}

fn (b TurnBindings) dispatch(s TurnState) !json2.Any {
	match s.phase() {
		1 {
			response := b.host.generate({
				'runId': json2.Any(s.run)
				'messages': tail_snapshot(s.messages)
				'tools': b.tools.keys().map(json2.Any(it))
			})!
			if response is map[string]json2.Any && 'calls' in response {
				b.preflight(b.calls(field(response,'calls'))!)!
			}
			return response
		}
		2 { return b.round(s.calls)! }
		3 {
			decide := b.host.after_tools or { return error(turn_invalid) }
			return decide({'assistant': json2.Any(s.assistant),'results': tail_snapshot(s.results)})!
		}
		4 {
			finish := b.host.finish_hook or { return error(turn_invalid) }
			return json2.Any(finish({'taskId': json2.Any(s.hook_id),'input': tail_snapshot(s.hook)})!)
		}
		else { return error(turn_invalid) }
	}
}

fn (mut r TurnRunner) begin() !TurnState {
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closing || r.busy || !r.bindings.allowed() { return error(turn_invalid) }
	r.schedule_threshold()!
	r.busy = true
	return r.state
}

fn (mut r TurnRunner) end() {
	r.gate.lock()
	defer { r.gate.unlock() }
	r.busy = false
	r.release_if_ready()
}

// Perform one durable step. Concurrent submissions may advance the
// revision while a callback is running. Reduce against the current queue.
pub fn (s TurnSession) step() !json2.Any {
	mut r := s.owner
	before := r.begin()!
	defer { r.end() }
	phase := before.phase()
	if phase == 0 { return json2.null }
	if before.summary.owner != 0 && before.summary.active() { return before.view() }
	reply := r.bindings.dispatch(before) or { return error(turn_invalid) }
	r.gate.lock()
	defer { r.gate.unlock() }
	if !contracts.turn_publish(r.closing,!r.closing && r.bindings.allowed(),before.run == r.state.run,
		r.state.phase(),phase,before.seq,r.state.seq) { return error(turn_invalid) }
	r.publish(['','model','tools','plan','finish'][phase],reply)!
	return r.state.view()
}
