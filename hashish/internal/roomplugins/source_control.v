module roomplugins

// A controller belongs to one signed-in owner, product and base. The
// controller serializes state changes. It never blocks a mutation on a
// network callback. Only the trusted base may pull work or return results.
import crypto.rand as cryptorand
import hashish.internal.model
import json2
import sync

pub struct SourceWork {
pub:
	id   i64
	task i64
	kind string
	body string
}

struct SourceEnvelope {
	work SourceWork
	row  json2.Any
}

@[heap]
struct SourceJob {
	id     i64
	method string
	args   json2.Any
mut:
	target    SourceTarget
	remaining []SourceTarget
	copies    []json2.Any
	early     []json2.Any
	needed    []json2.Any
	offered   []string
	turn_on   []string
	answer    json2.Any
	submitted bool
	left      bool
}

@[heap]
struct SourceDesk {
	root    string
	scope   string
	started i64
	grant   i64
	owner   fn () i64 @[required]
	clock   fn () i64 @[required]
	gate    &sync.Mutex = sync.new_mutex()
mut:
	now       i64
	open      bool = true
	saved     SourceSchedule
	override  json2.Any = json2.null
	checks    SourceChecks
	ready     bool
	current   map[string]json2.Any
	rows      []json2.Any
	plugins   []json2.Any
	steps     map[string]string
	marked    map[string]i64
	tickets   map[string]SourceTicket
	following map[string]bool
	missed    map[string]bool
	jobs      map[i64]&SourceJob
	serial    i64
	queue     []SourceEnvelope
	pending   map[i64]SourceEnvelope
	fetching  bool
	mutating  bool
}

@[noinit]
pub struct SourceControl {
	desk &SourceDesk
}

// The callbacks are trusted, synchronous lookups. Never reenter this
// service from them. The server start time remains stable on plugin reload.
pub fn source_control(root string, product string, principal string, started i64,
	owner fn () i64, clock fn () i64) !SourceControl {
	scope := preference_scope(root, product, principal)!
	grant := owner()
	now := clock()
	if started < 1 || grant <= 0 || now < started || now > 9007199254740991 {
		return error(source_unavailable)
	}
	saved := read_source_schedule(root, scope) or { return error(source_unavailable) }
	if owner() != grant { return error(source_unavailable) }
	// Separate operation numbers across reopened controllers. Network
	// callers never settle work. The adapter also binds each callback to h.
	mut seed := i64(0)
	for b in cryptorand.bytes(6)! { seed = seed * 256 + i64(b) }
	return SourceControl{&SourceDesk{
		serial:  seed
		root:    root
		scope:   scope
		started: started
		grant:   grant
		owner:   owner
		clock:   clock
		now:     now
		saved:   saved
	}}
}

fn source_body(text string) !json2.Any {
	if !discovery_json(text, 1048576, 24) { return error(source_invalid) }
	value := model.parse_json(text) or { return error(source_invalid) }
	if value !is map[string]json2.Any || !model.unique_json_keys(text, value) {
		return error(source_invalid)
	}
	return value
}

fn (mut s SourceDesk) emit(id i64, kind string, body json2.Any, row json2.Any) {
	s.serial++
	entry := SourceEnvelope{SourceWork{s.serial, id, kind, model.encode(body)}, row}
	if kind == 'switch' {
		// A switch is the last step of the same mutation.
		s.queue.prepend(entry)
	} else {
		s.queue << entry
	}
}

fn (mut s SourceDesk) discard(copy json2.Any) {
	s.emit(0, 'discard', copy, json2.null)
}

fn (mut s SourceDesk) drop(ticket string) {
	entry := s.tickets[ticket] or { return }
	s.tickets.delete(ticket)
	s.discard(entry.copy)
}

fn (mut s SourceDesk) shutdown() {
	if !s.open { return }
	s.open = false
	s.queue = s.queue.filter(it.work.kind == 'discard')
	for token in s.tickets.keys() { s.drop(token) }
	for _, mut job in s.jobs {
		job.left = true
		if job.release_copies() {
			for copy in job.copies { s.discard(copy) }
		}
	}
	s.jobs.clear()
	s.current.clear()
	s.rows.clear()
	s.plugins.clear()
	s.saved = SourceSchedule{}
	s.checks = SourceChecks{}
	// Accept a late stage solely to dispose its copy. Submitted copies
	// belong to the base, even when the response never arrives.
	for id in s.pending.keys() {
		if s.pending[id].work.kind != 'stage' { s.pending.delete(id) }
	}
}

fn (mut s SourceDesk) live() bool {
	if !s.open { return false }
	now := s.clock()
	if !s.authorized() || s.serial >= 9007199254740000 || now < s.now || now > 9007199254740991 {
		s.shutdown()
		return false
	}
	s.now = now
	for token in s.tickets.keys() {
		if !s.tickets[token].valid_at(now) { s.drop(token) }
	}
	return true
}

pub fn (h SourceControl) close() {
	mut s := h.desk
	s.gate.lock()
	defer { s.gate.unlock() }
	s.shutdown()
}

pub fn (h SourceControl) tick() ! {
	mut s := h.desk
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.live() { return error(source_unavailable) }
	if s.due(s.now) && s.checks.started == 0 { s.check_updates(0) }
}

pub fn (h SourceControl) status() !string {
	mut s := h.desk
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.live() { return error(source_unavailable) }
	mut count := 0
	for row in s.rows {
		if source_kind(source_value(s.shown(row), 'result')) == 'available' { count++ }
	}
	return model.encode({
		'available': json2.Any(count)
		'updates':   s.schedule()
		'rows':      s.list()
	})
}

// An authoritative full snapshot. Only the base may provide this input.
// A starting list is not an empty ready list and must not erase the store.
pub fn (h SourceControl) observe(text string) ! {
	feed := source_body(text)!
	ready := source_kind(feed) == 'ready'
	if !ready && source_kind(feed) != 'starting' { return error(source_invalid) }
	rows := source_list(feed, 'sources')
	plugins := source_list(feed, 'plugins')
	if (ready && source_value(feed, 'sources') !is []json2.Any) || rows.len > 256 || plugins.len > 2048 {
		return error(source_invalid)
	}
	mut current := map[string]json2.Any{}
	for row in rows {
		key := source_key(row)
		if !ready || key in current || !valid_source_row(row) { return error(source_invalid) }
		current[key] = row
	}
	override := source_value(feed, 'updateChecks')
	if override !is json2.Null && (source_value(override, 'value') !is bool || !source_safe_text(source_text(override, 'setIn'))) {
		return error(source_invalid)
	}
	mut s := h.desk
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.live() { return error(source_unavailable) }
	if ready {
		mut keep := s.saved.results.clone()
		for key in s.saved.results.keys() {
			if key !in current { keep.delete(key) }
		}
		if keep.len != s.saved.results.len {
			s.persist(SourceSchedule{ ...s.saved, results: keep })!
		}
	}
	old := s.current.clone()
	s.current = current.move()
	s.ready = ready
	s.override = override
	s.rows = rows.clone()
	s.plugins = plugins.clone()
	for row in rows {
		key := source_key(row)
		if !reconcile_candidate(row) { continue }
		if previous := old[key] {
			if model.render(previous, .canonical) == model.render(row, .canonical) { continue }
		}
		if key in s.following { s.missed[key] = true } else { s.reconcile(row) }
	}
}

fn (mut s SourceDesk) begin(name string, args json2.Any) &SourceJob {
	s.serial++
	job := &SourceJob{ id: s.serial, method: name, args: args }
	s.jobs[job.id] = job
	return job
}

fn (mut s SourceDesk) end(id i64, kind string, answer json2.Any) {
	job := s.jobs[id] or { return }
	s.jobs.delete(id)
	if job.method != 'reconcile' && !job.left {
		s.emit(id, kind, answer, json2.null)
	}
	if job.method in ['retrySource', 'reconcile'] {
		key := source_key(job.target.row)
		s.following.delete(key)
		if key in s.missed {
			s.missed.delete(key)
			if row := s.current[key] {
				if reconcile_candidate(row) && s.open { s.reconcile(row) }
			}
		}
	}
}

fn (mut s SourceDesk) reject(id i64, why string) {
	s.end(id, 'invalid', source_problem('invalid', why))
}

fn (mut s SourceDesk) finish(id i64, answer json2.Any) {
	s.end(id, 'answer', answer)
}

fn (s &SourceDesk) can_fetch_now(job &SourceJob) bool {
	if !s.ready { return false }
	before := job.target.row
	key := source_key(before)
	if job.method in ['lookUp', 'add'] { return key !in s.current }
	row := s.current[key] or { return false }
	return source_flag(row, 'admitted') && same_source_field(row, before, 'request')
		&& same_source_field(row, before, 'revision') && same_source_field(row, before, 'generation')
		&& (job.method != 'update' || !source_flag(row, 'pinned'))
}

fn (s &SourceDesk) can_check_now(before json2.Any) bool {
	row := s.current[source_key(before)] or { return false }
	return check_candidate(row) && same_source_field(row, before, 'request')
		&& same_source_field(row, before, 'revision')
		&& same_source_artifact(source_value(row, 'running'), source_value(before, 'running'))
}

// Pull a single effect immediately before dispatch. The base must recheck
// admission and the supplied revisions when committing. No supplied
// package code, path or command is executed by this controller.
pub fn (h SourceControl) pull() ?SourceWork {
	mut s := h.desk
	s.gate.lock()
	defer { s.gate.unlock() }
	s.live()
	return s.take()
}

fn (mut s SourceDesk) next_effect() ?SourceEnvelope {
	for i, entry in s.queue {
		w := entry.work
		if (w.kind == 'stage' && s.fetching) || (w.kind in ['submit', 'switch'] && s.mutating) {
			continue
		}
		s.queue.delete(i)
		return entry
	}
	return none
}

// A full batch may become stale while waiting behind another fetch.
// Drain stale entries without one stack frame per target or caller.
fn (mut s SourceDesk) take() ?SourceWork {
	for {
		entry := s.next_effect() or { return none }
		w := entry.work
		if w.kind in ['answer', 'invalid', 'discard'] { return w }
		if w.kind == 'check' && !s.can_check_now(entry.row) {
			s.checks.active--
			s.next_checks()
			continue
		}
		if w.kind == 'stage' {
			mut target := s.jobs[w.task] or { continue }
			if !s.can_fetch_now(target) {
				s.staged(mut target, source_problem('refused', 'Source changed while waiting to fetch'))
				continue
			}
		}
		if w.kind == 'submit' {
			job := s.jobs[w.task] or { continue }
			if !s.start_submit(job) { continue }
		}
		s.pending[w.id] = entry
		if w.kind == 'stage' { s.fetching = true }
		if w.kind in ['submit', 'switch'] {
			s.mutating = true
			if mut job := s.jobs[w.task] { job.submitted = true }
		}
		return w
	}
}

// A disconnected caller can abandon a queued change. Once the submission
// has started it must run to completion, including an authorized switch.
pub fn (h SourceControl) abandon(id i64) {
	mut s := h.desk
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.live() || id < 1 { return }
	if mut job := s.jobs[id] {
		job.left = true
		if job.method == 'checkUpdates' {
			s.checks.waiters = s.checks.waiters.filter(it != id)
		}
		if job.submitted { return }
		if job.release_copies() {
			for copy in job.copies { s.discard(copy) }
		}
		s.clear_steps(job)
		s.end(id, 'invalid', json2.null)
	}
	for entry in s.queue.clone() {
		if entry.work.task == id && entry.work.kind == 'answer' {
			answer := model.parse_json(entry.work.body) or { continue }
			s.drop(source_text(answer, 'ticket'))
		}
	}
	s.queue = s.queue.filter(it.work.task != id)
}

// Report a lost callback without passing a registry error or stderr to
// the client. A submitted mutation is never staged or submitted again.
pub fn (h SourceControl) failed(id i64) ! {
	h.settle(id, '{"kind":"failed","why":"Source operation unavailable"}')!
}

pub fn (h SourceControl) settle(id i64, text string) ! {
	value := source_body(text)!
	mut s := h.desk
	s.gate.lock()
	defer { s.gate.unlock() }
	s.live()
	entry := s.pending[id] or { return error(source_unavailable) }
	s.pending.delete(id)
	w := entry.work
	if w.kind == 'stage' { s.fetching = false }
	if w.kind in ['submit', 'switch'] { s.mutating = false }
	if w.kind == 'check' {
		s.checked(entry.row, value)
		return
	}
	mut job := s.jobs[w.task] or {
		if w.kind == 'stage' && source_kind(value) == 'staged' { s.discard(value) }
		return
	}
	match w.kind {
		'request' { s.requested(mut job, value) }
		'stage' { s.staged(mut job, value) }
		'submit' { s.submitted(mut job, value) }
		'switch' {
			mut answer := job.answer.as_map().clone()
			if source_kind(value) !in ['refused', 'owed', 'delivered'] {
				s.reject(job.id, 'Source was submitted but its switch was not confirmed')
				return
			}
			answer['switched'] = value
			s.finish(job.id, answer)
		}
		else { return error(source_unavailable) }
	}
}
