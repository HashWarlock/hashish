module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, sha }
import json2
import sync

// One row per source. The member sheet joins these rows by person.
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
}

@[noinit]
pub struct HeldGroup {
	session &GroupSession
}

// Attach once to a running test host. The first admission does not
// authorize a later operation. The host rechecks the current directory.
pub fn (t TestThings) hold_group(header string, id string, ctx context.Context) !HeldGroup {
	actor := t.people_identity(header)!
	if t.group_access(header, id, ctx)! == 'none' { return error(unavailable) }
	return HeldGroup{&GroupSession{ things: t, actor: actor, group: id }}
}

pub fn (h HeldGroup) close() {
	mut session := h.session
	session.gate.lock()
	defer { session.gate.unlock() }
	session.closed = true
	session.observed = ''
}

// Poll synchronously. An unrelated commit does not change the answer.
// A denied handle is terminal. An existing caller may acquire a fresh
// one if a subsequent grant makes the group visible again.
pub fn (h HeldGroup) poll(ctx context.Context) !GroupUpdate {
	mut s := h.session
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || thing_cancelled(ctx) { return error(unavailable) }
	raw := s.things.people_as(s.actor, 'groupSnapshot', encode({
		'group': json2.Any(s.group)
	}), ctx)!
	fingerprint := sha(raw)
	decision := contracts.group_observation(!s.closed, s.things.instance.live(), raw != 'null',
		s.observed != '', s.observed == fingerprint)
	if decision == 0 {
		s.closed = true
		s.observed = ''
		return error(unavailable)
	}
	state := json2.decode[GroupState](raw, strict: true)!
	if state.group != s.group || !directory_name(state.name) { return error(unavailable) }
	s.observed = fingerprint
	return GroupUpdate{decision == 2, state}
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
		s.closed = true
		s.observed = ''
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
