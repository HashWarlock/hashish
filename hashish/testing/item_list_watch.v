module testing

import context
import hashish.internal.contracts
import hashish.internal.model { str_field }
import json2

// Directory gate protects both the route index and the row cache. A
// subscription holds a signed session identity, never the original token.
@[heap]
struct ItemWatch {
	actor Actor
	query ItemQuery
mut:
	serial     u64
	generation u64
	epoch      u64
	last       i64
	scope      ItemScope
	reset      bool = true
	dirty      map[string]bool
	cache      map[string]OrderedItem
	full       int
	patch      int
	reads      int
}

@[noinit]
pub struct ItemSubscription {
	d  &PeopleDirectory
	id int
}

pub fn (t TestThings) watch_items(header string, at string, filter ItemFilter, ctx context.Context) !ItemSubscription {
	if filter.from !in ['', 'here', 'above'] || (filter.kind != '' && !make_kind_name(filter.kind)) {
		return error(unavailable)
	}
	return t.start_items(header, ItemQuery{ at: if at == '' { t.pi } else { at }, filter: filter }, ctx)!
}

// Unlike a list, a single location may be opened through an item-only
// grant. No workspace details are returned unless that check succeeds.
pub fn (t TestThings) watch_location(header string, at string, thing string, under string, ctx context.Context) !ItemSubscription {
	if !directory_id(thing) && !derived_thing(thing) { return error(unavailable) }
	return t.start_items(header, ItemQuery{if at == '' { t.pi } else { at }, ItemFilter{ management: true }, thing, under}, ctx)!
}

fn (t TestThings) start_items(header string, q ItemQuery, ctx context.Context) !ItemSubscription {
	if !label(q.at) || (q.under != '' && !label(q.under)) { return error(unavailable) }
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
	if q.thing == '' && !v.item_scope(q, p, actor.kind == 'worker')!.r.right(1) {
		return error(unavailable)
	}
	d.check_observer(v, p, actor, ctx)!
	index.next++
	index.items[index.next] = &ItemWatch{ actor: actor, query: q }
	return ItemSubscription{d, index.next}
}

pub fn (s ItemSubscription) close() {
	s.d.gate.lock()
	defer { s.d.gate.unlock() }
	mut index := s.d.observers
	index.items.delete(s.id)
}

fn (mut w ItemWatch) update(v &PeopleView, scope ItemScope, id string) ! {
	w.reads++
	entry := v.list_item(scope, id)!
	if entry.placement == 0 {
		w.cache.delete(id)
	} else {
		w.cache[id] = entry
	}
}

fn (mut w ItemWatch) rebuild(v &PeopleView, scope ItemScope) ! {
	w.cache.clear()
	w.full++
	if w.query.thing != '' {
		w.update(v, scope, w.query.thing)!
		return
	}
	for key, _ in v.docs {
		if !key.starts_with('thing/') { continue }
		id := key.all_after('/')
		if scope.steps.any(it.at == v.item_home(id)) { w.update(v, scope, id)! }
	}
}

pub fn (s ItemSubscription) read(ctx context.Context) !ItemListing {
	d := s.d
	d.gate.lock()
	defer { d.gate.unlock() }
	mut w := d.observers.items[s.id] or { return error(unavailable) }
	base := d.observer_view(ctx)!
	v := PeopleView{ ...base, boards_absent: d.settings.boards_absent }
	p := v.group_projection(w.actor)!
	scope := v.item_scope(w.query, p, w.actor.kind == 'worker') or {
		if w.query.thing == '' { return error(unavailable) }
		d.check_observer(v, p, w.actor, ctx)!
		w.reset = true
		return ItemListing{ placement: 'denied' }
	}
	reset := w.reset || w.serial != d.settings.serial || w.epoch != d.settings.restore_epoch
		|| w.generation != d.settings.generation
	mode := contracts.list_refresh(v.now >= w.last && d.host.signed_action(w.actor, 'scopeAccess'),
		w.query.thing != '' || scope.r.right(1), reset, scope != w.scope, w.dirty.len > 0)
	if mode == 0 { return error(unavailable) }
	// If evaluation or the second authorization fails, invalidate partially
	// filled results. No data escapes before the final session/time check.
	w.reset = true
	if mode == 3 {
		w.rebuild(v, scope)!
	} else if mode == 2 {
		for id, _ in w.dirty { w.update(v, scope, id)! }
		w.patch++
	}
	answer := scope.snapshot(w.cache)
	d.check_observer(v, p, w.actor, ctx)!
	w.serial = d.settings.serial
	w.epoch = d.settings.restore_epoch
	w.generation = d.settings.generation
	w.scope = scope
	w.last = v.now
	w.dirty.clear()
	w.reset = false
	return answer
}

// Observe committed revisions only. A rename touches its own row.
// Insertions and moves can change override inheritance across a list.
// Both homes matter for a move, including moves out of this branch.
fn (d &PeopleDirectory) route_items(v &PeopleView, put map[string]json2.Any, removed []string) {
	mut index := d.observers
	if index.items.len == 0 { return }
	mut keys := put.keys()
	keys << removed
	for n in index.items.keys() {
		mut w := index.items[n] or { continue }
		if !d.host.signed_action(w.actor, 'scopeAccess') {
			index.items.delete(n)
			continue
		}
		if w.serial + 1 != d.settings.serial { w.reset = true }
		w.serial = d.settings.serial
		if w.reset { continue }
		for key in keys {
			typ := key.all_before('/')
			if typ !in ['thing', 'switch', 'hidden', 'archive', 'removed', 'private', 'workspace'] {
				continue
			}
			id := key.all_after('/')
			mut affects := false
			mut shape := true
			if typ == 'thing' {
				home := v.item_home(id)
				previous := if doc := v.before.docs[key] {
					str_field(doc.as_map(), 'workspace')
				} else {
					''
				}
				shape = home != previous
				affects = w.scope.steps.any(it.at == home || it.at == previous)
			}
			relevant := w.query.thing == '' || id == w.query.thing
			structural := typ != 'thing' && w.scope.steps.any(it.at == id.all_before('/'))
			match contracts.list_route(structural, affects, relevant, shape) {
				1 { w.dirty[id] = true }
				2 { w.reset = true }
				else {}
			}
			if w.reset { break }
		}
	}
}
