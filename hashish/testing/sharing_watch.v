module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, sorted_keys, str_field }
import hashish.internal.nativeicu
import hashish.internal.roomroles
import json2

struct ShareQuery {
	at        string
	on        string
	leaving   bool
	inherited string
}

struct ShareRecord {
	wire    string
	key     string
	unnamed bool
	name    []u16
	named   []string
}

@[heap]
struct ShareWatch {
	actor Actor
	q     ShareQuery
mut:
	serial     u64
	generation u64
	epoch      u64
	last       i64
	reset      bool = true
	grants     []roomroles.Grant
	cache      map[string]ShareRecord
	dirty      map[string]bool
	value      string = 'null'
	full       int
	patch      int
	reads      int
}

@[noinit]
pub struct ShareSubscription {
	d  &PeopleDirectory
	id int
}

// Rows are ordered by party key. Page contains those keys in display
// order. Value holds the inherited role or JSON null.
pub struct ShareListing {
pub:
	rows  []string
	page  []string
	value string = 'null'
}

pub fn (t TestThings) watch_share(header string, at string, thing string, ctx context.Context) !ShareSubscription {
	return t.start_share(header, ShareQuery{ at: if at == '' { t.pi } else { at }, on: thing }, ctx)!
}

pub fn (t TestThings) watch_private(header string, at string, ctx context.Context) !ShareSubscription {
	return t.start_share(header, ShareQuery{ at: if at == '' { t.pi } else { at }, leaving: true }, ctx)!
}

pub fn (t TestThings) watch_inherited(header string, at string, thing string, party string, ctx context.Context) !ShareSubscription {
	if party.all_before('/') !in ['agent', 'person', 'group'] || !label(party.all_after('/')) || !party.contains('/') {
		return error(unavailable)
	}
	return t.start_share(header, ShareQuery{ at: if at == '' { t.pi } else { at }, on: thing, inherited: party }, ctx)!
}

fn (v &PeopleView) admit_sharing(q ShareQuery, p PeopleRoles, worker bool) !(int, ReadShare) {
	walk := v.walk(q.at)!
	role := roomroles.decide(p.own, p.groups, walk, p.grants)!.role
	manager := role == 'admin'
	available := role != 'none' && q.on != '' && v.available_item(q.at, q.on)
	mut entered := false
	mut shares := false
	if available {
		level := roomroles.ranks.index(v.on_item(p, q.at, q.on)!.role)
		ticks, known_kind := v.policy_ticks(v.row_kind(q.on), level, worker)
		entered = known_kind && ticks.len > 0
		shares = known_kind && v.share_item(p, q.at, q.on)!
	}
	mode := contracts.sharing_admit(role != 'none', q.leaving || q.inherited != '', manager, q.on != '', available, entered, shares)
	return mode, ReadShare{ at: q.at, walk: walk, manager: manager }
}

fn (t TestThings) start_share(header string, q ShareQuery, ctx context.Context) !ShareSubscription {
	if !label(q.at) || (q.on != '' && !directory_id(q.on) && !derived_thing(q.on)) {
		return error(unavailable)
	}
	actor := t.group_identity(header)!
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.observers
	if index.next >= 2147483647 || index.readers.len + index.items.len + index.shares.len >= 256 {
		return error(unavailable)
	}
	v := d.observer_view(ctx)!
	p := v.group_projection(actor)!
	mode, _ := v.admit_sharing(q, p, actor.kind == 'worker')!
	if mode == 0 { return error(unavailable) }
	d.check_observer(v, p, actor, ctx)!
	index.next++
	index.shares[index.next] = &ShareWatch{ actor: actor, q: q }
	return ShareSubscription{d, index.next}
}

pub fn (s ShareSubscription) close() {
	s.d.gate.lock()
	defer { s.d.gate.unlock() }
	mut index := s.d.observers
	index.shares.delete(s.id)
}

fn (mut w ShareWatch) update_share(v &PeopleView, r ReadShare, key string) ! {
	w.reads++
	entry := if w.q.leaving { v.leaving_entry(r, key)! } else { v.share_entry(r, key)! }
	if entry.row.len == 0 {
		w.cache.delete(key)
		return
	}
	w.cache[key] = ShareRecord{encode(entry.row), key, field(entry.row, 'unnamed') == json2.Any(true), nativeicu.folded_name(str_field(entry.row, 'name'))!, entry.named}
}

fn compare_share_page(a &ShareRecord, b &ShareRecord) int {
	if a.unnamed != b.unnamed { return if a.unnamed { 1 } else { -1 } }
	name := compare_party_text(a.name, b.name)
	if name != 0 { return name }
	if a.key == b.key { return 0 }
	return if a.key < b.key { -1 } else { 1 }
}

fn (w &ShareWatch) share_snapshot() ShareListing {
	mut ordered := []ShareRecord{}
	for key in sorted_keys(w.cache.keys()) { ordered << w.cache[key] }
	rows := ordered.map(it.wire)
	ordered.sort_with_compare(compare_share_page)
	return ShareListing{rows, ordered.map(it.key), w.value}
}

fn (mut w ShareWatch) apply_share(v &PeopleView, r ReadShare, mode int) ! {
	if mode == 4 {
		w.full++
		w.cache.clear()
		if w.q.inherited != '' {
			w.value = r.inherited(w.q.inherited)!
		} else {
			for key in r.keys() { w.update_share(v, r, key)! }
		}
	} else {
		w.patch++
		for key in w.dirty.keys() { w.update_share(v, r, key)! }
	}
}

pub fn (s ShareSubscription) read(ctx context.Context) !ShareListing {
	d := s.d
	d.gate.lock()
	defer { d.gate.unlock() }
	mut w := d.observers.shares[s.id] or { return error(unavailable) }
	v := d.observer_view(ctx)!
	p := v.group_projection(w.actor)!
	admit, base := v.admit_sharing(w.q, p, w.actor.kind == 'worker')!
	mut grants := p.grants.clone()
	grants.sort_with_compare(compare_item_grants)
	reset := w.reset || w.serial != d.settings.serial || w.generation != d.settings.generation || w.epoch != d.settings.restore_epoch
	mode := contracts.sharing_refresh(v.now >= w.last && d.host.signed_action(w.actor, 'scopeAccess'), admit, reset, w.grants != grants, w.dirty.len != 0)
	// Any failed read forces a clean computation before serving data again.
	w.reset = true
	if mode == 0 { return error(unavailable) }
	if mode == 1 {
		// An inaccessible item produces a newly computed empty list.
		// Count that whole request, never a hit on previous rows.
		w.full++
		w.cache.clear()
		w.value = 'null'
		d.check_observer(v, p, w.actor, ctx)!
		return ShareListing{}
	}
	if mode >= 3 {
		r := v.sharing_scope(w.actor, p, base.walk, w.q.at, w.q.on, base.manager)
		w.apply_share(v, r, mode)!
	}
	answer := w.share_snapshot()
	d.check_observer(v, p, w.actor, ctx)!
	w.serial = d.settings.serial
	w.epoch = d.settings.restore_epoch
	w.generation = d.settings.generation
	w.grants = grants
	w.last = v.now
	w.dirty.clear()
	w.reset = false
	return answer
}

// Keep dependencies on the raw setter even while its name is hidden.
// A membership or grant change can change the setter with identical JSON.
fn (mut w ShareWatch) route_share(v &PeopleView, key string) {
	typ := key.all_before('/')
	id := key.all_after('/')
	mut structural := typ in ['role', 'elevation', 'member', 'private', 'archive', 'removed']
	if typ in ['thing', 'switch', 'hidden'] && w.q.on != '' {
		structural = id == w.q.on || id.ends_with('/' + w.q.on)
	}
	labelled := typ in ['person', 'group', 'workspace']
	if labelled && typ != 'person' {
		old := v.before.docs[key] or {
			w.reset = true
			return
		}
		doc := v.docs[key] or {
			w.reset = true
			return
		}
		property := match typ {
			'workspace' { 'parent' }
			else { 'managedBy' }
		}
		structural = field(old.as_map(), property) != field(doc.as_map(), property)
	}
	if contracts.sharing_route(structural, false, false, false) == 2 {
		w.reset = true
		return
	}
	if !labelled { return }
	party := if typ == 'workspace' { 'agent/' + id } else { key }
	for target, row in w.cache {
		if contracts.sharing_route(false, true, target == party, party in row.named) == 1 {
			w.dirty[target] = true
		}
	}
}

fn (d &PeopleDirectory) route_shares(v &PeopleView, put map[string]json2.Any, removed []string) {
	mut index := d.observers
	if index.shares.len == 0 { return }
	mut keys := put.keys()
	keys << removed
	for n in index.shares.keys() {
		mut w := index.shares[n] or { continue }
		if !d.host.signed_action(w.actor, 'scopeAccess') {
			index.shares.delete(n)
			continue
		}
		if w.serial + 1 != d.settings.serial { w.reset = true }
		w.serial = d.settings.serial
		for key in keys {
			if w.reset { break }
			w.route_share(v, key)
		}
	}
}
