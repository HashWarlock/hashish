module durable

// The host binds a private root and a logical object before constructing
// handles. Document names and keys never become paths or SQL identifiers.
import encoding.utf8
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, sha, str_field }
import json2
import os
import sync
import time

const doc_scope = 'vroom:documents:v1'
const doc_released = 'Vroom document released'
const doc_cut = 'Vroom transaction discarded'

@[noinit]
pub struct DocumentSet {
	owner &DocHost
}

@[noinit]
pub struct DocumentAttempt {
	owner &DocHost
	token &DocToken
}

@[noinit]
pub struct DocumentHandle {
	attempt DocumentAttempt
	pin     &DocPin
	id      string
}

struct DocToken {
mut:
	sealed bool
}

struct DocPin {
mut:
	released bool
}

struct DocResident {
	name string
	key  string
mut:
	pins int
	idle i64 = -1
	// An empty string marks absence. JSON object text is never empty.
	value string
}

struct DocHost {
	root       string
	object_id  string
	defs       map[string]DocDefinition
	clock      fn () i64     = doc_clock
	probe      fn (string) ! = doc_noop
	auto_sweep bool
	stop       chan bool = chan bool{cap: 1}
mut:
	gate        &sync.Mutex
	changed     &sync.Cond
	turn        u64
	next        u64
	sealed      bool
	ended       bool
	revision    int
	active      ?&DocWrite
	residents   map[string]&DocResident
	timer       bool
	pending     int
	commits     i64
	documents   i64
	discarded   i64
	duration_ns i64
}

fn doc_clock() i64 { return time.now().unix_milli() }

fn doc_noop(_ string) ! {}

pub fn open_document_set(root string, object_id string, declarations string) !DocumentSet {
	return new_document_set(root, object_id, declarations, doc_clock, doc_noop, true)
}

fn new_document_set(root string, object_id string, declarations string,
	clock fn () i64, probe fn (string) !, auto_sweep bool) !DocumentSet {
	if root == '' || root.contains('\x00') { return error(doc_invalid) }
	base := os.abs_path(root)
	if !os.is_dir(base) || os.is_link(base) { return error(doc_invalid) }
	$if !windows {
		if os.lstat(base)!.mode & 0o077 != 0 { return error(doc_invalid) }
	}
	defs := doc_definitions(declarations)!
	head := chord.select_docs(base, doc_scope, object_id, ['definitions'])!
	if head.revision > 0 { doc_check_manifest(defs, field(head.docs, 'definitions'))! }
	gate := sync.new_mutex()
	return DocumentSet{
		owner: &DocHost{
			root:       base
			object_id:  object_id
			defs:       defs
			revision:   head.revision
			gate:       gate
			changed:    sync.new_cond(gate)
			clock:      clock
			probe:      probe
			auto_sweep: auto_sweep
		}
	}
}

// All line operations hold gate on entry and return. The ticket order
// covers transactions, cold loads and eviction, including cancelled jobs.
fn (mut o DocHost) acquire(token &DocToken) ! {
	if o.sealed || token.sealed { return error(doc_released) }
	ticket := o.next
	o.next++
	for ticket != o.turn { o.changed.wait() }
	if o.sealed || token.sealed {
		o.advance()
		return error(doc_released)
	}
}

fn (mut o DocHost) advance() {
	o.turn++
	o.changed.broadcast()
}

pub fn (s DocumentSet) attempt() !DocumentAttempt {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.sealed { return error(doc_released) }
	return DocumentAttempt{s.owner, &DocToken{}}
}

pub fn (a DocumentAttempt) seal() {
	mut o := a.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	mut token := a.token
	token.sealed = true
	if active := o.active { o.cut(active.token == a.token) }
}

fn (mut o DocHost) seal() {
	o.sealed = true
	o.cut(true)
}

pub fn (s DocumentSet) seal() {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	o.seal()
}

// Stop admission first, then drain the one admitted step. No storage
// lock, callback or external call is awaited with gate held.
pub fn (s DocumentSet) close() {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	o.seal()
	for o.turn != o.next || o.pending != 0 { o.changed.wait() }
	if o.ended { return }
	o.ended = true
	if o.timer { o.stop <- true }
	o.residents.clear()
}

fn doc_address(name string, key string) string {
	return sha(encode([json2.Any(name), json2.Any(key)]))
}

fn (o &DocHost) load(def DocDefinition, name string, key string, id string, revision int) !string {
	if def.persist && revision > 0 {
		o.probe('load')!
		snapshot := chord.select_at(o.root, doc_scope, o.object_id, revision, [id])!
		if item := snapshot.docs[id] {
			if item !is map[string]json2.Any || item.as_map().len != 3 || str_field(item, 'name') != name
				|| field(item, 'key') !is string || str_field(item, 'key') != key {
				return error(doc_invalid)
			}
			return def.checked(field(item, 'value'))!
		}
	}
	return ''
}

pub fn (a DocumentAttempt) open(name string, key string) !DocumentHandle {
	mut o := a.owner
	def := o.defs[name] or { return error(doc_invalid) }
	if (!def.keyed && key != '') || key.len > 1024 || !utf8.validate_str(key)
		|| key.contains('\x00') {
		return error(doc_invalid)
	}
	id := doc_address(name, key)
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.sealed || a.token.sealed { return error(doc_released) }
	if id !in o.residents {
		o.acquire(a.token)!
		defer { o.advance() }
		if id !in o.residents {
			revision := o.revision
			o.gate.unlock()
			value := o.load(def, name, key, id, revision) or {
				o.gate.lock()
				return err
			}
			o.gate.lock()
			if o.sealed || a.token.sealed { return error(doc_released) }
			o.residents[id] = &DocResident{ name: name, key: key, value: value }
		}
	}
	mut r := o.residents[id]!
	if r.key != key || r.name != name || r.pins == max_int { return error(doc_invalid) }
	r.pins++
	r.idle = -1
	return DocumentHandle{a, &DocPin{}, id}
}

fn (h DocumentHandle) resident(o &DocHost, cached bool) !&DocResident {
	if !contracts.document_access(o.ended, o.sealed || h.attempt.token.sealed,
		h.pin.released, h.attempt.owner == o, cached) {
		return error(doc_released)
	}
	return o.residents[h.id] or { return error(doc_released) }
}

// Read a pair or group at one adoption boundary. Each decoded result is
// detached. A missing keyed document is null, a singleton reads initial.
pub fn (s DocumentSet) snapshot(handles []DocumentHandle) ![]json2.Any {
	if handles.len !in 1 .. 257 { return error(doc_invalid) }
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	mut result := []json2.Any{cap: handles.len}
	for h in handles {
		if h.attempt.owner != s.owner { return error(doc_released) }
		r := h.resident(o, true)!
		def := o.defs[r.name]!
		if r.value == '' && def.keyed {
			result << json2.Any(json2.null)
		} else {
			result << parse_json(if r.value == '' { def.initial } else { r.value })!
		}
	}
	return result
}

pub fn (h DocumentHandle) get() !json2.Any {
	return DocumentSet{h.attempt.owner}.snapshot([h])![0]
}

pub fn (h DocumentHandle) release() {
	mut o := h.attempt.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	mut pin := h.pin
	if pin.released || o.ended { return }
	pin.released = true
	mut r := o.residents[h.id] or { return }
	r.pins--
	def := o.defs[r.name] or { return }
	if r.pins == 0 && def.persist && def.keyed {
		r.idle = o.clock()
		if !o.timer && !o.sealed && o.auto_sweep {
			o.timer = true
			spawn doc_timer(DocumentSet{h.attempt.owner})
		}
	}
}

// The idle timer uses the same FIFO as cold loads and writes. A sweep
// queued before shutdown is refused like every other outstanding job.
fn (s DocumentSet) sweep() !i64 {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	o.acquire(&DocToken{})!
	defer { o.advance() }
	now := o.clock()
	mut wait := i64(-1)
	for id, r in o.residents {
		if r.idle < 0 { continue }
		def := o.defs[r.name]!
		if contracts.document_expired(r.pins, def.persist, def.keyed, r.idle, now) {
			o.residents.delete(id)
		} else {
			due := if now < r.idle { i64(600000) } else { 600000 - (now - r.idle) }
			if wait < 0 || due < wait { wait = due }
		}
	}
	if wait < 0 { o.timer = false }
	return wait
}

fn doc_timer(s DocumentSet) {
	stop := s.owner.stop
	for {
		wait := s.sweep() or { return }
		if wait < 0 { return }
		select {
			_ := <-stop {
				return
			}
			wait * time.millisecond {
			}
		}
	}
}

// Content-free statistics for the lifetime of this object.
pub struct DocumentMetrics {
pub:
	revision    int
	resident    int
	pins        i64
	commits     i64
	documents   i64
	discarded   i64
	duration_ns i64
}

pub fn (s DocumentSet) metrics() DocumentMetrics {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	mut pins := i64(0)
	for _, r in o.residents { pins += r.pins }
	return DocumentMetrics{o.revision, o.residents.len, pins, o.commits, o.documents, o.discarded, o.duration_ns}
}
