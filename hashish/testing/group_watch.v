module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

// An authenticated holder's access signal carries no names or member data.
// Keep the signal attached while the page itself is denied. A client
// must acquire a new page after a subsequent grant.
pub struct GroupNotice {
pub:
	access          string
	changes         []string
	workspace_reads int
}

@[noinit]
pub struct GroupWatch {
	directory &PeopleDirectory
	id        int
}

@[heap]
struct GroupSignal {
	actor Actor
	group string
mut:
	look     GroupLook
	revision int
	now      i64
	changes  []string
	reads    int
}

@[heap]
struct GroupIndex {
mut:
	next    int
	signals map[int]&GroupSignal
}

// The directory's gate serializes attach, delivery, detach and reload.
// Each holder has a separate cursor and a bounded queue. Closing the last
// holder leaves no access answer in the index.
pub fn (t TestThings) watch_group(header string, group string, ctx context.Context) !GroupWatch {
	actor := t.group_identity(header)!
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.watches
	if !known_group_id(group) || d.registry.closed || !host.tree.intact() || thing_cancelled(ctx)
		|| index.signals.len >= 256 || index.next >= 2147483647 {
		return error(unavailable)
	}
	v := d.load(false)!
	look := v.inspect_group(actor, group)!
	if !host.signed_action(actor, 'groupAccess') || thing_cancelled(ctx) {
		return error(unavailable)
	}
	index.next++
	index.signals[index.next] = &GroupSignal{
		actor:    actor
		group:    group
		look:     look
		revision: v.access_revision
		now:      v.now
		reads:    look.steps.len
	}
	return GroupWatch{d, index.next}
}

pub fn (w GroupWatch) close() {
	d := w.directory
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.watches
	index.signals.delete(w.id)
}

// Test-host diagnostics only. Never return another observer's identity.
pub fn (t TestThings) group_watch_count() int {
	d := t.service.directory or { return 0 }
	d.gate.lock()
	defer { d.gate.unlock() }
	return d.watches.signals.len
}

pub fn (w GroupWatch) poll(ctx context.Context) !GroupNotice {
	d := w.directory
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	mut index := d.watches
	mut signal := index.signals[w.id] or { return error(unavailable) }
	v := d.load(false)!
	if !host.signed_action(signal.actor, 'groupAccess') || !signal.refresh(v, v.access_revision, false, false) {
		index.signals.delete(w.id)
		return error(unavailable)
	}
	if thing_cancelled(ctx) || !host.live() { return error(unavailable) }
	answer := GroupNotice{signal.look.access, signal.changes.clone(), signal.reads}
	signal.reads = 0
	signal.changes.clear()
	return answer
}

fn (mut signal GroupSignal) refresh(v &PeopleView, revision int, party bool, line bool) bool {
	missed := signal.revision != v.access_revision
	if contracts.watch_refresh(missed, party, line, signal.look.timed && signal.now != v.now) {
		look := v.inspect_group(signal.actor, signal.group) or { return false }
		action := contracts.watch_event(true, true, look.access != signal.look.access, signal.changes.len)
		if action == 0 || signal.reads > 2147483647 - look.steps.len { return false }
		if action == 2 { signal.changes << look.access }
		signal.reads += look.steps.len
		signal.look = look
	}
	signal.revision = revision
	signal.now = v.now
	return true
}

// Determine a commit's dependencies once. A grant outside the watched
// parties never causes a workspace walk. A removed membership is checked
// against the old row. Reopening a subtree can expose hidden grant sites.
struct GroupChanges {
mut:
	parties map[string]bool
	lines   map[string]bool
	places  map[string]bool
	members bool
	tree    bool
	names   bool
}

fn (mut change GroupChanges) include(key string, doc json2.Any) {
	row := doc.as_map()
	if key.all_before('/') in ['person', 'group', 'member'] { change.members = true }
	match key.all_before('/') {
		'person', 'group' { change.parties[key] = true }
		'member' { change.parties['person/' + str_field(row, 'person')] = true }
		'role', 'elevation' {
			id := thing_key(field(row, 'party'), true) or {
				change.tree = true
				return
			}
			change.parties[id] = true
			change.places[str_field(row, 'at')] = true
		}
		'private' { change.lines[str_field(row, 'workspace')] = true }
		'detached' { change.parties['agent/' + str_field(row, 'session')] = true }
		'archive', 'removed', 'workspace' { change.tree = true }
		else {}
	}
}

// Called only after a successful Chord commit. A slow or expired watch
// may end, but cannot roll back a committed write or deliver a partial queue.
fn (d &PeopleDirectory) advance_groups(v &PeopleView, put map[string]json2.Any, removed []string) {
	mut index := d.watches
	if index.signals.len == 0 && d.docks.holders.len == 0 && d.docks.scopes.len == 0 { return }
	mut settings := d.settings
	settings.dispatches++
	mut changes := GroupChanges{}
	for key, doc in put {
		changes.include(key, doc)
		if key.starts_with('person/') {
			if old := v.before.docs[key] {
				if str_field(old.as_map(), 'name') != str_field(doc.as_map(), 'name') {
					changes.names = true
				}
			}
		}
	}
	for key in removed {
		old := v.before.docs[key] or { continue }
		changes.include(key, old)
		if key.starts_with('person/') { changes.names = true }
	}
	d.advance_docks(v, changes)
	d.advance_scopes(v, changes)
	for id in index.signals.keys() {
		mut signal := index.signals[id] or { continue }
		party := signal.look.parties.any(it in changes.parties)
		line := changes.tree || signal.look.steps.any(it in changes.lines)
		if !d.host.signed_action(signal.actor, 'groupAccess') || !signal.refresh(v, v.before.revision + 1, party, line) {
			index.signals.delete(id)
		}
	}
}
