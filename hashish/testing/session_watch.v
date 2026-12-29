module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, str_field }

// A session dock follows just the current projection. There is no history
// of prior names to leak when a reader loses access between polls.
@[noinit]
pub struct SessionWatch {
	directory &PeopleDirectory
	id        int
}

@[heap]
struct DockIndex {
mut:
	next    int
	reads   i64
	scopes  map[int]&ScopeReader
	holders map[int]&DockReader
}

@[heap]
struct DockReader {
	actor   Actor
	session string
mut:
	revision int
	now      i64
	deadline i64
	parties  []string
	rows     []SessionGrant
}

pub fn (t TestThings) watch_session(header string, session string, ctx context.Context) !SessionWatch {
	actor := t.group_identity(header)!
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.docks
	if d.registry.closed || !host.tree.intact() || thing_cancelled(ctx)
		|| index.holders.len >= 256 || index.next >= 2147483647 {
		return error(unavailable)
	}
	v := d.load(false)!
	mut reader := &DockReader{ actor: actor, session: session }
	reader.refresh(v, v.access_revision)!
	if !host.signed_action(actor, 'sessionGrants') || thing_cancelled(ctx) {
		return error(unavailable)
	}
	index.next++
	index.holders[index.next] = reader
	return SessionWatch{d, index.next}
}

pub fn (w SessionWatch) close() {
	d := w.directory
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.docks
	index.holders.delete(w.id)
}

// Count actual recomputations after attachment, including a final denial.
// This diagnostic is available only on the trusted test handle.
pub fn (t TestThings) session_refreshes() i64 {
	d := t.service.directory or { return 0 }
	d.gate.lock()
	defer { d.gate.unlock() }
	return d.docks.reads
}

pub fn (w SessionWatch) poll(ctx context.Context) ![]SessionGrant {
	d := w.directory
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	mut index := d.docks
	mut reader := index.holders[w.id] or { return error(unavailable) }
	v := d.load(false)!
	if reader.needed(v, false, false) {
		index.reads++
		reader.refresh(v, v.access_revision) or {
			index.holders.delete(w.id)
			return error(unavailable)
		}
	}
	if !host.signed_action(reader.actor, 'sessionGrants') {
		index.holders.delete(w.id)
		return error(unavailable)
	}
	if thing_cancelled(ctx) || !host.live() { return error(unavailable) }
	return reader.rows.clone()
}

fn (r &DockReader) needed(v &PeopleView, party bool, tree bool) bool {
	timer := v.now < r.now || (r.deadline != 0 && v.now >= r.deadline)
	return contracts.watch_refresh(r.revision != v.access_revision, party, tree, timer)
}

fn (mut r DockReader) refresh(v &PeopleView, revision int) ! {
	p := v.group_projection(r.actor)!
	r.rows = v.session_rows(p, r.session)!
	r.revision = revision
	r.now = v.now
	r.parties = [p.own, 'agent/' + r.session]
	r.parties << p.groups
	r.deadline = 0
	for key, doc in v.docs {
		if !key.starts_with('elevation/') && !key.starts_with('detached/') { continue }
		row := doc.as_map()
		if key.starts_with('detached/') {
			if str_field(row, 'session') != r.session { continue }
		} else if thing_key(field(row, 'party'), true)! !in r.parties {
			continue
		}
		// A returning clock may cross the start as well as the end.
		for at in ['grantedAt', 'until'] {
			stamp := people_time(field(row, at))!
			if stamp > v.now && (r.deadline == 0 || stamp < r.deadline) { r.deadline = stamp }
		}
	}
}

// Commit notifications carry the changed parties, never a caller supplied
// filter. A rename or a changed boundary can affect every visible name.
fn (d &PeopleDirectory) advance_docks(v &PeopleView, changes GroupChanges) {
	mut index := d.docks
	for id in index.holders.keys() {
		mut reader := index.holders[id] or { continue }
		if !d.host.signed_action(reader.actor, 'sessionGrants') {
			index.holders.delete(id)
			continue
		}
		party := reader.parties.any(it in changes.parties)
		if reader.needed(v, party, changes.tree || changes.lines.len != 0 || changes.names) {
			index.reads++
			reader.refresh(v, v.before.revision + 1) or { index.holders.delete(id) }
		} else {
			reader.revision = v.before.revision + 1
		}
	}
}
