module durable

// One registered job of one authorized object. The host supplies trusted
// handlers and advances the queue. No user code runs under the owner mutex.
import encoding.utf8
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, encode, parse_json }
import json2
import os
import rand
import sync
import time

const job_interrupted = '{"kind":"failed","error":{"kind":"restart_limit","restarts":5}}'
const job_cancelled = '{"kind":"failed","error":{"kind":"aborted","reason":"abort"}}'
const job_abandoned = '{"kind":"failed","error":{"kind":"aborted","reason":"restart"}}'
const job_threw = '{"kind":"failed","error":{"kind":"threw","error":{"code":"internal","message":"Vroom job failed"}}}'

@[noinit]
pub struct JobHost {
	owner &JobOwner
}

struct JobOwner {
	root    string
	address string
	def     JobDefinition
	clock   fn () i64 = doc_clock
mut:
	gate     &sync.Mutex = sync.new_mutex()
	lease    ?chord.WorkerLock
	rows     []JobRow
	closed   bool
	revision int
	next     i64
	reports  []string
	dropped  i64
}

pub struct JobMetrics {
pub:
	active          int
	blocked         int
	revision        int
	dropped_reports i64
}

pub fn open_job(root string, object_id string, declaration string) !JobHost {
	return new_job_owner(root, object_id, declaration, doc_clock)!
}

fn new_job_owner(root string, object_id string, declaration string, clock fn () i64) !JobHost {
	if object_id.len !in 1 .. 257 || !utf8.validate_str(object_id)
		|| object_id.trim_space() == '' || object_id.bytes().any(it < 32 || it == 127) {
		return error(job_invalid)
	}
	def := job_definition(declaration) or { return error(job_invalid) }
	address := digest(json2.Any([json2.Any(object_id), json2.Any(def.name)]))
	if def.resume == '' {
		return JobHost{&JobOwner{ root: '', address: address, def: def, clock: clock }}
	}
	if root == '' || root.contains('\x00') { return error(job_invalid) }
	base := os.abs_path(root)
	if !os.is_dir(base) || os.is_link(base) { return error(job_invalid) }
	$if !windows {
		if os.lstat(base)!.mode & 0o077 != 0 { return error(job_invalid) }
	}
	mut owner := &JobOwner{
		root:    base
		address: address
		def:     def
		clock:   clock
		lease:   chord.lock_worker(base, job_scope, address, 'host', 'local')!
	}
	owner.restore() or {
		owner.release()
		return error(job_corrupt)
	}
	return JobHost{owner}
}

fn (mut host JobOwner) release() {
	if mut lease := host.lease { lease.release() }
	host.lease = none
}

fn (mut host JobOwner) enter() ! {
	host.gate.lock()
	if host.closed {
		host.gate.unlock()
		return error(job_closed)
	}
}

fn (mut host JobOwner) report(kind string, id string) {
	if host.reports.len >= 256 {
		host.dropped++
		return
	}
	mut data := {
		'kind': json2.Any(kind)
		'id':   id
		'job':  host.def.name
	}
	if kind == 'job_interrupted' { data['restarts'] = 5 }
	host.reports << encode(json2.Any(data))
}

pub fn (j JobHost) reports() ![]json2.Any {
	mut host := j.owner
	host.enter()!
	defer { host.gate.unlock() }
	mut events := []json2.Any{}
	for raw in host.reports { events << parse_json(raw)! }
	host.reports.clear()
	return events
}

pub fn (j JobHost) metrics() !JobMetrics {
	mut host := j.owner
	host.enter()!
	defer { host.gate.unlock() }
	active := host.rows.filter(it.phase < 5).len
	return JobMetrics{active, host.rows.len - active, host.revision, host.dropped}
}

pub fn (j JobHost) running() ![]json2.Any {
	mut host := j.owner
	host.enter()!
	defer { host.gate.unlock() }
	mut entries := []json2.Any{cap: host.rows.len}
	for row in host.rows { entries << row.entry(host.def)! }
	return entries
}

pub fn (j JobHost) find(id string) !JobRun {
	mut host := j.owner
	host.enter()!
	defer { host.gate.unlock() }
	for row in host.rows {
		if row.id == id { return JobRun{row.promise, id} }
	}
	return error(job_gone)
}

pub fn (j JobHost) start(arguments string, key ?string) !JobRun {
	mut host := j.owner
	host.enter()!
	defer { host.gate.unlock() }
	mut existing := -1
	if name := key {
		if !utf8.validate_str(name) || !job_key(name) { return error(job_invalid) }
		for i, row in host.rows {
			if other := row.key {
				if other == name { existing = i }
			}
		}
	}
	args := host.def.arguments(arguments) or { '' }
	active := host.rows.filter(it.phase < 5).len
	match contracts.job_start(args != '', existing >= 0, active, host.def.limit, host.rows.len) {
		1 {
			row := host.rows[existing]
			return JobRun{row.promise, row.id}
		}
		2 {}
		else { return error(if args == '' { job_invalid } else { job_busy }) }
	}
	row := host.new_run(rand.uuid_v7(), key, args)!
	mut rows := host.rows.clone()
	rows << row
	host.publish(rows)!
	return JobRun{row.promise, row.id}
}

// Call with the owner gate held. Starting a replacement and starting the
// first attempt share the same initial state and identity checks.
fn (host &JobOwner) new_run(id string, key ?string, args string) !JobRow {
	if job_index(host.rows, id) >= 0 { return error(job_invalid) }
	return JobRow{
		id:          id
		version:     host.def.version
		fingerprint: host.def.fingerprint
		shape:       host.def.digest
		key:         key
		args:        args
		phase:       1
		promise:     &JobPromise{}
		state:       if def := host.def.state { def.initial } else { '' }
	}
}

// Mark before exposing cancellation to the worker. A blocked run is
// explicitly dropped, including the old state even without its schema.
pub fn (j JobHost) abort(id string) !string {
	mut host := j.owner
	host.enter()!
	defer { host.gate.unlock() }
	i := job_index(host.rows, id)
	phase := if i < 0 { 0 } else { host.rows[i].phase }
	action := contracts.job_abort(phase)
	if action == 0 { return 'terminal' }
	mut rows := host.rows.clone()
	if action == 2 {
		mut promise := rows[i].promise
		rows.delete(i)
		host.publish(rows)!
		promise.settle('', job_aborted)
		host.report('job_dropped', id)
	} else if !rows[i].marked {
		rows[i].marked = true
		host.publish(rows)!
	}
	return 'marked'
}

// A retry after reviewing a failed finish resets only its retry counters.
// A version block requires opening the object with compatible code.
pub fn (j JobHost) retry(id string) ! {
	mut host := j.owner
	host.enter()!
	defer { host.gate.unlock() }
	i := job_index(host.rows, id)
	if i < 0 || host.rows[i].phase != 5 { return error(job_invalid) }
	mut rows := host.rows.clone()
	rows[i].failures = 0
	rows[i].delay_step = 0
	rows[i].due = 0
	rows[i].phase = 4
	host.publish(rows)!
}

// Even a failed stop releases the writer and fences old tokens. The next
// owner sees the last committed reservation and counts it as interrupted.
pub fn (j JobHost) close() ! {
	mut host := j.owner
	host.gate.lock()
	defer { host.gate.unlock() }
	if host.closed { return }
	defer { host.fence() }
	if host.def.resume != '' {
		mut rows := host.rows.clone()
		for mut row in rows {
			if row.phase == 2 { row.phase = 3 }
		}
		host.publish(rows)!
	}
}

// A retained run is independent of the host. Waiting may time out without
// cancelling other waiters or keeping the callback and owner alive.
struct JobPromise {
mut:
	gate    &sync.Mutex = sync.new_mutex()
	result  string
	failure string
	next    i64
	waiters map[i64]chan bool
}

@[noinit]
pub struct JobRun {
	promise &JobPromise
pub:
	id string
}

fn (mut p JobPromise) settle(result string, failure string) {
	p.gate.lock()
	defer { p.gate.unlock() }
	if p.result != '' || p.failure != '' { return }
	p.result = result
	p.failure = failure
	for _, ready in p.waiters { ready <- true }
	p.waiters.clear()
}

// A zero timeout checks the current result immediately.
pub fn (r JobRun) outcome(timeout_ms int) !json2.Any {
	if timeout_ms < 0 { return error(job_invalid) }
	mut p := r.promise
	p.gate.lock()
	if timeout_ms > 0 && p.result == '' && p.failure == '' {
		if p.waiters.len >= 256 {
			p.gate.unlock()
			return error(job_busy)
		}
		ready := chan bool{cap: 1}
		p.next++
		token := p.next
		p.waiters[token] = ready
		p.gate.unlock()
		select {
			_ := <-ready {
			}
			timeout_ms * time.millisecond {
			}
		}
		p.gate.lock()
		p.waiters.delete(token)
	}
	defer { p.gate.unlock() }
	if p.failure != '' { return error(p.failure) }
	if p.result == '' { return error(job_waiting) }
	return parse_json(p.result)!
}
