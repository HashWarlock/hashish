module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, sorted_keys, str_field }
import json2
import sync

// One row per source. The member sheet joins these rows by person.
@[heap]
pub struct GroupMember {
pub:
	person    string
	name      string
	source    string
	removable bool
}

pub struct GroupState {
pub:
	group      string
	name       string
	managed_by string
	can_change bool
	members    []GroupMember
}

pub struct GroupUpdate {
pub:
	changed bool
	state   GroupState
	// Immutable named rows remain identical across polls until their data changes.
	rows    []&GroupMember
	rebuilt int
}

@[heap]
struct GroupSession {
	things TestThings
	actor  Actor
	group  string
	gate   &sync.Mutex = sync.new_mutex()
mut:
	closed   bool
	observed string
	cache    map[string]&GroupMember
}

@[noinit]
pub struct HeldGroup {
	session &GroupSession
}

// Attach once to a running test host. The first admission does not
// authorize a later operation. The host rechecks the current directory.
pub fn (t TestThings) hold_group(header string, id string, ctx context.Context) !HeldGroup {
	actor := t.group_identity(header)!
	if t.group_access(header, id, ctx)! == 'none' { return error(unavailable) }
	return HeldGroup{&GroupSession{ things: t, actor: actor, group: id }}
}

pub fn (h HeldGroup) close() {
	mut session := h.session
	session.gate.lock()
	defer { session.gate.unlock() }
	session.end()
}

fn (mut s GroupSession) end() {
	s.closed = true
	s.observed = ''
	s.cache = map[string]&GroupMember{}
}

// Poll synchronously. An unrelated commit does not change the answer.
// A denied handle is terminal. An existing caller may acquire a fresh
// one if a subsequent grant makes the group visible again.
pub fn (h HeldGroup) poll(ctx context.Context) !GroupUpdate {
	mut s := h.session
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || thing_cancelled(ctx) { return error(unavailable) }
	d := s.things.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !host.tree.intact() || !host.signed_action(s.actor, 'groupSnapshot') {
		s.end()
		return error(unavailable)
	}
	v := d.load(false)!
	access := v.access(s.actor, s.group)!
	if access == 'none' {
		s.end()
		return error(unavailable)
	}
	group := v.row('group/' + s.group)!
	name := str_field(group, 'name')
	manager := encode(field(group, 'managedBy'))
	mut next := map[string]&GroupMember{}
	mut rebuilt := 0
	for key, doc in v.docs {
		if !key.starts_with('member/' + s.group + '/') { continue }
		row := doc.as_map()
		if str_field(row, 'group') != s.group { continue }
		person := str_field(row, 'person')
		person_name := str_field(v.row('person/' + person)!, 'name')
		source := field(row, 'source')
		order := person + '/' + thing_key(source, false)!
		if prior := s.cache[order] {
			if contracts.watch_row(access != 'none', true, prior.name == person_name) {
				next[order] = prior
				continue
			}
		}
		next[order] = &GroupMember{person, person_name, encode(source), removable_member(source)}
		rebuilt++
	}
	mut rows := []&GroupMember{cap: next.len}
	mut members := []GroupMember{cap: next.len}
	for order in sorted_keys(next.keys()) {
		item := next[order]!
		rows << item
		members << *item
	}
	if thing_cancelled(ctx) { return error(unavailable) }
	identity := name + '\x00' + manager + '\x00' + access
	same := s.observed == identity && next.len == s.cache.len && rebuilt == 0
	decision := contracts.group_observation(!s.closed, host.live(),
		host.signed_action(s.actor, 'groupSnapshot'), s.observed != '', same)
	if decision == 0 {
		s.end()
		return error(unavailable)
	}
	s.observed = identity
	s.cache = next.move()
	state := GroupState{s.group, name, manager, access == 'change', members}
	return GroupUpdate{decision == 2, state, rows, rebuilt}
}

pub fn (h HeldGroup) choices(query string, ctx context.Context) ![]PagePerson {
	mut s := h.session
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || query.len > 8192 { return error(unavailable) }
	args := encode({
		'group': json2.Any(s.group)
		'query': query
	})
	raw := s.things.people_as(s.actor, 'groupChoices', args, ctx)!
	if raw == 'null' {
		s.end()
		return error(unavailable)
	}
	return json2.decode[[]PagePerson](raw, strict: true)!
}

fn (h HeldGroup) change(method string, key string, value string, ctx context.Context) ! {
	s := h.session
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed { return error(unavailable) }
	args := encode({
		'group': json2.Any(s.group)
		key:     json2.Any(value)
	})
	if s.things.people_as(s.actor, method, args, ctx)! != 'null' { return error(unavailable) }
}

pub fn (h HeldGroup) add_member(person string, ctx context.Context) ! {
	h.change('addMember', 'person', person, ctx)!
}

pub fn (h HeldGroup) remove_member(person string, ctx context.Context) ! {
	h.change('removeMember', 'person', person, ctx)!
}

pub fn (h HeldGroup) rename(name string, ctx context.Context) ! {
	h.change('renameGroup', 'name', name, ctx)!
}

// Delete from the workspace so the answer survives the loss of a
// group-held Admin role. Existing group handles subsequently deny.
pub fn (t TestThings) remove_group(header string, workspace string, group string, ctx context.Context) ! {
	args := encode({
		'workspace': json2.Any(workspace)
		'group':     group
	})
	if t.people_call(header, 'removeGroup', args, ctx)! != 'null' { return error(unavailable) }
}
