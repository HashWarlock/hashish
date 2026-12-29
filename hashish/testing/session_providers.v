module testing

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import json2
import sync

// The server binds these sources. The worker can discover rows without
// opening an account handle or receiving a credential.
pub struct SessionProvider {
pub:
	deployment ProviderDeployment
	depth      int
	name       string
	brand      string
	face       bool = true
	failed     bool
}

pub struct SessionProviders {
pub:
	sources fn (Actor) ![]SessionProvider @[required]
	access  ?fn (Actor, string) bool
}

pub struct SessionProviderRow {
pub:
	provider string
	name     string
	brand    string
	models   []ModelRow
}

pub struct SessionModelView {
pub:
	complete bool
	rows     []SessionProviderRow
}

struct CatalogRead {
	view   SessionModelView
	scopes map[string]string
}

struct AccountRead {
	row   SessionProviderRow
	scope string
	state int
	grant ProviderGrant
}

// A catalog belongs to just one harness. Only scoped grant identifiers
// are retained between reads. Each read obtains fresh Chord values.
@[heap]
struct SessionCatalog {
	actor   Actor
	sources ?SessionProviders
	mu      &sync.Mutex = sync.new_mutex()
	scan    &sync.Mutex = sync.new_mutex()
mut:
	previous map[string]string
	active   string
}

fn (source SessionProvider) read(actor Actor) !AccountRead {
	if !source.face { return AccountRead{} }
	d := source.deployment
	id := d.address.provider
	grant := d.grant(actor)
	if grant.role(actor) != 3 { return AccountRead{} }
	if !label(d.address.workspace) || !label(id) || source.depth !in 0 .. 513
		|| source.name.len > 1024 || source.brand.len > 1024 || !utf8.validate_str(source.name)
		|| !utf8.validate_str(source.brand) || source.name.contains_u8(0) || source.brand.contains_u8(0) {
		return error(unavailable)
	}
	mut failed := source.failed
	mut rows := []ModelRow{}
	if feed := d.models {
		if !failed {
			raw := feed.signal.read() or {
				failed = true
				json2.Any(json2.null)
			}
			if !failed {
				rows = json2.decode[[]ModelRow](model.encode(raw), strict: true) or {
					return error(unavailable)
				}
			}
		}
	}
	same := d.allowed(actor, grant, 0)
	state := contracts.session_provider_state(source.face, grant.use_key, same, failed,
		source.brand != '', d.models != none)
	scope := model.sha([d.address.workspace, id, grant.revision].join('\x00'))
	name := if source.name == '' { source.brand } else { source.name }
	return AccountRead{SessionProviderRow{id, name, source.brand, rows}, scope, state, grant}
}

fn (mut c SessionCatalog) refresh() !CatalogRead {
	sources := c.sources or { return error(unavailable) }
	// Tool calls can authorize concurrently. Serialize reads of the Chord
	// graph without holding the worker state lock or sharing mutable rows.
	c.scan.lock()
	defer { c.scan.unlock() }
	previous := c.previous.clone()
	result := sources.sources(c.actor) or { return error(unavailable) }
	if result.len > 256 { return error(unavailable) }
	mut entries := result.clone()
	entries.sort_with_compare(fn (a &SessionProvider, b &SessionProvider) int {
		if a.depth != b.depth { return if a.depth > b.depth { -1 } else { 1 } }
		one := a.deployment.address.provider
		two := b.deployment.address.provider
		if one == two { return 0 }
		return if one < two { -1 } else { 1 }
	})
	mut seen := map[string]bool{}
	mut reads := []AccountRead{}
	mut pending := false
	mut count := 0
	for entry in entries {
		id := entry.deployment.address.provider
		if id in seen { return error(unavailable) }
		seen[id] = true
		read := entry.read(c.actor)!
		count += read.row.models.len
		if count > 65536 { return error(unavailable) }
		if read.state == 1 { pending = true }
		reads << read
	}
	mut rows := []SessionProviderRow{}
	mut scopes := map[string]string{}
	for i, read in reads {
		// A later source may have withdrawn an earlier account. Refuse
		// the entire mixed snapshot and leave the last listing untouched.
		if read.state != 0 && !entries[i].deployment.allowed(c.actor, read.grant, 0) {
			return error(unavailable)
		}
		id := read.row.provider
		if !contracts.session_provider_listed(read.state, pending, previous[id] == read.scope) {
			continue
		}
		rows << read.row
		scopes[id] = read.scope
	}
	c.previous = scopes.clone()
	return CatalogRead{SessionModelView{!pending, rows}, scopes}
}

// This harness has one scripted provider. Never reroute a request to
// another account with a model of the same name.
fn (read CatalogRead) scripted(role int, live bool, expected string) !string {
	scope := read.scopes['model'] or { return error(unavailable) }
	for row in read.view.rows {
		if row.provider == 'model' && contracts.session_provider_dispatch(role, live, true,
			row.models.any(it.model == 'faux-1'), expected == '' || expected == scope) {
			return scope
		}
	}
	return error(unavailable)
}

fn (mut c SessionCatalog) begin(live bool) ! {
	if c.sources == none { return }
	role := contracts.session_provider_role(false, true, c.actor.kind == 'worker', false, false)
	scope := c.refresh()!.scripted(role, live, '')!
	c.mu.lock()
	c.active = scope
	c.mu.unlock()
}

// Durable calls authorization around dispatch and before publication.
// Inspection, recovery and setup outside a dispatch remain available
// even when a provider is down.
fn (mut c SessionCatalog) allowed(live bool) bool {
	if !live { return false }
	if c.sources == none { return true }
	c.mu.lock()
	scope := c.active
	c.mu.unlock()
	if scope == '' { return true }
	current := c.refresh() or { return false }
	current.scripted(2, live, scope) or { return false }
	return true
}

fn (mut c SessionCatalog) end() {
	if c.sources == none { return }
	c.mu.lock()
	c.active = ''
	c.mu.unlock()
}

// The trusted harness can inspect its own agents' catalog.
pub fn (h Harness) session_models() !SessionModelView {
	mut w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	w.current()!
	result := w.catalog.refresh()!
	w.current()!
	return result.view
}

// An authenticated reader gets public rows only. The worker for this
// session can always inspect its own set. Check membership again after I/O.
pub fn (s Host) read_session_models(h Harness, bearer string) !SessionModelView {
	if s.instance.identity != h.worker.server.identity { return error(unavailable) }
	sources := s.instance.plan.providers or { return error(unavailable) }
	actor := s.authenticate(bearer) or { return error(unavailable) }
	role := session_provider_reader(sources, actor, h.session)
	if role == 0 { return error(unavailable) }
	view := h.session_models()!
	current := s.authenticate(bearer) or { return error(unavailable) }
	if current != actor || role != session_provider_reader(sources, current, h.session) {
		return error(unavailable)
	}
	return view
}

fn session_provider_reader(source SessionProviders, actor Actor, session string) int {
	own := actor.kind == 'worker' && actor.id == session
	mut visible := false
	if access := source.access {
		if !own { visible = access(actor, session) }
	}
	return contracts.session_provider_role(false, true, own, visible, false)
}
