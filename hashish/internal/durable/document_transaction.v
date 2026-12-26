module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, parse_json }
import json2
import rand
import time

const doc_open = 1
const doc_queued = 2
const doc_admitted = 3

struct DocResult {
	revision int
	failure  string
}

struct DocWrite {
	token &DocToken
	done  chan DocResult = chan DocResult{cap: 1}
mut:
	phase  int = doc_open
	drafts map[string]string
}

@[noinit]
pub struct DocumentTransaction {
	owner &DocHost
	write &DocWrite
}

// One transaction per object. Open the handles first, then begin. Call
// discard in a defer for early returns, including failed validations.
pub fn (a DocumentAttempt) begin() !DocumentTransaction {
	mut o := a.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	o.acquire(a.token)!
	w := &DocWrite{ token: a.token }
	o.active = w
	return DocumentTransaction{a.owner, w}
}

fn (o &DocHost) holds(w &DocWrite) bool {
	active := o.active or { return false }
	return active == w
}

fn (mut o DocHost) finish(mut w DocWrite) {
	w.phase = 0
	w.drafts.clear()
	o.active = none
	o.advance()
}

// Called while holding the gate. A waiting publisher is notified at once.
// Its background writer will fail admission even after the next turn starts.
fn (mut o DocHost) cut(same bool) {
	mut w := o.active or { return }
	if !contracts.document_cut(w.phase, same) { return }
	if w.phase == doc_queued { w.done <- DocResult{ failure: doc_cut } }
	o.discarded++
	o.finish(mut w)
}

pub fn (tx DocumentTransaction) discard() {
	mut o := tx.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	o.cut(o.holds(tx.write))
}

fn (tx DocumentTransaction) check_handle(h DocumentHandle) !&DocResident {
	if tx.write.phase != doc_open || !tx.owner.holds(tx.write) { return error(doc_cut) }
	if h.attempt.owner != tx.owner || h.attempt.token != tx.write.token {
		return error(doc_released)
	}
	return h.resident(tx.owner, false)!
}

// A draft starts at initial() even when a keyed read reports absence.
pub fn (tx DocumentTransaction) draft(h DocumentHandle) !json2.Any {
	mut o := tx.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	r := tx.check_handle(h)!
	value := tx.write.drafts[h.id] or { r.value }
	return parse_json(if value == '' { o.defs[r.name]!.initial } else { value })!
}

fn (tx DocumentTransaction) stage(h DocumentHandle, text string, retire bool) ! {
	mut o := tx.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	mut w := tx.write
	if w.phase != doc_open || !o.holds(w) { return error(doc_cut) }
	mut valid := false
	defer { if !valid { o.cut(o.holds(w)) } }
	r := tx.check_handle(h)!
	def := o.defs[r.name]!
	value := if retire { '' } else { def.checked(doc_json(text)!)! }
	if value == r.value {
		w.drafts.delete(h.id)
	} else {
		if w.drafts.len >= 256 && h.id !in w.drafts { return error(doc_invalid) }
		w.drafts[h.id] = value
	}
	valid = true
}

pub fn (tx DocumentTransaction) put(h DocumentHandle, text string) ! {
	tx.stage(h, text, false)!
}

pub fn (tx DocumentTransaction) retire(h DocumentHandle) ! {
	tx.stage(h, '', true)!
}

struct DocPublication {
	revision int
	started  u64
	put      map[string]json2.Any
	remove   []string
}

// Copy the immutable storage payload before releasing gate. A cancelled
// writer must never read a successor's residents or mutable draft map.
fn (tx DocumentTransaction) prepare() !DocPublication {
	o := tx.owner
	mut put := map[string]json2.Any{}
	mut remove := []string{}
	for id, text in tx.write.drafts {
		r := o.residents[id]!
		if !o.defs[r.name]!.persist { continue }
		if text == '' {
			remove << id
		} else {
			put[id] = {
				'name':  json2.Any(r.name)
				'key':   r.key
				'value': parse_json(text)!
			}
		}
	}
	if o.revision == 0 && put.len > 0 { put['definitions'] = doc_manifest(o.defs) }
	return DocPublication{o.revision, time.sys_mono_now(), put, remove}
}

// The last cancellable point is the guard under Chord's writer lock.
// Until it passes, even a fully staged SQLite write can roll back.
fn (tx DocumentTransaction) admit() ! {
	mut o := tx.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	mut w := tx.write
	if !contracts.document_admit(w.phase, o.holds(w), o.sealed || w.token.sealed) {
		return error(doc_cut)
	}
	w.phase = doc_admitted
}

fn (tx DocumentTransaction) persist(p DocPublication) !int {
	o := tx.owner
	o.probe('queued')!
	guard := fn [tx] () ! {
		tx.admit()!
		tx.owner.probe('admitted')!
	}
	fingerprint := digest({
		'put':    json2.Any(p.put)
		'remove': json2.Any(p.remove.map(json2.Any(it)))
	})
	publication := chord.commit_checked(o.root, doc_scope, o.object_id, p.revision, rand.uuid_v4(),
		fingerprint, p.put, p.remove, guard)!
	if publication.duplicate { return error(doc_invalid) }
	return publication.revision
}

// Adoption has no fallible I/O. The FIFO prevents eviction while the
// writer holds the line, and snapshots see the entire group under gate.
fn (tx DocumentTransaction) settle(revision int, failure string, started u64) {
	mut o := tx.owner
	mut w := tx.write
	if !o.holds(w) { return }
	count := contracts.document_visible(w.phase, true, failure == '', w.drafts.len)
	if count > 0 {
		for id, value in w.drafts {
			mut r := o.residents[id] or { panic('Missing pinned document') }
			r.value = value
			if r.idle >= 0 { r.idle = o.clock() }
		}
		o.revision = revision
		o.commits++
		o.documents += count
		o.duration_ns += i64(time.sys_mono_now() - started)
		w.done <- DocResult{ revision: revision }
	} else {
		o.discarded++
		w.done <- DocResult{ failure: if failure == '' { doc_cut } else { failure } }
	}
	o.finish(mut w)
}

fn (tx DocumentTransaction) publish(p DocPublication) {
	mut o := tx.owner
	mut failure := ''
	revision := tx.persist(p) or {
		failure = err.msg()
		0
	}
	o.gate.lock()
	defer { o.gate.unlock() }
	tx.settle(revision, failure, p.started)
	o.pending--
	o.changed.broadcast()
}

fn (tx DocumentTransaction) queue() ! {
	mut o := tx.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	mut w := tx.write
	if w.phase != doc_open || !o.holds(w) { return error(doc_cut) }
	if w.drafts.len == 0 {
		w.done <- DocResult{ revision: o.revision }
		o.finish(mut w)
		return
	}
	p := tx.prepare() or {
		o.cut(true)
		return err
	}
	w.phase = doc_queued
	if p.put.len == 0 && p.remove.len == 0 {
		w.phase = doc_admitted
		tx.settle(o.revision, '', p.started)
		return
	}
	o.pending++
	spawn tx.publish(p)
}

pub fn (tx DocumentTransaction) commit() !int {
	tx.queue()!
	result := <-tx.write.done
	if result.failure != '' { return error(result.failure) }
	return result.revision
}
