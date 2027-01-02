module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.roomroles
import json2

// A subscription carries only a signal. Resolve private values with the
// signed reader against the latest snapshot, including after revocation.
@[heap]
struct WorkspaceListener {
	actor  Actor
	at     string
	source string
	key    string
	wake   chan bool = chan bool{cap: 1}
}

@[heap]
struct WorkspacePaths {
mut:
	refs   int
	places map[string]bool
	groups []string
	grants []roomroles.Grant
}

@[heap]
struct WorkspaceObservers {
mut:
	next    int
	builds  i64
	readers map[int]&WorkspaceListener
	items   map[int]&ItemWatch
	shares  map[int]&ShareWatch
	paths   map[string]&WorkspacePaths
}

pub struct WorkspaceCounts {
pub:
	attachments int
	views       int
	paths       int
	builds      i64
}

// Available only to the trusted fixture. Counts never identify a viewer.
pub fn (t TestThings) workspace_counts() WorkspaceCounts {
	d := t.service.directory or { return WorkspaceCounts{} }
	d.gate.lock()
	defer { d.gate.unlock() }
	index := d.observers
	mut views := map[string]bool{}
	for _, r in index.readers {
		if r.source in ['children', 'selection'] {
			views[r.key + '/' + r.source + '/' + r.at] = true
		}
	}
	return WorkspaceCounts{index.readers.len, views.len, index.paths.len, index.builds}
}

@[heap; noinit]
pub struct WorkspaceSubscription {
	store     TestThings
	directory &PeopleDirectory
	id        int
	wake      chan bool
pub:
	detach fn () = fn () {}
}

fn path_keyed(source string) bool {
	return source in ['children', 'path', 'archived', 'selection']
}

fn (mut index WorkspaceObservers) detach(id int) {
	r := index.readers[id] or { return }
	index.readers.delete(id)
	r.wake.close()
	if !path_keyed(r.source) { return }
	mut cached := index.paths[r.key] or { return }
	cached.refs--
	if cached.refs == 0 { index.paths.delete(r.key) }
}

fn (d &PeopleDirectory) end_workspace_observers() {
	mut index := d.observers
	for id in index.readers.keys() { index.detach(id) }
	index.items.clear()
	index.shares.clear()
}

fn (r &WorkspaceListener) signal() {
	select {
		r.wake <- true {
		}
		else {
		}
	}
}

pub fn (s &WorkspaceSubscription) changed() bool {
	select {
		yes := <-s.wake {
			return yes
		}
		else {
			return false
		}
	}
	return false
}

fn (d &PeopleDirectory) notify_workspace_catalog() {
	for _, reader in d.observers.readers {
		if reader.source in ['children', 'selection', 'move'] { reader.signal() }
	}
}

fn path_grants(p PeopleRoles) []roomroles.Grant {
	return p.grants.filter(it.party == p.own || it.party in p.groups)
}

// The role projection handles temporary grants reaching their deadline
// even before a sweep. Names and other parties' rows never enter this key.
fn (mut index WorkspaceObservers) paths_for(v &PeopleView, p PeopleRoles, geometry bool) !&WorkspacePaths {
	mut cached := index.paths[p.own] or { &WorkspacePaths{} }
	grants := path_grants(p)
	if contracts.watch_refresh(cached.refs == 0, cached.groups != p.groups, geometry, cached.grants != grants) {
		places := v.presence_paths(p)!
		cached.places = places.clone()
		cached.grants = grants.clone()
		cached.groups = p.groups.clone()
		index.builds++
	}
	return cached
}

fn (d &PeopleDirectory) observer_view(ctx context.Context) !PeopleView {
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	return PeopleView{ locks: d.settings.locks, config: d.config, now: d.config.clock()!, docs: d.settings.cache, extra_absent: d.settings.extra_absent }
}

fn (d &PeopleDirectory) check_observer(v &PeopleView, p PeopleRoles, actor Actor, ctx context.Context) ! {
	now := d.config.clock()!
	if !contracts.workspace_turn(d.host.signed_action(actor, 'scopeAccess'), !thing_cancelled(ctx), v.now, now) {
		return error(unavailable)
	}
	if now != v.now {
		later := PeopleView{ locks: d.settings.locks, config: d.config, now: now, docs: v.docs }
		if later.group_projection(actor)! != p { return error(unavailable) }
	}
}

// One path set per viewer. A route to a descendant only admits navigation.
// For other sources callers reread through the separately gated list APIs.
pub fn (t TestThings) attach_workspace(header string, at string, source string, ctx context.Context) !&WorkspaceSubscription {
	if source !in ['children', 'path', 'line', 'archived', 'selection', 'things', 'share', 'picker'] {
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
	workspace := if at == '' { v.config.pi } else { at }
	p := v.group_projection(actor)!
	live := v.live_place(workspace)
	here := live && roomroles.decide(p.own, p.groups, v.walk(workspace)!, p.grants)!.role != 'none'
	mut cached := &WorkspacePaths{}
	mut path := false
	if path_keyed(source) {
		cached = index.paths_for(v, p, false)!
		path = workspace in cached.places
	} else if source == 'line' && !here {
		path = workspace in v.presence_paths(p)!
	}
	status := contracts.session_visibility(live, here, path)
	if status == 0 || (status == 1 && source !in ['children', 'path', 'line']) {
		return error(unavailable)
	}
	d.check_observer(v, p, actor, ctx)!
	if path_keyed(source) {
		cached.refs++
		index.paths[p.own] = cached
	}
	index.next++
	id := index.next
	r := &WorkspaceListener{ actor: actor, at: workspace, source: source, key: p.own }
	index.readers[id] = r
	return &WorkspaceSubscription{
		store:     t
		directory: d
		id:        id
		wake:      r.wake
		detach:    fn [d, id] () {
			d.gate.lock()
			defer { d.gate.unlock() }
			mut owners := d.observers
			owners.detach(id)
		}
	}
}

pub fn (t TestThings) with_children(header string, at string, ctx context.Context, visit fn (&WorkspaceSubscription) !) ! {
	sub := t.attach_workspace(header, at, 'children', ctx)!
	defer { sub.detach() }
	visit(sub)!
}

fn (v &PeopleView) changed_geometry(keys []string) bool {
	for key in keys {
		if key.all_before('/') in ['archive', 'removed', 'private'] { return true }
		if !key.starts_with('workspace/') && !key.starts_with('thing/') { continue }
		prior := v.before.docs[key] or { continue }
		after := v.docs[key] or { return true }
		name := if key.starts_with('workspace/') { 'parent' } else { 'workspace' }
		if str_field(prior.as_map(), name) != str_field(after.as_map(), name) { return true }
	}
	return false
}

// Called after the durable publish, while the directory is locked. Update
// at most one cache per viewer and coalesce successive unread signals.
fn (d &PeopleDirectory) notify_workspace_observers(v &PeopleView, put map[string]json2.Any, removed []string) {
	mut index := d.observers
	d.route_items(v, put, removed)
	d.route_shares(v, put, removed)
	if index.readers.len == 0 { return }
	mut keys := put.keys()
	keys << removed
	changed := v.changed_geometry(keys)
	mut checked := map[string]bool{}
	for id in index.readers.keys() {
		r := index.readers[id] or { continue }
		if !d.host.signed_action(r.actor, 'scopeAccess') {
			index.detach(id)
			continue
		}
		if path_keyed(r.source) && r.key !in checked {
			p := v.group_projection(r.actor) or {
				index.detach(id)
				continue
			}
			entry := index.paths[r.key] or {
				index.detach(id)
				continue
			}
			old := entry.places.clone()
			index.paths_for(v, p, changed) or {
				index.detach(id)
				continue
			}
			checked[r.key] = old != entry.places
		}
		if checked[r.key] || r.interested(v, keys) { r.signal() }
	}
}

fn (r &WorkspaceListener) interested(v &PeopleView, keys []string) bool {
	for key in keys {
		if key.starts_with('mark/') || key.starts_with('facts/') {
			if r.source !in ['children', 'selection'] { continue }
			is_mark := key.starts_with('mark/')
			if is_mark && (r.actor.kind != 'person' || !key.starts_with('mark/' + r.actor.id + '/')) {
				continue
			}
			at := if is_mark { key.split('/')[2] } else { key.all_after('/') }
			if !v.live_place(at) || v.parent_of(at) != r.at { continue }
			access := v.scope_access(r.actor, at) or { continue }
			if access.present { return true }
			continue
		}
		if key.starts_with('workspace/') {
			if r.source == 'move' { return true }
			id := key.all_after('/')
			if id == r.at || v.parent_of(id) == r.at { return true }
			if prior := v.before.docs[key] {
				if str_field(prior.as_map(), 'parent') == r.at { return true }
			}
			continue
		}
		if key.all_before('/') in ['private', 'archive', 'removed', 'role', 'elevation', 'member',
			'person', 'thing', 'switch', 'hidden', 'opening', 'invite', 'group'] {
			return true
		}
	}
	return false
}

fn (s &WorkspaceSubscription) child_inputs(ctx context.Context) !([]WorkspaceChild, FactRead, PeopleRoles) {
	d := s.directory
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.observers
	r := index.readers[s.id] or { return error(unavailable) }
	if r.source != 'children' { return error(unavailable) }
	v := d.observer_view(ctx)!
	p := v.group_projection(r.actor)!
	paths := index.paths_for(v, p, false)!
	mut out := v.children_at(r.at, p, paths.places)!
	for i, child in out {
		mut presence := child.presence.as_map().clone()
		if str_field(presence, 'kind') != 'present' { continue }
		mut marks := map[string]json2.Any{}
		if r.actor.kind == 'person' {
			for name, decl in d.settings.marks {
				if doc := v.docs[mark_key(r.actor.id, child.workspace, name)] {
					value := field(doc.as_map(), 'value')
					if decl.spec.accepts(value) { marks[name] = thing_json(encode(value))! }
				}
			}
		}
		presence['marks'] = json2.Any(marks)
		out[i] = WorkspaceChild{ ...child, presence: json2.Any(presence) }
	}
	d.check_observer(v, p, r.actor, ctx)!
	return out, d.start_read(v), p
}

// Summary migration may run a plugin callback. Work outside the directory
// lock, then recheck the subscription, identity, clock and exact snapshot.
pub fn (s &WorkspaceSubscription) children(ctx context.Context) ![]WorkspaceChild {
	mut out, read, viewer := s.child_inputs(ctx)!
	mut ids := []string{}
	for child in out {
		if str_field(child.presence.as_map(), 'kind') == 'present' { ids << child.workspace }
	}
	if ids.len == 0 { return out }
	facts := s.store.facts_of(ids, ctx)!
	if facts.len != ids.len { return error(unavailable) }
	mut offset := 0
	for i, child in out {
		mut presence := child.presence.as_map().clone()
		if str_field(presence, 'kind') != 'present' { continue }
		row := thing_args(facts[offset])!
		if str_field(row, 'row') != child.workspace { return error(unavailable) }
		offset++
		for name in ['attention', 'touchedAt', 'summary'] { presence[name] = field(row, name) }
		out[i] = WorkspaceChild{ ...child, presence: json2.Any(presence) }
	}
	d := s.directory
	d.gate.lock()
	defer { d.gate.unlock() }
	r := d.observers.readers[s.id] or { return error(unavailable) }
	current := d.observer_view(ctx)!
	if !contracts.activity_release(read.serial == d.settings.serial, read.generation == d.settings.generation, d.host.signed_action(r.actor, 'scopeAccess'), read.opened, current.now, thing_cancelled(ctx)) {
		return error(unavailable)
	}
	if current.now != read.opened && current.group_projection(r.actor)! != viewer {
		return error(unavailable)
	}
	return out
}
