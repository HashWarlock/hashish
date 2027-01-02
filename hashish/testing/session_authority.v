module testing

import hashish.internal.contracts
import hashish.internal.roomroles
import json2

const session_agent_kind = 'pi.sessions.agent'
const agent_tick_names = ['read', 'send', 'stop', 'configure', 'archive', 'spawn']

fn (mut v PeopleView) install_session_agent(session string) ! {
	id := v.new_id()!
	v.put_session(session, SessionRecord{agent: id})
	v.docs['thing/' + id] = json2.Any({
		'thing':     json2.Any(id)
		'kind':      session_agent_kind
		'workspace': session
		'name':      'Agent'
		'fixed':     true
		'by':        {
			'kind':   json2.Any('plugin')
			'plugin': 'pi.sessions'
		}
		'madeAt':    v.now
	})
}

fn (v &PeopleView) agent_answer(session string, agent string, caller string, generation i64) !SessionAccess {
	worker := caller.starts_with('worker:')
	id := caller.all_after(':')
	if (!worker && !caller.starts_with('person:')) || !label(id) || agent == ''
		|| (!worker && 'person/' + id !in v.docs) || (worker && !v.live_request_session(id)) {
		return SessionAccess{}
	}
	party := if worker { v.project_party('agent/' + id)! } else { v.roles_for(id)! }
	rank := roomroles.ranks.index(v.on_item(party, session, agent)!.role)
	if !contracts.session_agent_answer(!v.session_absent && v.live_request_session(session),
		v.row_kind(agent) == session_agent_kind, int(v.item_home(agent) != session), rank) {
		return SessionAccess{}
	}
	mut ticks := []string{}
	for i, name in agent_tick_names {
		if contracts.session_agent_tick(rank, i + 1, worker) { ticks << name }
	}
	ticks.sort()
	return SessionAccess{generation, agent, ticks, false}
}

// Expand the named methods implied by the agent contract. A current
// admission is still required when a client invokes any of them.
pub fn (answer SessionAccess) agent_members() []string {
	if answer.generation <= 0 || answer.agent_thing == '' || 'read' !in answer.ticks {
		return []string{}
	}
	mut members := answer.ticks.clone()
	if 'archive' in members { members << 'archiveAgent' }
	if 'configure' in members {
		members << ['moveLocation', 'setCompaction', 'setMain', 'setModel']
	}
	if 'spawn' in members { members << ['addAgent', 'setTools'] }
	members.sort()
	return members
}

// Resolve against the latest committed directory under its writer lock.
// No worker is contacted. Losing the session kind and reinstalling it
// also invalidates previously returned answers.
fn (d &PeopleDirectory) session_answer(actor Actor, session string, caller string) !SessionAccess {
	d.gate.lock()
	defer { d.gate.unlock() }
	return d.read_session(actor, session, caller)!
}

fn (d &PeopleDirectory) read_session(actor Actor, session string, caller string) !SessionAccess {
	if !session_name(session) || d.registry.closed || !d.host.tree.intact()
		|| !d.host.live() || (actor.kind != 'server' && !d.host.signed_action(actor, 'sessionGrants')) {
		return error(unavailable)
	}
	kind := if actor.kind == 'server' {
		3
	} else if actor.kind == 'worker' {
		2
	} else {
		1
	}
	if !contracts.session_inquiry(kind, caller == 'person:' + actor.id, session == actor.id) {
		return error('forbidden')
	}
	settings := d.settings
	v := PeopleView{ locks: d.settings.locks, config: d.config, now: d.config.clock()!, docs: settings.cache, session_absent: settings.session_absent }
	answer := d.current_session(v, session, caller)
	if mut reader := d.readers.views[session + '/' + caller] {
		return reader.observe(answer)
	}
	return answer
}

// A person can ask about themselves. A signed worker can resolve a caller
// only for its own session. The returned value is a snapshot, not a lease.
pub fn (t TestThings) session_access(header string, session string, caller string) !SessionAccess {
	actor := t.group_identity(header)!
	d := t.service.directory or { return error(unavailable) }
	return d.session_answer(actor, session, caller)!
}

// The server's own lookup never accepts a principal from the wire.
pub fn (t TestThings) server_session_access(session string, caller string) !SessionAccess {
	d := t.service.directory or { return error(unavailable) }
	return d.session_answer(Actor{ kind: 'server' }, session, caller)!
}

// Route only through this directory and the authenticated socket. The
// directory can be reused by multiple client connections and page mounts.
pub fn (t TestThings) session_route(session string, objects []SessionObject) !SessionRoute {
	d := t.service.directory or { return error(unavailable) }
	if !session_name(session) { return error(unavailable) }
	return SessionRoute{
		directory: d
		session:   session
		objects:   objects.clone()
		access:    fn [d, session] (actor Actor) SessionAccess {
			return d.session_answer(actor, session, 'person:' + actor.id) or { SessionAccess{} }
		}
	}
}
