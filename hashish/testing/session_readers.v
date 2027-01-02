module testing

import hashish.internal.model { str_field }

// Under the directory writer lock, one lookup per live session and one
// tracked answer per (session, caller). No per-sign-in or bearer keys.
// Check every intervening commit so revoke + restore between socket reads
// still retires the old binding. Unrelated edits keep its generation.
@[heap]
struct SessionReaders {
mut:
	agents  map[string]string
	views   map[string]&SessionReader
	lookups i64
}

@[heap]
struct SessionReader {
	session string
	caller  string
mut:
	refs   int
	answer SessionAccess
}

fn (d &PeopleDirectory) index_session_agents(v &PeopleView) {
	mut readers := d.readers
	mut agents := map[string]string{}
	if !d.config.session_agents { return }
	for key, doc in v.docs {
		if key.starts_with('thing/') && str_field(doc.as_map(), 'kind') == session_agent_kind {
			session := str_field(doc.as_map(), 'workspace')
			id := key.all_after('/')
			if readers.agents[session] != id { readers.lookups++ }
			agents[session] = id
		}
	}
	readers.agents = agents.move()
}

fn (d &PeopleDirectory) current_session(v &PeopleView, session string, caller string) SessionAccess {
	agent := d.readers.agents[session] or { return SessionAccess{} }
	if v.session_absent || !v.live_request_session(session) { return SessionAccess{} }
	version := d.settings.kind_versions['test.session']
	if version > 2147483647 { return SessionAccess{} }
	epoch := (i64(version) << 32) + i64(d.settings.access_revision)
	return v.agent_answer(session, agent, caller, epoch) or { SessionAccess{} }
}

fn (mut r SessionReader) observe(next SessionAccess) SessionAccess {
	if r.answer.agent_thing != next.agent_thing || r.answer.ticks != next.ticks
		|| (r.answer.generation >> 32) != (next.generation >> 32) {
		r.answer = next
	}
	return SessionAccess{ ...r.answer, ticks: r.answer.ticks.clone() }
}

fn (d &PeopleDirectory) refresh_session_readers(v &PeopleView) {
	mut index := d.readers
	for _, mut reader in index.views {
		reader.observe(d.current_session(v, reader.session, reader.caller))
	}
}

fn (d &PeopleDirectory) retain_session(actor Actor, session string, observed SessionAccess) !Cleanup {
	d.gate.lock()
	defer { d.gate.unlock() }
	caller := 'person:' + actor.id
	current := d.read_session(actor, session, caller)!
	if current.generation <= 0 || current != observed { return error(unavailable) }
	mut readers := d.readers
	key := session + '/' + caller
	if mut reader := readers.views[key] {
		reader.refs++
	} else {
		if readers.views.len >= 256 { return error(unavailable) }
		readers.views[key] = &SessionReader{session, caller, 1, current}
	}
	return fn [d, key] () ! {
		d.gate.lock()
		defer { d.gate.unlock() }
		mut index := d.readers
		mut reader := index.views[key] or { return error(unavailable) }
		reader.refs--
		if reader.refs == 0 { index.views.delete(key) }
	}
}
