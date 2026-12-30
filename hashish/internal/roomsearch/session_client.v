module roomsearch

// Pi apps/roam/plugins/search/{session-search.ts,web.tsx}.
// The provider and opaque result handles live on this client only.
import hashish.internal.contracts
import hashish.internal.model
import rand

pub struct SearchHit {
pub:
	id           string
	session      string
	conversation i64
	entry        i64
	role         string
	message_at   i64
	snippet      string
	title        string
	path         []string
	archived     bool
}

struct SearchView {
mut:
	provider ?fn (string, i64, i64) !
	panel    string
	version  string
	results  map[string]EntryTarget
	closed   bool
}

@[noinit]
pub struct SearchClient {
	server    SessionSearch
	principal string
	view      &SearchView
}

pub fn (server SessionSearch) person(identity SearchIdentity) !SearchClient {
	mut s := server.state
	s.enter()!
	defer { s.leave() }
	if identity.kind != 'person' || identity.session != '' || !model.valid_principal(identity.principal)
		|| !s.access(identity.principal, s.index.product, '', 0, 'search').allowed || s.closed {
		return error(search_error)
	}
	return SearchClient{server, identity.principal, &SearchView{}}
}

pub fn (client SearchClient) register(provider fn (string, i64, i64) !) ! {
	mut s := client.server.state
	s.enter()!
	defer { s.leave() }
	mut view := client.view
	if view.closed { return error(search_error) }
	view.results.clear()
	view.panel = ''
	view.provider = provider
	view.version = rand.uuid_v4()
}

pub fn (client SearchClient) unregister() {
	mut view := client.view
	view.results.clear()
	view.panel = ''
	view.provider = none
	view.version = ''
}

pub fn (client SearchClient) close() {
	mut view := client.view
	client.unregister()
	view.closed = true
}

fn (client SearchClient) ready(version string) bool {
	s := client.server.state
	view := client.view
	return !s.closed && !view.closed && version != '' && view.version == version && view.provider != none
}

fn (client SearchClient) command(version string) bool {
	s := client.server.state
	if !client.ready(version) { return false }
	grant := s.access(client.principal, s.index.product, '', 0, 'search')
	return contracts.history_command(grant.allowed, model.valid_principal(client.principal), !s.closed, client.ready(version))
}

pub fn (client SearchClient) commands() []string {
	mut s := client.server.state
	s.enter() or { return []string{} }
	defer { s.leave() }
	if client.command(client.view.version) { return ['pi.search.messages'] }
	return []string{}
}

fn (client SearchClient) place(session string) SearchAccess {
	s := client.server.state
	return s.access(client.principal, s.index.product, session, 0, 'read')
}

// Filter session ids before ranking. A denied high-scoring message must
// never consume a visible slot. If a grant disappears, re-rank the rest.
pub fn (client SearchClient) search(query string, limit int) ![]SearchHit {
	return client.search_page(query, limit, '')!
}

fn (client SearchClient) search_page(query string, limit int, panel string) ![]SearchHit {
	validate(query, false, 0, limit) or { return error(search_error) }
	mut s := client.server.state
	s.enter()!
	defer { s.leave() }
	mut view := client.view
	if panel != '' && panel != view.panel { return error(search_error) }
	view.panel = panel
	view.results.clear()
	version := view.version
	if !client.command(version) { return error(search_error) }
	expr := message_match(query)
	sessions := s.index.matching(expr) or {
		s.stop()
		return error(search_error)
	}
	mut visible := map[string]bool{}
	for session in sessions {
		if client.place(session).allowed { visible[session] = true }
		if !client.ready(version) { return error(search_error) }
	}
	for visible.len > 0 {
		rows := s.index.visible(expr, visible.keys(), limit) or {
			s.stop()
			return error(search_error)
		}
		mut places := map[string]SearchAccess{}
		mut retry := false
		for row in rows {
			session := row.target.session
			if session in places { continue }
			place := client.place(session)
			if !client.ready(version) { return error(search_error) }
			places[session] = place
			if !place.allowed {
				visible.delete(session)
				retry = true
			}
		}
		if retry { continue }
		if !client.command(version) { return error(search_error) }
		present := s.index.present(rows.map(it.target)) or {
			s.stop()
			return error(search_error)
		}
		if !present || panel != view.panel { return error(search_error) }
		mut hits := []SearchHit{cap: rows.len}
		for row in rows {
			t := row.target
			place := places[t.session] or { return error(search_error) }
			id := rand.uuid_v4()
			view.results[id] = t
			hits << SearchHit{id, t.session, t.room, t.entry, row.speaker, row.at, row.snippet, place.title, place.path.clone(), place.archived}
		}
		return hits
	}
	if !client.command(version) { return error(search_error) }
	return []SearchHit{}
}

pub fn (client SearchClient) open(id string) ! {
	mut s := client.server.state
	s.enter()!
	defer { s.leave() }
	view := client.view
	version := view.version
	t := view.results[id] or { return error(search_error) }
	before := client.command(version)
	if !before { return error(search_error) }
	read := client.place(t.session).allowed
	if !read || !client.ready(version) { return error(search_error) }
	present := s.index.present([t]) or {
		s.stop()
		return error(search_error)
	}
	if !contracts.history_release(client.ready(version), id in view.results, before, read, present) {
		return error(search_error)
	}
	provider := view.provider or { return error(search_error) }
	provider(t.session, t.room, t.entry) or { return error(search_error) }
}
