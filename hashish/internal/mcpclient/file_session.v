module mcpclient

// Worker lifetime is shorter than a policy's lifetime. Pi file-servers
// and file-session-reload (MIT, docs/vroom/PI-LICENSE). A session is
// scoped by its host to one signed-in product and one work location.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import json2
import rand
import sync

@[noinit]
pub struct FileSession {
	host         &FileHost
	subscription string
}

struct FileRun {
	settings durable.McpFileSettings
	source   i64
	catalog  ?durable.McpCatalog
	rejected int
}

struct FileHost {
	policy     durable.McpFilePolicy
	peers      map[string]Peer
	accounts   map[string]FileLogin
	generation fn () i64                                       @[required]
	read       fn (bool, bool) !FileSnapshot                   @[required]
	expiry     fn (string, string, string, string, string) i64 @[required]
mut:
	gate     &sync.Mutex = sync.new_mutex()
	ticket   string
	closed   bool
	busy     bool
	run      ?FileRun
	revision string
}

// generation is positive while the location is held. Advance it (never
// recycle) on file changes, sign-in changes or Settings replacement.
// read receives which files are allowed. The caller must only read those
// files. Neither function is supplied by the agent or by a file.
pub fn open_files(policy durable.McpFilePolicy, peers []Peer, generation fn () i64,
	read fn (bool, bool) !FileSnapshot, expiry fn (string, string, string, string, string) i64) !FileSession {
	if policy.workspace_bound() && peers.any(it.url != '') { return error(refused) }
	return start_files(policy, peers, map[string]FileLogin{}, generation, read, expiry)!
}

// No fallback to a product-wide bearer when a workspace account is
// missing or signed out. A reviewed HTTP peer needs one exact account.
pub fn open_workspace_files(w durable.McpFileWorkspace, peers []Peer, links []FileLogin,
	generation fn () i64, read fn (bool, bool) !FileSnapshot,
	expiry fn (string, string, string, string, string) i64) !FileSession {
	if peers.len > 16 || links.len > 16 { return error(refused) }
	policy := w.effective()
	who, product := policy.scope()
	mut accounts := map[string]FileLogin{}
	for link in links {
		if link.server in accounts || !w.same_handle(link.workspace) { return error(refused) }
		accounts[link.server] = link
	}
	mut count := 0
	for peer in peers {
		if peer.url == '' { continue }
		link := accounts[peer.id] or { return error(refused) }
		if peer.name != link.name || binding(who, product, peer)! != link.binding { return error(refused) }
		link.access(false)!
		count++
	}
	if count != accounts.len { return error(refused) }
	return start_files(policy, peers, accounts, generation, read, expiry)!
}

fn start_files(policy durable.McpFilePolicy, peers []Peer, accounts map[string]FileLogin,
	generation fn () i64, read fn (bool, bool) !FileSnapshot,
	expiry fn (string, string, string, string, string) i64) !FileSession {
	if peers.len > 16 { return error(refused) }
	principal, product := policy.scope()
	mut registered := map[string]Peer{}
	mut ids := map[string]bool{}
	for peer in peers {
		if peer.name.len < 1 || peer.name.len > 128 || !peer.name.bytes().all(it.is_alnum() || it in [
			45,
			95,
		])
			|| peer.name in registered || peer.id in ids || (peer.alias != '' && peer.alias != peer.name) {
			return error(refused)
		}
		binding(principal, product, peer)!
		registered[peer.name] = peer
		ids[peer.id] = true
	}
	policy.read()!
	mut host := &FileHost{ policy: policy, peers: registered, accounts: accounts, generation: generation, read: read, expiry: expiry, ticket: rand.uuid_v4() }
	subscription := policy.on_change(fn [mut host] () { host.detach(false, true) })!
	return FileSession{host, subscription}
}

fn (r FileRun) retire() {
	if catalog := r.catalog { catalog.close() }
}

// One active operation, no callbacks or transport close under the gate.
// An in-flight read loses its ticket immediately. The catalog defers
// releasing a busy process until its owner has drained the operation.
fn (mut h FileHost) detach(closing bool, invalidate bool) {
	h.gate.lock()
	old := h.run
	h.run = none
	h.revision = ''
	if invalidate { h.ticket = rand.uuid_v4() }
	if closing { h.closed = true }
	h.gate.unlock()
	if prior := old { prior.retire() }
}

pub fn (s FileSession) close() {
	mut h := s.host
	h.detach(true, true)
	h.policy.unsubscribe(s.subscription)
}

// Call on a host invalidation, including an external policy commit or
// loss of Work. Stop old peers before requesting the next snapshot.
pub fn (s FileSession) withdraw() {
	mut h := s.host
	h.detach(false, true)
}

pub fn (s FileSession) reload() !json2.Any {
	s.withdraw()
	return s.refresh()!
}

fn (mut h FileHost) active(ticket string) bool {
	h.gate.lock()
	defer { h.gate.unlock() }
	return !h.closed && h.busy && h.ticket == ticket
}

fn (mut h FileHost) live(ticket string, captured durable.McpFileSettings, source i64) bool {
	if !h.active(ticket) { return false }
	current := h.policy.read() or { return false }
	now := h.generation()
	return contracts.mcp_file_live(h.active(ticket), current.revision == captured.revision,
		captured.grant, current.grant, source, now)
}

fn (mut h FileHost) load(ticket string, settings durable.McpFileSettings, source i64) !FileRun {
	mut files := FileSnapshot{}
	if settings.machine_file || settings.project_file {
		files = h.read(settings.machine_file, settings.project_file) or { return error(refused) }
	}
	if !h.live(ticket, settings, source) { return error(refused) }
	plan := select_files(h.peers, settings, files)!
	mut catalog := ?durable.McpCatalog(none)
	if plan.peers.len > 0 {
		who, product := h.policy.scope()
		catalog = open_channels(who, product, plan.peers, h.accounts, fn [mut h, ticket, settings, source] (principal string, product string, id string, key string, tool string) i64 {
			if !h.active(ticket) { return 0 }
			until := h.expiry(principal, product, id, key, tool)
			if until <= 0 || !h.live(ticket, settings, source) { return 0 }
			return until
		}) or { return error(refused) }
	}
	r := FileRun{settings, source, catalog, plan.rejected}
	h.gate.lock()
	attach := !h.closed && h.busy && h.ticket == ticket
	if attach { h.run = r }
	h.gate.unlock()
	if !attach {
		r.retire()
		return error(refused)
	}
	return r
}

fn (mut h FileHost) begin() !(string, ?FileRun, string) {
	h.gate.lock()
	defer { h.gate.unlock() }
	if h.closed || h.busy { return error(refused) }
	h.busy = true
	return h.ticket, h.run, h.revision
}

fn (mut h FileHost) finish(keep bool) {
	if !keep { h.detach(false, true) }
	h.gate.lock()
	h.busy = false
	h.gate.unlock()
}

fn (mut h FileHost) publish(ticket string, revision string) ! {
	h.gate.lock()
	defer { h.gate.unlock() }
	if h.closed || !h.busy || h.ticket != ticket || revision == '' { return error(refused) }
	h.revision = revision
}

// A stale invocation cannot evict a newer, healthy catalog. Any failed
// transport or live grant check retires the previous offer instead of
// retrying a possibly side-effecting call.
fn (mut h FileHost) operate(operation string, revision string, name string, input string, limit int) !json2.Any {
	ticket, old, issued := h.begin()!
	mut keep := false
	defer { h.finish(keep) }
	settings := h.policy.read() or { return error(refused) }
	source := h.generation()
	mut loaded := false
	if last := old {
		loaded = last.source == source && last.settings == settings
		if !loaded { h.detach(false, false) }
	}
	live := source > 0 && h.active(ticket)
	refresh := operation == 'refresh'
	action := contracts.mcp_file_route(refresh, live, loaded, revision == issued && issued != '')
	if action == 0 {
		keep = live && loaded
		return error(refused)
	}
	r := if action == 2 {
		h.load(ticket, settings, source)!
	} else {
		old or { return error(refused) }
	}
	if !h.live(ticket, settings, source) { return error(refused) }
	mut next := issued
	mut result := json2.Any(false)
	if catalog := r.catalog {
		if refresh {
			mut offer := catalog.refresh()!.as_map().clone()
			next = model.str_field(offer, 'revision')
			offer['refused'] = r.rejected
			result = offer
		} else if operation == 'search' {
			result = catalog.search(revision, name, limit)!
		} else {
			result = catalog.call(revision, name, input)!
		}
	} else {
		if !refresh { return error(refused) }
		if next == '' || !loaded { next = rand.uuid_v4() }
		result = {
			'revision': json2.Any(next)
			'tools':    json2.Any([]json2.Any{})
			'refused':  json2.Any(r.rejected)
		}
	}
	if !h.live(ticket, settings, source) { return error(refused) }
	h.publish(ticket, next)!
	keep = true
	return result
}

pub fn (s FileSession) refresh() !json2.Any {
	mut h := s.host
	return h.operate('refresh', '', '', '', 0) or { return error(refused) }
}

pub fn (s FileSession) call(revision string, name string, arguments string) !json2.Any {
	mut h := s.host
	return h.operate('call', revision, name, arguments, 0) or { return error(refused) }
}

pub fn (s FileSession) search(revision string, query string, limit int) !json2.Any {
	mut h := s.host
	return h.operate('search', revision, query, '', limit) or { return error(refused) }
}
