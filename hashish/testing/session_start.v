module testing

import encoding.utf8
import hashish.internal.contracts

// inherit uses the host's preset. device deliberately skips it.
pub struct SessionChoice {
pub:
	kind    string = 'inherit'
	machine string
	folder  string
}

pub struct MachineQuery {
pub:
	parent  string
	machine string
	actor   Actor
}

pub struct MachineAnswer {
pub:
	present  bool
	use      bool
	work     bool
	revision int
}

pub struct SessionPlacement {
pub:
	query   MachineQuery
	session string
	scratch bool
	typed   string
}

// An empty result means there is no connector. Connect and filesystem
// failures must return errors. A placed folder must remain the same
// directory on the same machine through worker initialization.
pub struct PlacedFolder {
pub:
	folder string
	intact ?fn () bool
}

pub struct SessionMachines {
pub:
	parent string
	device string
	preset SessionChoice
	server_code bool
	answer fn (MachineQuery) !MachineAnswer @[required]
	place fn (SessionPlacement) !PlacedFolder @[required]
}

struct PreparedStart {
	location ?SessionLocation
	confirm fn () bool @[required]
}

fn (c SessionChoice) valid(preset bool) bool {
	if c.kind in ['inherit', 'device'] {
		return c.folder == '' && c.machine == '' && (!preset || c.kind == 'inherit')
	}
	if !label(c.machine) { return false }
	if c.kind == 'scratch' { return c.folder == '' }
	if c.kind != 'folder' { return false }
	if preset { return SessionLocation{c.machine, c.folder}.valid() }
	return c.folder.len in 1 .. 4097 && !c.folder.contains_u8(0) && utf8.validate_str(c.folder)
		&& (full_on_machine(c.folder, false) || full_on_machine(c.folder, true))
}

fn (a MachineAnswer) allows(tick int, explicit bool) bool {
	return contracts.session_start_access(tick, explicit, a.present, a.use, a.work)
}

fn (m SessionMachines) lookup(q MachineQuery, tick int, explicit bool) !MachineAnswer {
	if tick == 0 && explicit { return MachineAnswer{ revision: 1 } }
	answer := m.answer(q) or { return error(unavailable) }
	if answer.present && answer.revision < 1 { return error(unavailable) }
	return answer
}

fn (m SessionMachines) resolve(choice SessionChoice, q MachineQuery, id string, explicit bool) !PlacedFolder {
	if choice.kind == 'folder' && !explicit {
		// A preset is already placed by the trusted host. No connector call.
		return PlacedFolder{choice.folder, fn () bool { return true }}
	}
	return m.place(SessionPlacement{q, id, choice.kind == 'scratch', choice.folder})!
}

fn (server Host) prepare_session(opts HarnessOptions, id string) !PreparedStart {
	choice := opts.start
	if !choice.valid(false) { return error(unavailable) }
	m := server.instance.plan.machines or {
		if choice.kind != 'inherit' || opts.bearer != '' { return error(unavailable) }
		return PreparedStart{opts.location, fn [server] () bool { return server.instance.live() }}
	}
	if opts.location != none || !label(m.parent) || !m.preset.valid(true)
		|| (m.device != '' && !label(m.device)) || (m.server_code && opts.bearer != '') {
		return error(unavailable)
	}
	bearer := opts.bearer
	actor := if m.server_code {
		Actor{kind: 'server'}
	} else {
		server.authenticate(bearer) or { return error(unavailable) }
	}
	tick := match actor.kind {
		'person' { 1 }
		'worker' { 2 }
		'server' { 0 }
		else { return error(unavailable) }
	}
	active := fn [server, actor, bearer] () bool {
		if actor.kind == 'server' { return server.instance.live() }
		current := server.authenticate(bearer) or { return false }
		return current == actor
	}
	explicit := choice.kind in ['folder', 'scratch']
	mut choices := []SessionChoice{}
	if explicit {
		choices << choice
	} else {
		if choice.kind == 'inherit' && m.preset.kind != 'inherit' { choices << m.preset }
		if m.device != '' { choices << SessionChoice{'scratch', m.device, ''} }
	}
	for candidate in choices {
		q := MachineQuery{m.parent, candidate.machine, actor}
		if !active() { return error(unavailable) }
		answer := m.lookup(q, tick, explicit)!
		allowed := answer.allows(tick, explicit)
		mut failed := false
		mut placed := PlacedFolder{}
		if allowed {
			placed = m.resolve(candidate, q, id, explicit) or {
				failed = true
				PlacedFolder{}
			}
		}
		location := SessionLocation{q.machine, placed.folder}
		found := placed.folder != '' || placed.intact != none
		failed = failed || (found && (!location.valid() || placed.intact == none))
			|| (allowed && !found && candidate.kind == 'folder')
		match contracts.session_start_result(explicit, allowed, found, failed) {
			1 { continue }
			2 {}
			else { return error(unavailable) }
		}
		intact := placed.intact or { return error(unavailable) }
		return PreparedStart{location, fn [active, intact, m, q, tick, explicit, answer] () bool {
			if !active() { return false }
			current := m.lookup(q, tick, explicit) or { return false }
			allowed := current.allows(tick, explicit) && current.revision == answer.revision
			ok := allowed && intact()
			return contracts.session_start_commit(active(), ok, allowed,
				answer.revision, current.revision)
		}}
	}
	return PreparedStart{none, active}
}
