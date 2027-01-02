module durable

// One private code run per Chord store. A writer owns its OS-backed
// address across all callbacks. Opening never starts or resumes a tool.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, str_field }
import json2
import sync
import time

@[noinit]
pub struct CodeSession {
	runner &CodeRunner
}

struct CodeRunner {
	store    ChordStore
	registry CodeRegistry
	gate     &sync.Mutex = sync.new_mutex()
mut:
	lease  chord.WorkerLock
	busy   bool
	closed bool
	state  CodeState
	fresh  bool
}

pub fn open_code_session(root string, name string, mode string, owner string, host CodeHost,
	tools []CodeTool) !CodeSession {
	if mode !in ['create', 'write'] || !host.authorize('session', 'codemode') {
		return error(code_invalid)
	}
	valid := new_store_owner(root, name, mode, owner) or { return error(code_invalid) }
	registry := code_registry(host, tools, name, owner)!
	mut lease := chord.lock_worker(valid.root, 'durable', name, 'codemode', 'local') or { return error(code_invalid) }
	store := open_chord_store(valid.root, name, mode, owner) or {
		lease.release()
		return error(code_invalid)
	}
	mut runner := &CodeRunner{ store: store, registry: registry, lease: lease }
	runner.restore_code(mode == 'create') or {
		runner.release()
		return error(code_invalid)
	}
	if !runner.allowed(runner.state.program) {
		runner.release()
		return error(code_invalid)
	}
	return CodeSession{runner}
}

fn (mut r CodeRunner) restore_code(create bool) ! {
	declaration := [json2.Any({
		'type':  json2.Any('conversation')
		'value': r.registry.manifest
	})]
	if create {
		r.commit_code(r.state, declaration)!
		return
	}
	p := r.store.owner.projection
	if p.floor != 0 || p.commits.len !in 2 .. 81 { return error(code_invalid) }
	for i in 1 .. p.commits.len {
		packet := p.commits[i].as_map()
		batch := store_primary(p.owner, field(packet, 'writes').as_array())!
		if batch.len != 1 { return error(code_invalid) }
		if i == 1 {
			store_same(batch, declaration)!
		} else {
			event := query_object(query_object(batch[0].as_map(), 'value')!, 'data')!
			at := query_id(event, 'at')!
			if i == 2 {
				next, writes := r.registry.start_code(r.state, at, field(event, 'input'))!
				store_same(batch, writes)!
				r.state = next
			} else {
				next, writes := r.registry.reduce_code(r.state, at, str_field(event, 'op'),
					str_field(event, 'key'), field(event, 'value'))!
				store_same(batch, writes)!
				r.state = next
			}
		}
		if query_id(packet, 'seq')! != r.state.seq || query_id(packet, 'nextId')! != r.state.seq {
			return error(code_invalid)
		}
	}
}

fn (mut r CodeRunner) commit_code(next CodeState, writes []json2.Any) ! {
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closed { return error(code_invalid) }
	frame := encode({
		'expectedSequence': json2.Any(next.seq - 1)
		'batches':          [json2.Any(writes)]
	})
	done := r.store.commit(frame, ignore_memory_receipt) or {
		r.closed = true
		return error(code_invalid)
	}
	if done.refused || done.previous != next.seq - 1 || done.receipts != [next.seq] {
		r.closed = true
		return error(code_invalid)
	}
	r.state = next
}

fn (mut r CodeRunner) release() {
	r.store.close()
	r.lease.release()
}

// Safe on copied handles and inside an authorization or tool callback.
// The outstanding operation suppresses its response and releases last.
pub fn (session CodeSession) close() {
	mut r := session.runner
	r.gate.lock()
	release := !r.closed && !r.busy
	r.closed = true
	r.gate.unlock()
	if release { r.release() }
}

fn (r &CodeRunner) open() bool {
	r.gate.lock()
	defer { r.gate.unlock() }
	return !r.closed
}

fn (r &CodeRunner) allowed(p CodeProgram) bool {
	if !r.open() || !r.registry.allowed(p) { return false }
	if r.state.resolution != '' {
		connection := r.registry.tools[0].connection or { return false }
		state, binding := connection.inspect()
		if state != 2 || binding != r.state.resolution { return false }
	}
	return r.open()
}

fn (mut r CodeRunner) enter() ! {
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closed || r.busy { return error(code_invalid) }
	r.busy = true
}

fn (mut r CodeRunner) leave() bool {
	r.gate.lock()
	r.busy = false
	closed := r.closed
	r.gate.unlock()
	if closed { r.release() }
	return !closed
}

fn (mut r CodeRunner) record(op string, value json2.Any) ! {
	if !r.allowed(r.state.program) { return error(code_invalid) }
	at := time.now().unix_milli()
	action := if r.state.elapsed(at)! {
		'expire'
	} else if op == 'connect' && contracts.mcp_wait(2, at, r.state.wake) != 3 {
		'missing'
	} else {
		op
	}
	next, writes := r.registry.reduce_code(r.state, at, action, r.state.key(), value)!
	r.commit_code(next, writes)!
	r.fresh = action == 'intent'
}

fn (mut r CodeRunner) start(request string, name string, args json2.Any) ! {
	p := r.registry.compile(request, name, args)!
	if !r.allowed(p) { return error(code_invalid) }
	if r.state.phase != 0 {
		store_same(r.state.program.input, p.input)!
		return
	}
	next, writes := r.registry.start_code(r.state, time.now().unix_milli(), p.input)!
	r.commit_code(next, writes)!
}

fn (mut r CodeRunner) advance_code() ! {
	s := r.state
	if !s.active() { return }
	if !r.allowed(s.program) { return error(code_invalid) }
	t := r.registry.tools[s.program.tools[s.values.len]]
	action := contracts.code_action(s.phase, t.gated, r.fresh, s.saved_safe, t.replay_safe,
		s.elapsed(time.now().unix_milli())!)
	if action == 0 { return }
	if action == 5 { return r.record('expire', json2.null) }
	if action == 4 { return r.record('interrupted', json2.null) }
	// Sleep before accepting the arguments or writing any execution
	// intent. Repeated polls and restarts never renew a pending wait.
	if connection := t.connection {
		if s.phase == 1 && s.resolution == '' {
			state, binding := connection.inspect()
			match contracts.mcp_wait(state, time.now().unix_milli(), s.wake) {
				1 { return r.record('sleep', json2.null) }
				2 { return }
				3 { return r.record('connect', binding) }
				else { return r.record('missing', json2.null) }
			}
		}
	}
	args := s.args() or { return r.record('invalid', json2.null) }
	if !t.accept(tail_snapshot(args)) { return r.record('invalid', json2.null) }
	if action == 1 { return r.record('park', json2.null) }
	if action == 2 { return r.record('intent', t.replay_safe) }
	if action != 3 || !r.allowed(s.program) { return error(code_invalid) }
	if s.elapsed(time.now().unix_milli())! { return r.record('expire', json2.null) }
	// Only this process can consume its freshly committed intent. Once
	// dispatch starts even a withheld response cannot restore that right.
	r.fresh = false
	id := digest(json2.Any({
		'run': json2.Any(s.program.binding)
		'key': s.key()
	}))
	// A private connecting adapter requires the pinned listing digest
	// at dispatch. External tools always receive their usual intent ID.
	key := if t.connection != none { s.resolution } else { id }
	result := t.execute(key, tail_snapshot(args)) or { return r.record('failed', json2.null) }
	allowed := r.allowed(s.program)
	expired := s.elapsed(time.now().unix_milli())!
	if !contracts.code_publish(true, allowed, r.open(), expired) {
		if allowed && expired { return r.record('expire', json2.null) }
		return error(code_invalid)
	}
	if !task_value(result) { return r.record('failed', json2.null) }
	r.record('result', result)!
}

fn (mut r CodeRunner) operate(op string, request string, name string, args json2.Any) ! {
	if !r.allowed(r.state.program) { return error(code_invalid) }
	match op {
		'start' { r.start(request, name, args)! }
		'step' { r.advance_code()! }
		'run' {
			for r.state.active() {
				before := r.state.seq
				r.advance_code()!
				if r.state.seq == before { break }
			}
		}
		'answer' {
			s := r.state
			if !s.active() || request != s.program.request || name != s.key() {
				return error(code_invalid)
			}
			t := r.registry.tools[s.program.tools[s.values.len]]
			grant := r.registry.host.authorize('answer', t.name)
			if !contracts.code_answer(s.phase, name == s.key(), grant, s.elapsed(time.now().unix_milli())!) {
				return error(code_invalid)
			}
			r.record('answer', args)!
		}
		'abort' {
			if !r.state.active() || request != r.state.program.request
				|| !r.registry.host.authorize('abort', r.state.program.name) {
				return error(code_invalid)
			}
			r.record('abort', json2.null)!
		}
		'status' {}
		else { return error(code_invalid) }
	}
}

fn (session CodeSession) apply_code(op string, request string, name string, args json2.Any) !json2.Any {
	mut r := session.runner
	r.enter()!
	r.operate(op, request, name, args) or {
		message := if op == 'start' && r.open() && task_label(name) {
			r.registry.direct_error(name)
		} else {
			code_invalid
		}
		if !r.leave() { return error(code_invalid) }
		return error(message)
	}
	if !r.allowed(r.state.program) {
		r.leave()
		return error(code_invalid)
	}
	view := r.state.view(r.registry)
	if !r.leave() { return error(code_invalid) }
	return view
}

// This is the only model ingress. The tool name determines the route.
// The model cannot set a nested caller flag or send a gate response here.
pub fn (session CodeSession) submit(request string, name string, args json2.Any) !json2.Any {
	return session.apply_code('start', request, name, args)!
}

pub fn (session CodeSession) status() !json2.Any {
	return session.apply_code('status', '', '', json2.null)!
}

pub fn (session CodeSession) step() !json2.Any {
	return session.apply_code('step', '', '', json2.null)!
}

pub fn (session CodeSession) run() !json2.Any {
	return session.apply_code('run', '', '', json2.null)!
}

// Separate trusted ingress. The host authenticates the approver and
// binds the response to the exact request, room and pending call.
pub fn (session CodeSession) answer(request string, key string, approved bool) !json2.Any {
	return session.apply_code('answer', request, key, approved)!
}

pub fn (session CodeSession) abort(request string) !json2.Any {
	return session.apply_code('abort', request, '', json2.null)!
}
