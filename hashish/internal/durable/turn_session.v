module durable

// A single leased, private conversation. Serialize the short admission
// and commit paths. No model, tool or hook runs under the session mutex.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.telemetry
import json2
import os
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
	signals  TurnSignals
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
	r.start_signals()
	return session
}

fn (mut r TurnRunner) release_if_ready() {
	if contracts.turn_release(r.closing,r.busy || r.summary_busy,r.released) {
		r.released = true
		r.signals.transition(r.state,TurnState{})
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
	r.write_guarded_batch(seq,writes,fn () bool { return true })!
}

// Only the local reducer constructs these records. Keep the untrusted commit
// endpoint bounded and recheck a held grant after acquiring the SQLite writer.
fn (mut r TurnRunner) write_guarded_batch(seq i64, writes []json2.Any, guard fn () bool) ! {
	frame := encode({'expectedSequence': json2.Any(seq), 'batches': [json2.Any(writes)]})
	request := bounded_commit_request(frame, recovery_max_bytes)!
	mut owner := r.store.owner
	published := owner.write_guarded(seq, field(request,'batches').as_array(),false,true,fn [guard] () ! {
		if !guard() { return error(turn_invalid) }
	})!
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
	r.publish_observed(op,raw,TurnObservation{})!
}

fn (mut r TurnRunner) publish_observed(op string, raw json2.Any, observation TurnObservation) ! {
	r.publish_checked(op,raw,observation,fn () bool { return true })!
}

fn (mut r TurnRunner) publish_checked(op string, raw json2.Any, observation TurnObservation, guard fn () bool) ! {
	draft := r.bindings.reduce(r.state,op,raw) or {
		r.signals.rejected_step(observation,false,false)
		return error(turn_invalid)
	}
	obs := if op in ['abort','stopSummary'] {
		r.signals.invocation(r.state,op == 'stopSummary',true)
	} else { observation }
	r.write_guarded_batch(r.state.seq,draft.writes,guard) or {
		r.signals.rejected_step(obs,false,true)
		// A failed persistence attempt must be reconciled by reopening.
		r.closing = true
		r.release_if_ready()
		return error(turn_invalid)
	}
	r.signals.committed(obs,r.state,draft)
	r.state = draft.state
}

pub fn (s TurnSession) submit(request_id string, content string, mode string) !json2.Any {
	return s.submit_linked(request_id,content,mode,'')!
}

// Link an input to a prior turn root. A caller cannot supply the new
// root, choose a parent for its run or override the admission receipt.
pub fn (s TurnSession) submit_linked(request_id string, content string, mode string, caller string) !json2.Any {
	return s.admit('input',request_id,content,mode,caller)!
}

// Append a display-only note. Notes never enter model or summary input.
pub fn (s TurnSession) write_note(request_id string, text string, caller string) !json2.Any {
	return s.admit('write',request_id,text,'reject',caller)!
}

// Start a new generation from an idle transcript without inventing input.
pub fn (s TurnSession) continue_turn(request_id string, caller string) !json2.Any {
	return s.admit('continue',request_id,'','reject',caller)!
}

pub fn (s TurnSession) note(request_id string) !string {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closing || !r.bindings.allowed() || !r.bindings.host.authorize('note','read') {
		return error(turn_invalid)
	}
	for item in r.state.requests {
		if item.kind == 'write' && item.key == request_id { return item.content }
	}
	return error(turn_invalid)
}

// A private review is bound to the session in the same product store.
// Check scope before freezing the message and recheck the sender after
// waiting for the turn lock. No model callback runs under this lock.
pub fn (s TurnSession) review_target(root string, product string, session string) bool {
	store := s.owner.store.owner
	return store.root == os.abs_path(root) && store.name == session && store.label == product
}

pub fn (s TurnSession) submit_review(root string, product string, session string, request string,
	content string, guard fn () bool) ! {
	if !s.review_target(root,product,session) { return error(turn_invalid) }
	s.admit_checked('input',request,content,'followUp','',guard)!
}

fn (s TurnSession) admit(kind string, request_id string, content string, mode string, caller string) !json2.Any {
	return s.admit_checked(kind,request_id,content,mode,caller,fn () bool { return true })!
}

fn (s TurnSession) admit_checked(kind string, request_id string, content string, mode string,
	caller string, guard fn () bool) !json2.Any {
	return s.admit_payload(kind,request_id,content,mode,caller,guard,json2.null)!
}

fn (s TurnSession) admit_payload(kind string, request_id string, content string, mode string,
	caller string, guard fn () bool, drawn json2.Any) !json2.Any {
	if caller != '' && !turn_trace_id(caller) { return error(turn_invalid) }
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	allowed := !r.closing && r.bindings.allowed() && (kind != 'write' || r.bindings.host.authorize('note','write')) && guard()
	index := r.state.admission(allowed,kind,request_id,content,mode)!
	if index >= 0 {
		if r.state.requests[index].drawn != (drawn !is json2.Null) { return error(turn_invalid) }
		return r.state.requests[index].view()
	}
	parent := if caller == '' { telemetry.IngestContext{} } else {
		telemetry.ingest_extract(telemetry.root_carrier(caller))
	}
	mut steer := ''
	if r.signals.recorder != none && mode == 'steer' && r.state.run != 0 {
		for item in r.state.requests {
			if item.id == r.state.run { steer = item.trace; break }
		}
	}
	obs := r.signals.admission(kind,parent,steer)
	mut event := {'requestId': json2.Any(request_id),'content': content,'mode': mode}
	if drawn !is json2.Null { event['drawn'] = drawn }
	trace := obs.carrier()
	if trace != '' { event['trace'] = trace }
	op := if kind == 'input' { 'submit' } else { kind }
	r.publish_checked(op,event,obs,guard)!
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
			mut names := []string{}
			for name, tool in b.tools {
				if tool.visible() { names << name }
			}
			response := b.host.generate({
				'runId': json2.Any(s.run)
				'messages': tail_snapshot(s.messages)
				'tools': names.map(json2.Any(it))
			})!
			if response is map[string]json2.Any && 'calls' in response {
				calls := b.calls(field(response,'calls'))!
				if calls.any(it.name !in names) { return error(turn_invalid) }
				b.preflight(calls)!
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

fn (mut r TurnRunner) begin() !(TurnState,TurnObservation) {
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closing || r.busy || !r.bindings.allowed() { return error(turn_invalid) }
	r.schedule_threshold()!
	r.busy = true
	if r.state.phase() == 0 || (r.state.summary.owner != 0 && r.state.summary.active()) {
		return r.state,TurnObservation{}
	}
	return r.state,r.signals.invocation(r.state,false,false)
}

fn (mut r TurnRunner) end(obs TurnObservation, publishing bool) {
	r.gate.lock()
	defer { r.gate.unlock() }
	if !publishing && obs.span != none {
		r.signals.rejected_step(obs,r.closing || r.state.run != obs.id,false)
	}
	r.busy = false
	r.release_if_ready()
}

// Perform one durable step. Concurrent submissions may advance the
// revision while a callback is running. Reduce against the current queue.
pub fn (s TurnSession) step() !json2.Any {
	mut r := s.owner
	before,obs := r.begin()!
	mut publishing := false
	defer { r.end(obs,publishing) }
	phase := before.phase()
	if phase == 0 { return json2.null }
	if before.summary.owner != 0 && before.summary.active() { return before.view() }
	reply := r.bindings.dispatch(before) or { return error(turn_invalid) }
	r.gate.lock()
	defer { r.gate.unlock() }
	if !contracts.turn_publish(r.closing,!r.closing && r.bindings.allowed(),before.run == r.state.run,
		r.state.phase(),phase,before.seq,r.state.seq) { return error(turn_invalid) }
	publishing = true
	r.publish_observed(['','model','tools','plan','finish'][phase],reply,obs)!
	return r.state.view()
}
