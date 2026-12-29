module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, sorted_keys }
import hashish.internal.roomroles
import json2

@[noinit]
pub struct ScopeWatch {
	directory &PeopleDirectory
	id        int
}

pub struct ScopeUpdate {
pub:
	role    string
	changes []string
	walks   int
}

@[heap]
struct ScopeReader {
	actor Actor
	at    string
mut:
	parties  []string
	path     []string
	role     string
	timed    bool
	now      i64
	revision int
	changes  []string
	walks    int
}

pub fn (t TestThings) watch_scope(header string, at string, ctx context.Context) !ScopeWatch {
	actor := t.group_identity(header)!
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.docks
	if d.registry.closed || !host.tree.intact() || thing_cancelled(ctx) || index.scopes.len >= 256 || index.next >= 2147483647 {
		return error(unavailable)
	}
	v := d.load(false)!
	mut reader := &ScopeReader{ actor: actor, at: at }
	reader.refresh(v, v.before.revision)!
	if !host.signed_action(actor, 'scopeAccess') || thing_cancelled(ctx) {
		return error(unavailable)
	}
	index.next++
	index.scopes[index.next] = reader
	return ScopeWatch{d, index.next}
}

pub fn (w ScopeWatch) close() {
	d := w.directory
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.docks
	index.scopes.delete(w.id)
}

pub fn (w ScopeWatch) poll(ctx context.Context) !ScopeUpdate {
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
	mut reader := index.scopes[w.id] or { return error(unavailable) }
	v := d.load(false)!
	if contracts.watch_refresh(reader.revision != v.before.revision, false, false, reader.timed && reader.now != v.now) {
		reader.refresh(v, v.before.revision) or {
			index.scopes.delete(w.id)
			return error(unavailable)
		}
	}
	if !host.signed_action(reader.actor, 'scopeAccess') {
		index.scopes.delete(w.id)
		return error(unavailable)
	}
	if !host.live() || thing_cancelled(ctx) { return error(unavailable) }
	update := ScopeUpdate{reader.role, reader.changes.clone(), reader.walks}
	reader.walks = 0
	reader.changes.clear()
	return update
}

fn (mut r ScopeReader) refresh(v &PeopleView, revision int) ! {
	p := v.group_projection(r.actor)!
	walk := v.walk(r.at)!
	role := roomroles.decide(p.own, p.groups, walk, p.grants)!.role
	if role == 'none' || r.walks == 2147483647 { return error(unavailable) }
	action := contracts.watch_event(true, true, r.role != '' && r.role != role, r.changes.len)
	if action == 0 { return error(unavailable) }
	if action == 2 { r.changes << role }
	r.role = role
	r.walks++
	r.path = walk.map(it.at)
	r.parties = [p.own]
	r.parties << p.groups
	r.timed = false
	for at in r.path {
		for party in r.parties {
			if elevation_key(at, party) in v.docs { r.timed = true }
		}
	}
	r.now = v.now
	r.revision = revision
}

fn (d &PeopleDirectory) advance_scopes(v &PeopleView, change GroupChanges) {
	mut index := d.docks
	for id in index.scopes.keys() {
		mut reader := index.scopes[id] or { continue }
		if !d.host.signed_action(reader.actor, 'scopeAccess') {
			index.scopes.delete(id)
			continue
		}
		party := reader.parties.any(it in change.parties)
		tree := change.tree || reader.path.any(it in change.lines)
		affected := change.members || reader.path.any(it in change.places)
		if contracts.watch_refresh(reader.revision != v.before.revision, party && affected, tree, reader.timed && reader.now != v.now) {
			reader.refresh(v, v.before.revision + 1) or { index.scopes.delete(id) }
		} else {
			reader.revision = v.before.revision + 1
		}
	}
}

// Offer sites where this actor has a live grant and is actually present.
// Sort by the complete root-first path as the picker does.
pub fn (t TestThings) offered_workspaces(header string, ctx context.Context) ![]string {
	data := t.people_as(t.group_identity(header)!, 'offeredWorkspaces', '{}', ctx)!
	return json2.decode[[]string](data, strict: true)!
}

fn (v &PeopleView) offered_sites(actor Actor) !string {
	p := v.group_projection(actor)!
	mut sites := map[string]string{}
	for grant in p.grants {
		if (grant.party != p.own && grant.party !in p.groups) || (!grant.elevated && grant.role == 'none') || !v.live_place(grant.at) {
			continue
		}
		walk := v.walk(grant.at)!
		if roomroles.decide(p.own, p.groups, walk, p.grants)!.role == 'none' { continue }
		sites[walk.map(it.at).reverse().join('/') + '/'] = grant.at
	}
	return encode(json2.Any(sorted_keys(sites.keys()).map(json2.Any(sites[it]))))
}
