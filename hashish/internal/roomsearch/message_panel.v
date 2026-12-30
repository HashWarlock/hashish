module roomsearch

// One command page per client. The host schedules run on its event
// loop after debounce_ms. A reply can only be created by this client.
// A late reply is inert even when it has the same query text.
import encoding.utf8
import hashish.internal.contracts
import rand

const phases = ['hidden', 'idle', 'too_long', 'loading', 'failed', 'empty', 'ready']

pub struct MessageView {
pub:
	phase  string
	status string
	hits   []SearchHit
}

@[noinit]
pub struct MessagePanel {
	client SearchClient
mut:
	lease   string
	version string
	serial  string
	query   string
	phase   int
	hits    []SearchHit
	closed  bool
}

@[noinit]
pub struct MessageRequest {
	client  SearchClient
	version string
	serial  string
	query   string
pub:
	debounce_ms int
}

@[noinit]
pub struct MessageReply {
	serial string
	hits   []SearchHit
	ok     bool
}

pub fn (client SearchClient) messages() MessagePanel {
	mut view := client.view
	view.results.clear()
	view.panel = rand.uuid_v4()
	return MessagePanel{ client: client, lease: view.panel }
}

fn (p &MessagePanel) owns() bool {
	return !p.closed && p.lease == p.client.view.panel
}

// Copying a V struct must not copy the authority to publish an older
// response. Rotate the shared lease on each edit and accepted reply.
fn (mut p MessagePanel) advance() {
	mut view := p.client.view
	view.panel = rand.uuid_v4()
	p.lease = view.panel
}

fn (mut p MessagePanel) invalidate() {
	p.serial = ''
	p.hits.clear()
	if p.owns() { p.client.view.results.clear() }
}

pub fn (mut p MessagePanel) close() {
	p.invalidate()
	if p.owns() {
		mut view := p.client.view
		view.panel = ''
	}
	p.closed = true
	p.query = ''
	p.phase = 0
}

fn command_text(input string) !(string, int) {
	if !utf8.validate_str(input) { return error(search_error) }
	runes := input.runes()
	mut low := 0
	mut high := runes.len
	for low < high && query_space(runes[low]) { low++ }
	for low < high && query_space(runes[high - 1]) { high-- }
	mut units := 0
	for r in runes[low..high] {
		units += if r > 0xffff { 2 } else { 1 }
		if units > 200 { return '', 201 }
	}
	return runes[low..high].string(), units
}

pub fn (mut p MessagePanel) input(raw string) !MessageRequest {
	if !p.owns() { return error(search_error) }
	p.invalidate()
	p.advance()
	p.phase = 0
	p.query = ''
	query, units := command_text(raw)!
	v := p.client.view
	p.version = v.version
	p.query = query
	p.phase = contracts.search_command_phase(units, v.provider != none && !v.closed,
		p.client.commands().len != 0)
	if !p.owns() || p.version != v.version { return error(search_error) }
	if p.phase == 3 { p.serial = rand.uuid_v4() }
	return MessageRequest{p.client, p.version, p.serial, p.query, if p.phase == 3 { 200 } else { 0 }}
}

pub fn (mut p MessagePanel) retry() !MessageRequest {
	if p.phase != 4 { return error(search_error) }
	return p.input(p.query)!
}

pub fn (p &MessagePanel) run(r MessageRequest) MessageReply {
	fail := MessageReply{ serial: r.serial }
	if !p.owns() || r.serial == '' || r.serial != p.serial || p.phase != 3 || !r.client.ready(r.version) {
		return fail
	}
	hits := r.client.search_page(r.query, 36, p.lease) or { return fail }
	return MessageReply{r.serial, hits, true}
}

// Check ownership, current grants and the opaque SQLite ticket again
// before displaying cached text. Refresh titles and paths from live grants.
fn (p &MessagePanel) refresh(rows []SearchHit) ![]SearchHit {
	if rows.len > 36 { return error(search_error) }
	c := p.client
	mut s := c.server.state
	s.enter()!
	defer { s.leave() }
	if !c.command(p.version) { return error(search_error) }
	mut hits := []SearchHit{}
	mut targets := []EntryTarget{}
	for row in rows {
		target := c.view.results[row.id] or { return error(search_error) }
		place := c.place(target.session)
		if !place.allowed || !c.ready(p.version) || row.session != target.session
			|| row.conversation != target.room || row.entry != target.entry {
			return error(search_error)
		}
		targets << target
		hits << SearchHit{ ...row, path: place.path.clone(), title: place.title, archived: place.archived }
	}
	if !c.command(p.version) || (targets.len > 0 && !s.index.present(targets)!) {
		return error(search_error)
	}
	return hits
}

pub fn (mut p MessagePanel) settle(reply MessageReply) bool {
	current := p.serial != '' && reply.serial == p.serial
	if !current || !p.owns() || p.phase != 3 { return false }
	mut live := true
	rows := p.refresh(reply.hits) or {
		live = false
		[]SearchHit{}
	}
	if !p.owns() || reply.serial != p.serial || p.client.view.version != p.version { return false }
	outcome := contracts.search_command_reply(p.phase == 3, current, live, reply.ok, reply.hits.len)
	if outcome == 0 { return false }
	p.advance()
	p.serial = ''
	p.phase = outcome
	if outcome == 6 {
		p.hits = rows.clone()
	} else {
		p.invalidate()
	}
	return true
}

pub fn (mut p MessagePanel) view() MessageView {
	if !p.owns() || !p.client.ready(p.version) {
		p.invalidate()
		p.phase = 0
	}
	mut rows := []SearchHit{}
	if p.phase == 6 {
		rows = p.refresh(p.hits) or {
			p.invalidate()
			p.phase = 4
			[]SearchHit{}
		}
	}
	if !p.owns() || !p.client.ready(p.version) || (p.phase == 6 && rows.any(it.id !in p.client.view.results)) {
		return MessageView{ phase: 'hidden' }
	}
	label := match p.phase {
		1 { 'Search messages in all sessions' }
		2 { 'Enter up to 200 characters.' }
		3 { 'Searching…' }
		4 { 'Message search is unavailable.' }
		5 { 'No matching messages.' }
		6 {
			if rows.len == 1 { '1 result' } else { rows.len.str() + ' results shown' }
		}
		else { '' }
	}
	return MessageView{phases[p.phase], label, rows}
}

pub fn (mut p MessagePanel) open(id string) ! {
	if !p.owns() || p.phase != 6 || !p.hits.any(it.id == id) { return error(search_error) }
	p.client.open(id) or {
		p.invalidate()
		p.phase = 4
		return error(search_error)
	}
	p.close()
}
