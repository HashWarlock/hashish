module testing

import context
import hashish.internal.contracts
import hashish.internal.model { digest, encode, sha }
import hashish.internal.roomroles
import json2

// Signals contain no private data. Opening the value always rechecks the
// signed person, current access and binding. Multiple signals may coalesce.
@[noinit]
pub struct ActivityWatch {
	store TestThings
	id    int
	wake  chan bool
}

pub struct ActivityUpdate {
pub:
	facts        string
	changed      bool
	info_changed bool
}

@[heap]
struct ActivityReader {
	actor Actor
	at    string
	kind  string
	wake  chan bool
mut:
	facts string
	info  string
}

@[heap]
struct ActivityIndex {
mut:
	next    int
	readers map[int]&ActivityReader
	lines   map[string][]int
	visits  i64
}

pub struct FactDelivery {
pub:
	authority_passes i64
	activity_visits  i64
	active           int
}

// Counts passes over permission observers and visits to activity listeners.
// Counts are for trusted test measurements only.
pub fn (t TestThings) fact_delivery() !FactDelivery {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() { return error(unavailable) }
	return FactDelivery{d.settings.dispatches, d.activities.visits, d.activities.readers.len}
}

fn (mut index ActivityIndex) notify(id int) {
	reader := index.readers[id] or { return }
	index.visits++
	select {
		reader.wake <- true {
		}
		else {
		}
	}
}

fn (d &PeopleDirectory) notify_form(kind string) {
	d.notify_workspace_catalog()
	mut index := d.activities
	for id, reader in index.readers {
		if reader.kind == kind { index.notify(id) }
	}
}

fn (d &PeopleDirectory) notify_activities(put map[string]json2.Any, removed []string, quiet bool) {
	mut index := d.activities
	if index.readers.len == 0 { return }
	if !quiet && (removed.len > 0 || put.keys().any(!it.starts_with('form/') && !it.starts_with('facts/'))) {
		for id, _ in index.readers { index.notify(id) }
		return
	}
	for key in put.keys() {
		if !key.starts_with('facts/') { continue }
		for id in index.lines[key.all_after('/')] { index.notify(id) }
	}
}

fn (mut index ActivityIndex) detach(id int) {
	reader := index.readers[id] or { return }
	index.readers.delete(id)
	left := index.lines[reader.at].filter(it != id)
	if left.len == 0 { index.lines.delete(reader.at) } else { index.lines[reader.at] = left }
	reader.wake.close()
}

fn (d &PeopleDirectory) close_activities() {
	mut index := d.activities
	for id in index.readers.keys() { index.detach(id) }
}

fn (d &PeopleDirectory) activity_scope(actor Actor, at string, ctx context.Context) !PeopleView {
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	v := PeopleView{ config: d.config, now: d.config.clock()!, docs: d.settings.cache }
	scope := v.scope_access(actor, at)!
	if !contracts.activity_access(d.host.signed_person(actor), v.live_place(at), scope.present, roomroles.ranks.index(scope.role)) {
		return error(unavailable)
	}
	return v
}

struct FactRead {
	serial     u64
	generation u64
	opened     i64
}

fn (d &PeopleDirectory) start_read(v &PeopleView) FactRead {
	return FactRead{d.settings.serial, d.settings.generation, v.now}
}

fn (d &PeopleDirectory) release_read(read FactRead, actor Actor, at string, ctx context.Context) !PeopleView {
	current := d.activity_scope(actor, at, ctx)!
	if !contracts.activity_release(d.settings.serial == read.serial, d.settings.generation == read.generation, d.host.signed_person(actor), read.opened, current.now, thing_cancelled(ctx)) {
		return error(unavailable)
	}
	return current
}

pub fn (t TestThings) watch_activity(header string, at string, ctx context.Context) !ActivityWatch {
	actor := t.people_identity(header)!
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.activities
	if index.next >= 2147483647 || index.readers.len >= 256 { return error(unavailable) }
	v := d.activity_scope(actor, at, ctx)!
	index.next++
	id := index.next
	wake := chan bool{cap: 1}
	index.readers[id] = &ActivityReader{ actor: actor, at: at, kind: v.row_kind(at), wake: wake }
	index.lines[at] << id
	return ActivityWatch{t, id, wake}
}

pub fn (w ActivityWatch) changed() bool {
	select {
		_ := <-w.wake {
			return !w.wake.closed
		}
		else {
		}
	}
	return false
}

pub fn (w ActivityWatch) close() {
	d := w.store.service.directory or { return }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.activities
	index.detach(w.id)
}

fn (w ActivityWatch) begin(d &PeopleDirectory, ctx context.Context) !(FactRead, string, Actor) {
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.activities
	reader := index.readers[w.id] or { return error(unavailable) }
	v := d.activity_scope(reader.actor, reader.at, ctx) or {
		if !thing_cancelled(ctx) { index.detach(w.id) }
		return error(unavailable)
	}
	w.changed()
	return d.start_read(v), reader.at, reader.actor
}

pub fn (w ActivityWatch) poll(ctx context.Context) !ActivityUpdate {
	d := w.store.service.directory or { return error(unavailable) }
	read, at, actor := w.begin(d, ctx)!
	rows := w.store.facts_of([at], ctx)!
	d.gate.lock()
	defer { d.gate.unlock() }
	mut reader := d.activities.readers[w.id] or { return error(unavailable) }
	v := d.release_read(read, actor, at, ctx)!
	if rows.len != 1 { return error(unavailable) }
	info := digest(v.line_info(at, true))
	mut value := thing_args(rows[0])!
	value.delete('row')
	activity := encode(json2.Any(value))
	facts := sha(activity)
	update := ActivityUpdate{activity, reader.facts != facts, reader.info != info}
	reader.facts = facts
	reader.info = info
	return update
}
