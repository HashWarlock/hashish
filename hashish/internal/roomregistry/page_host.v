module roomregistry

// One host belongs to one document or mounted tab in an authorized
// registry. Only its own issued frame can dispatch. Keep route identities
// for Back in memory, never in links, durable records or plugin values.
import crypto.rand
import hashish.internal.contracts
import json2
import sync

pub struct PageFrame {
	token string @[skip]
pub:
	display  PageDisplay
	target   PageTarget
	mount    string
	scope    string
	held     string // last, registry or replacement during navigation
	embedded bool
	redraw   bool
}

struct BoundPage {
	request PageRoute
	address string
	entry   Entry
	version i64
	frame   PageFrame
	rows    []PageRow
	inert   []string
	apps    PageApps
}

@[heap]
struct Document {
	registry Registry
	lookup   PageLookup @[required]
	gate     &sync.Mutex = sync.new_mutex()
mut:
	busy         bool
	closed       bool
	generation   i64
	previous     BoundPage
	paint        PagePaintState
	mounts       i64
	panels       ?&CommandState
	apps         []Entry
	shown        []string
	home         string
	pending      bool
	repaired     bool
	repair_piece []string
}

@[noinit]
pub struct PageHost {
	doc &Document
}

pub fn (r Registry) page_host(lookup PageLookup) !PageHost {
	if r.core.scope.kind != .page_apps { return error(refused) }
	r.read()!
	return PageHost{&Document{ registry: r, lookup: lookup }}
}

fn (mut doc Document) enter() ! {
	doc.gate.lock()
	defer { doc.gate.unlock() }
	if doc.busy || doc.closed { return error(refused) }
	doc.busy = true
}

fn (mut doc Document) leave() {
	doc.gate.lock()
	defer { doc.gate.unlock() }
	doc.busy = false
}

fn (mut doc Document) retire_frame() {
	doc.retire_sheets()
	doc.previous = BoundPage{}
	doc.paint = PagePaintState{}
}

fn (mut doc Document) clear() {
	doc.retire_frame()
	doc.apps.clear()
	doc.shown.clear()
	doc.generation = 0
	doc.home = ''
	doc.pending = false
	doc.repaired = false
	doc.repair_piece.clear()
}

pub fn (h PageHost) close() ! {
	mut doc := h.doc
	doc.enter()!
	defer { doc.leave() }
	doc.clear()
	doc.gate.lock()
	doc.closed = true
	doc.gate.unlock()
}

fn (mut doc Document) begin() !Lease {
	c := doc.registry.core
	lease := c.begin(c.scope) or {
		doc.clear()
		return error(refused)
	}
	if doc.generation != lease.grant.generation {
		doc.clear()
		doc.generation = lease.grant.generation
	}
	return lease
}

fn (doc &Document) read(target PageTarget) PageRead {
	if target.kind == '' { return PageRead{} }
	facts := doc.lookup(target)
	if facts.state == 'ready' && (!facts.visible(target) || facts.version <= 0) {
		return PageRead{}
	}
	return facts
}

fn (route PageRoute) mark() !string {
	if route.kind != 'target' { return '' }
	return PageRoute{ kind: 'target', target: route.target, path: route.path }.address()
}

fn (doc &Document) decision(route PageRoute, apps PageApps, read PageRead, tab bool) !PageDisplay {
	if route.kind == 'part' { return read.part(route) }
	if tab { return read.tab(route.target, route.face.id, route.piece) }
	d := PageDecision{route, read, apps, route.mark()! in doc.shown, doc.home, doc.pending}
	return d.decide(doc.lookup)
}

fn (apps AppSnapshot) active(id string) Entry {
	for entry in apps.entries {
		if entry.item.key == id { return entry }
	}
	return Entry{}
}

fn detached_frame(frame PageFrame) PageFrame {
	return PageFrame{ ...frame, display: PageDisplay{ ...frame.display, piece: frame.display.piece.clone() } }
}

fn (display PageDisplay) mountable() bool {
	return display.kind in ['app', 'view', 'settings', 'part', 'none']
}

fn new_binding(route PageRoute, address string, version i64, display PageDisplay, apps AppSnapshot,
	tab bool, held string) !BoundPage {
	active := display.mountable()
	target := if active { route.target } else { PageTarget{} }
	mut mount := if target.kind != '' { target.key()! } else { '' }
	if route.kind == 'part' && display.kind == 'view' { mount += '/' + display.id }
	scope := if route.kind != 'part' && display.kind in ['app', 'view'] {
		display.kind + ' ' + display.id
	} else {
		''
	}
	entry := if display.kind == 'app' { apps.active(display.id) } else { Entry{} }
	if display.kind == 'app' && entry.ticket <= 0 { return error(refused) }
	return BoundPage{
		request: route
		address: address
		version: version
		entry:   entry
		frame:   PageFrame{rand.bytes(16)!.hex(), display, target, mount, scope, held, tab, true}
	}
}

// A denied page can retain a neutral shell only. Never expose the old
// target, piece, approval or handler while permission is missing.
fn (doc &Document) retained(route PageRoute, display PageDisplay, apps AppSnapshot) ?BoundPage {
	last := doc.previous
	if !last.frame.display.mountable() || last.frame.embedded { return none }
	live := apps.active(last.request.face.id)
	mode := last.request.retention(route, display.kind, apps.apps, doc.apps != apps.entries,
		live != last.entry)
	if mode == 'page' { return none }
	if display.kind == 'unavailable' {
		return new_binding(route, '', 0, display, apps, false, mode) or { return none }
	}
	// Recheck the previous target separately while a new one loads.
	prior := doc.read(last.request.target)
	if prior.version != last.version { return none }
	next := doc.decision(last.request, apps.apps, prior, false) or { return none }
	if !next.mountable() || next.id != last.frame.display.id || next.kind != last.frame.display.kind {
		return none
	}
	return new_binding(last.request, last.address, prior.version, next, apps, false, mode) or { return none }
}

fn (mut doc Document) refresh(route PageRoute, address string, tab bool, home string, pending bool) !PageFrame {
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	doc.home = home
	doc.pending = pending
	old := doc.previous
	// An error or superseding read retires the previous frame.
	mut committed := false
	defer {
		if !committed { doc.clear() }
	}
	apps := doc.registry.page_apps()!
	read := doc.read(route.target)
	reuse := route.kind == 'part' && old.request.kind == 'part' && old.request.target == route.target
		&& old.request.face.id == route.face.id && old.version == read.version && old.frame.display.kind == 'view'
	request := if reuse { PageRoute{ ...route, piece: old.request.piece.clone() } } else { route }
	display := doc.decision(request, apps.apps, read, tab)!
	mut next := new_binding(request, address, read.version, display, apps, tab, '')!
	if !tab && display.kind in ['loading', 'unavailable'] && old.frame.token != '' {
		if held := doc.retained(route, display, apps) { next = held }
	}
	if !doc.registry.core.allowed(lease) || doc.registry.page_apps()!.entries != apps.entries {
		return error(refused)
	}
	if !tab && route.kind == 'target' && display.mountable() {
		mark := route.mark()!
		if mark !in doc.shown {
			if doc.shown.len >= 256 { doc.shown.delete(0) }
			doc.shown << mark
		}
	}
	if next.same_props(old) {
		next = BoundPage{ ...next, frame: PageFrame{ ...next.frame, redraw: false } }
	} else {
		doc.repaired = false
	}
	doc.retire_sheets()
	doc.previous = next
	// A target can be authorized but have no view. Its neutral face
	// has no component and must not preserve the prior app's state.
	if tab || next.frame.display.kind !in ['app', 'view', 'settings'] {
		doc.paint = PagePaintState{}
	}
	doc.apps = apps.entries.clone()
	committed = true
	return detached_frame(next.frame)
}

// Resolve a normalized, page-relative address. A replace result is a
// proposal until correction checks the current location and grant again.
pub fn (h PageHost) page(address string, home string, pending bool) !PageFrame {
	link := page_link(address)
	mut doc := h.doc
	return doc.refresh(link.route, link.page, false, home, pending)
}

pub fn (h PageHost) tab(target PageTarget, asked string, piece []string) !PageFrame {
	target.key()!
	write_segments(piece)!
	if asked != '' && !view_name(asked) { return error(refused) }
	face := if asked == '' { PageFace{} } else { PageFace{ kind: 'view', id: asked } }
	route := PageRoute{ kind: 'tab', target: target, face: face, piece: piece.clone() }
	mut doc := h.doc
	return doc.refresh(route, '', true, '', false)
}

// Re-evaluate the authorized target and app at both sides of dispatch.
// A registry generation change drops the entire document history.
fn (mut doc Document) check(frame PageFrame, correcting bool) !BoundPage {
	before, _ := doc.recheck(frame, correcting, false, none)!
	return before
}

// Dispatch checks the target and the exact app winner together before
// and after the native call. Other navigation needs only read access.
fn (mut doc Document) recheck(frame PageFrame, correcting bool, dispatch bool, prior ?Lease) !(BoundPage, ?Lease) {
	before := doc.previous
	if frame.token == '' || before.frame != frame { return error(refused) }
	// A failed recheck retires this binding even if the reader later
	// regains access. An unrelated stale event cannot retire a new one.
	mut approved := false
	defer {
		if !approved { doc.retire_frame() }
	}
	if correcting {
		if frame.display.kind != 'replace' || frame.held != '' { return error(refused) }
	} else if frame.display.kind !in ['app', 'view', 'settings', 'part'] {
		return error(refused)
	}
	read := doc.read(before.request.target)
	mut checked := ?Lease(none)
	mut apps := AppSnapshot{}
	if dispatch && frame.display.kind == 'app' {
		mut core := doc.registry.core
		view, lease := core.authorized_view(before.entry, prior)!
		checked = lease
		apps = apps_of(view)
	} else {
		apps = doc.registry.page_apps()!
	}
	next := doc.decision(before.request, apps.apps, read, frame.embedded)!
	same := next == frame.display && (next.kind != 'app' || apps.active(next.id) == before.entry)
	if !same { return error(refused) }
	if before.request.target.kind != '' && !correcting {
		if !contracts.page_host_deliver(read.state == 'ready', same, read.visible(before.request.target),
			before.version, read.version) {
			return error(refused)
		}
	}
	if correcting && before.version != read.version { return error(refused) }
	approved = true
	return BoundPage{ ...before, rows: read.rows, inert: read.inert.clone(), apps: apps.apps }, checked
}

pub fn (h PageHost) draw(frame PageFrame, render fn (PageFrame, Entry) !json2.Any) !json2.Any {
	mut doc := h.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	before, approval := doc.recheck(frame, false, true, none)!
	mut delivered := false
	defer {
		if !delivered { doc.retire_frame() }
	}
	answer := render(detached_frame(frame), before.entry) or { return error(refused) }
	doc.recheck(frame, false, true, approval)!
	if !doc.registry.core.allowed(lease) { return error(refused) }
	delivered = true
	return answer
}

pub fn (h PageHost) step(frame PageFrame, piece []string, push bool) !string {
	mut doc := h.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	before := doc.check(frame, false)!
	path := before.request.change(piece, frame.held == '', push)!
	if !doc.registry.core.allowed(lease) { return error(refused) }
	return path
}

pub fn (h PageHost) correction(frame PageFrame, current string) !string {
	mut doc := h.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	before := doc.check(frame, true)!
	link := page_link(current)
	path := before.frame.display.replacement
	if link.page != before.address || path == link.page || !doc.registry.core.allowed(lease) {
		return error(refused)
	}
	if link.modal.kind == 'modal-route' {
		return page_link(path).overlay(link.modal.id, link.modal.piece)
	}
	return path
}
