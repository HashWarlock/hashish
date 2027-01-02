module roomregistry

// Pi page-view.ts and hosted-view.tsx (MIT, docs/vroom/PI-LICENSE).
// The host supplies fresh, already authorized facts. No title, target
// name or callback result is carried by a neutral display.
import hashish.internal.contracts

pub struct PageRead {
pub:
	state   string = 'unavailable' // ready, unavailable, loading, failed
	version i64 // current target access generation, positive when ready
	rows    []PageRow
	inert   []string // path entries only, never a workspace grant
	views   PageViews
	parts   PageParts
	order   string // unavailable, loading or failed while resolving views
	message string // trusted, user-facing failure text only
}

pub struct PageDisplay {
pub:
	kind        string
	id          string
	root        string
	focused     bool
	locked      bool
	kept        string
	piece       []string
	replacement string
	message     string
}

pub type PageLookup = fn (PageTarget) PageRead

struct PageDecision {
	route     PageRoute
	read      PageRead
	apps      PageApps
	known     bool
	preferred string
	pending   bool
}

fn (read PageRead) visible(target PageTarget) bool {
	if read.state != 'ready' || read.rows.len !in 1 .. 510 || read.rows.last().workspace != target.workspace
		|| read.inert.len > read.rows.len {
		return false
	}
	if read.inert.len == 0 { return true }
	// An item may be directly visible inside an inert workspace. The
	// workspace itself must never be opened on the strength of that path.
	if target.kind == 'workspace' && target.workspace in read.inert { return false }
	mut pos := 0
	for row in read.rows {
		if pos < read.inert.len && row.workspace == read.inert[pos] { pos++ }
	}
	return pos == read.inert.len
}

fn (read PageRead) status(state string) PageDisplay {
	if state == 'loading' { return PageDisplay{ kind: 'loading' } }
	if state == 'failed' { return PageDisplay{ kind: 'failed', message: read.message } }
	return PageDisplay{ kind: 'unavailable' }
}

fn (read PageRead) pick(target PageTarget, asked string, tab bool) !PageFace {
	views := PageViews{ ...read.views, target: target.kind, tab: tab, asked: asked }
	return views.select_view()!.face
}

fn (read PageRead) tab(target PageTarget, asked string, piece []string) !PageDisplay {
	if !read.visible(target) { return read.status(read.state) }
	if read.order != '' { return read.status(read.order) }
	pick := read.pick(target, asked, true)!
	return match contracts.page_tab_draw(pick.kind == 'view', pick.kind == 'settings',
		pick.kind == 'none', asked != '', pick.id == asked, target.kind in ['workspace', 'thing']) {
		1 { PageDisplay{ kind: 'view', id: pick.id, piece: piece.clone() } }
		2 { PageDisplay{ kind: 'settings' } }
		3 { PageDisplay{ kind: 'none' } }
		else { PageDisplay{ kind: 'unavailable' } }
	}
}

fn replace_page(route PageRoute) !PageDisplay {
	return PageDisplay{ kind: 'replace', replacement: route.address()! }
}

fn display_app(route PageRoute, pick PageFace) !PageDisplay {
	if pick.kind == 'loading' { return PageDisplay{ kind: 'loading' } }
	if pick.kind != 'app' { return PageDisplay{ kind: 'nothing' } }
	if route.face.kind != 'app' || route.face.id != pick.id {
		return replace_page(PageRoute{ ...route, face: PageFace{ kind: 'app', id: pick.id } })
	}
	start := route.target.kind == 'workspace' && route.target.workspace == pick.root
	return PageDisplay{
		kind:    'app'
		id:      pick.id
		root:    pick.root
		focused: route.kind != 'home' && !start
		piece:   route.piece.clone()
	}
}

fn (d PageDecision) display_target(route PageRoute) !PageDisplay {
	settings := route.face.kind == 'settings'
	if settings {
		if route.stray || route.piece.len > 0 {
			return replace_page(PageRoute{
				kind:   'target'
				target: route.target
				path:   route.path
				face:   PageFace{ kind: 'settings' }
			})
		}
	} else {
		app := d.apps.pick(route.face, d.read.rows)!
		if app.kind != 'none' { return display_app(route, app) }
	}
	if d.read.order != '' { return d.read.status(d.read.order) }
	if settings { return PageDisplay{ kind: 'settings' } }
	face := d.read.pick(route.target, route.face.opened_view(), false)!
	if face.kind == 'none' { return PageDisplay{ kind: 'none' } }
	if face.kind == 'settings' {
		return replace_page(PageRoute{ ...route, face: face, piece: []string{} })
	}
	if route.face.kind != 'view' || route.face.id != face.id {
		return replace_page(PageRoute{ ...route, face: face })
	}
	return PageDisplay{ kind: 'view', id: face.id, piece: route.piece.clone() }
}

// Only a path actually displayed during this document can be followed.
// If its app is gone, no inner segments go to a different app.
fn (d PageDecision) moved() !PageDisplay {
	route := d.route
	path := d.read.rows.map(it.workspace)
	if route.face.kind == 'app' && route.face.id !in d.apps.index()! {
		return replace_page(PageRoute{ kind: 'target', path: path, target: route.target })
	}
	return replace_page(PageRoute{ ...route, path: path })
}

fn (route PageRoute) way_up(lookup PageLookup) !PageDisplay {
	offset := if route.target.kind == 'workspace' { 2 } else { 1 }
	for i := route.path.len - offset; i >= 0; i-- {
		target := PageTarget{ kind: 'workspace', workspace: route.path[i] }
		parent := lookup(target)
		if parent.state == 'unavailable' { continue }
		if parent.state == 'loading' { return PageDisplay{ kind: 'loading' } }
		if !parent.visible(target) || parent.version <= 0 { break }
		face := if route.face.kind == 'app' { route.face } else { PageFace{} }
		return replace_page(PageRoute{
			kind:   'target'
			path:   parent.rows.map(it.workspace)
			target: target
			face:   face
		})
	}
	return PageDisplay{ kind: 'unavailable' }
}

fn (d PageDecision) decide(lookup PageLookup) !PageDisplay {
	route := d.route
	match route.kind {
		'home' {
			app := d.apps.home(route.face.id, d.preferred, d.pending)!
			return display_app(route, app)
		}
		'at' {
			if !d.read.visible(route.target) { return d.read.status(d.read.state) }
			if d.apps.loading { return PageDisplay{ kind: 'loading' } }
			destination := d.apps.arrive(route.target.kind, route.face, route.from, d.read.rows, route.piece)!
			full := PageRoute{
				kind:   'target'
				target: route.target
				path:   destination.path
				face:   destination.face
				piece:  destination.piece
			}
			next := d.display_target(full)!
			if next.kind in ['loading', 'replace'] { return next }
			return replace_page(full)
		}
		'target' {
			step := contracts.page_route_location(d.read.visible(route.target), d.read.state == 'loading',
				d.read.state == 'unavailable', d.read.rows.map(it.workspace) == route.path, d.known,
				d.apps.loading)
			return match step {
				1 { PageDisplay{ kind: 'loading' } }
				2 { d.display_target(route)! }
				3 { d.moved()! }
				4 { route.way_up(lookup)! }
				else { d.read.status(d.read.state) }
			}
		}
		else { return PageDisplay{ kind: 'unknown' } }
	}
}

fn (route PageRoute) change(piece []string, current bool, push bool) !string {
	if !contracts.page_step_authorized(route.kind in ['home', 'target']
		&& route.face.kind in ['app', 'view'], current, push) {
		return error(refused)
	}
	return PageRoute{ ...route, piece: piece }.address()
}

// A kept page resolves its app against the live table, never a copy.
// Page identity comparisons include the entire path, target and piece.
fn (last PageRoute) keep(route PageRoute, display string, apps PageApps) bool {
	app := last.face.kind == 'app'
	same := last.kind == 'target' && route.kind == 'target' && last.target == route.target
		&& route.face == last.face && route.path == last.path && route.piece == last.piece
	return contracts.page_route_keep(display == 'loading', display == 'unavailable', app, same,
		apps.loading, apps.entries.any(it.id == last.face.id))
}

fn (last PageRoute) retention(route PageRoute, display string, apps PageApps, registry_changed bool,
	app_changed bool) string {
	if !last.keep(route, display, apps) { return 'page' }
	if last.face.kind != 'app' || apps.loading { return 'last' }
	if app_changed { return 'replacement' }
	if registry_changed { return 'registry' }
	return 'last'
}
