module roomregistry

// Pi destination.ts and view-host.ts (MIT, docs/vroom/PI-LICENSE).
// A destination carries identifiers, never a title, a path grant or data.
import hashish.internal.contracts
import hashish.internal.roombridge

pub struct PageDestination {
pub:
	kind  string = 'auto' // auto, piece, settings, app, view or default
	id    string
	piece []string
}

pub struct PageOptions {
pub:
	provider bool // the nearest embedded view host owns this move
	replace  bool
	sheet    bool
}

pub struct PageMove {
pub:
	kind        string // open, push, replace, close, browser or reactivate
	path        string
	target      PageTarget
	destination PageDestination
}

fn (to PageDestination) arrival(target PageTarget, drawing string) !PageRoute {
	named := to.kind in ['app', 'view']
	if named != (to.id != '') || (!named && to.kind != 'piece' && to.piece.len != 0) {
		return error(refused)
	}
	choice := ['auto', 'piece', 'settings', 'app', 'view', 'default'].index(to.kind)
	if choice < 0 { return error(refused) }
	at := PageRoute{ kind: 'at', target: target }
	return match contracts.page_destination_face(choice, drawing != '', target.kind in [
		'workspace',
		'thing',
	]) {
		1 { PageRoute{ ...at, from: drawing } }
		2 { PageRoute{ ...at, face: PageFace{ kind: 'app', id: drawing }, piece: to.piece.clone() } }
		3, 6 { PageRoute{ ...at, face: PageFace{ kind: 'settings' }, from: drawing } }
		4, 5 {
			PageRoute{ ...at, face: PageFace{ kind: to.kind, id: to.id }, piece: to.piece.clone() }
		}
		else { at }
	}
}

fn (at PageRoute) direct(rows []PageRow, apps PageApps) !string {
	address := at.address()!
	mut end := 0
	for i, row in rows {
		if row.workspace == at.target.workspace {
			end = i + 1
			break
		}
	}
	index := apps.index()!
	if !contracts.page_link_direct(end > 0, !apps.loading, at.from == '' || at.from in index,
		at.face.kind != 'app' || at.face.id in index) {
		return address
	}
	next := apps.arrive(at.target.kind, at.face, at.from, rows[..end], at.piece)!
	return PageRoute{ kind: 'target', target: at.target, path: next.path, face: next.face, piece: next.piece }.address()
}

@[noinit]
pub struct PageLinks {
	doc        &Document
	frame      PageFrame
	bridge     ?roombridge.Page
	connection i64
	grant      Lease
	approval   ?Lease
}

fn (h PageHost) bind_links(frame PageFrame, bridge ?roombridge.Page) !PageLinks {
	mut doc := h.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	mut connection := i64(0)
	if p := bridge {
		s := doc.registry.core.scope
		_, generation := p.link_base(s.principal, s.product, s.room, 0)!
		connection = generation
	}
	_, approval := doc.recheck(frame, false, true, none)!
	if !doc.registry.core.allowed(lease) { return error(refused) }
	return PageLinks{doc, detached_frame(frame), bridge, connection, lease, approval}
}

pub fn (h PageHost) links(frame PageFrame) !PageLinks {
	return h.bind_links(frame, none)
}

pub fn (h PageHost) framed_links(frame PageFrame, bridge roombridge.Page) !PageLinks {
	return h.bind_links(frame, bridge)
}

fn (links PageLinks) drawing() string {
	d := links.frame.display
	return if d.kind == 'app' { d.id } else { '' }
}

// Recheck the binding, without ever reading a destination. A move
// separately checks the displayed source and resolves its current path.
fn (links PageLinks) base(lease Lease) !string {
	mut doc := links.doc
	if doc.previous.frame != links.frame { return error(refused) }
	mut base := ''
	if p := links.bridge {
		s := doc.registry.core.scope
		value, _ := p.link_base(s.principal, s.product, s.room, links.connection)!
		base = value
	}
	mut core := doc.registry.core
	if links.frame.display.kind == 'app' {
		core.permission(doc.previous.entry, links.approval) or {
			doc.previous = BoundPage{}
			return error(refused)
		}
	}
	if !core.allowed(links.grant) || !core.allowed(lease) {
		doc.previous = BoundPage{}
		return error(refused)
	}
	return base
}

fn (links PageLinks) based(path string) !string {
	mut doc := links.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	base := links.base(lease)!
	return based_path(base, path)
}

fn based_path(base string, path string) string {
	if path == '/' && base != '' { return base }
	return base + path
}

pub fn (links PageLinks) href(target PageTarget, to PageDestination) !string {
	return links.based(to.arrival(target, links.drawing())!.address()!)
}

// Lists can format many links under one live binding. There is no
// destination lookup. Check the source grant once at release, after
// all addresses have been validated and before publishing any of them.
pub fn (links PageLinks) hrefs(targets []PageTarget, to PageDestination) ![]string {
	mut doc := links.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	mut paths := []string{cap: targets.len}
	drawing := links.drawing()
	for target in targets {
		paths << to.arrival(target, drawing)!.address()!
	}
	base := links.base(lease)!
	if base != '' {
		for i, path in paths { paths[i] = based_path(base, path) }
	}
	return paths
}

pub fn (links PageLinks) home(app string, piece []string) !string {
	face := if app == '' { PageFace{} } else { PageFace{ kind: 'app', id: app } }
	return links.based(PageRoute{ kind: 'home', face: face, piece: piece }.address()!)
}

pub fn (links PageLinks) modal(id string, piece []string) !string {
	mut doc := links.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	base := links.base(lease)!
	// Share only the typed route. An outer page may have private query
	// fields that have no place in a link copied to another document.
	address := doc.previous.request.address()!
	return base + page_link(address).overlay(id, piece)!
}

pub fn (links PageLinks) move(target PageTarget, to PageDestination, options PageOptions) !PageMove {
	mut doc := links.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	before := doc.check(links.frame, false)!
	links.base(lease)!
	at := to.arrival(target, links.drawing())!
	step := contracts.page_link_step(!options.replace || links.frame.held == '', options.provider,
		options.replace, options.sheet)
	if step == 0 { return error(refused) }
	if step == 1 {
		at.address()!
		write_segments(to.piece)!
		return PageMove{ kind: 'open', target: target, destination: PageDestination{ ...to, piece: to.piece.clone() } }
	}
	return PageMove{
		kind: if step == 2 { 'push' } else { 'replace' }
		path: at.direct(before.rows, before.apps)!
	}
}
