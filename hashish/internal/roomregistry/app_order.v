module roomregistry

// Native routing for a single authorized product snapshot. These decisions
// select display destinations only. They do not mint grants or open links.
// Adapted from Pi app-order.ts (MIT, docs/vroom/PI-LICENSE).
import hashish.internal.contracts

pub struct PageApp {
pub:
	id       string
	settings bool
	piece    []string
	listed   bool
}

pub struct PageApps {
pub:
	loading bool
	entries []PageApp
}

pub struct PageFace {
pub:
	kind string = 'none'
	id   string
	from string
	root string
}

pub struct PageRow {
pub:
	workspace string
	app       string
}

pub struct PageAddress {
pub:
	face  PageFace
	path  []string
	piece []string
}

fn (apps PageApps) index() !map[string]PageApp {
	mut by_id := map[string]PageApp{}
	for app in apps.entries {
		if app.id == '' || app.id in by_id { return error(refused) }
		by_id[app.id] = app
	}
	return by_id
}

// The deepest registered opener wins. Its root is the top of that run,
// even through inert parents. No data from the parent is loaded here.
pub fn (apps PageApps) pick(face PageFace, rows []PageRow) !PageFace {
	if face.kind !in ['none', 'view', 'app'] { return error(refused) }
	by_id := apps.index()!
	mut inherited := ''
	mut root := ''
	for i := rows.len - 1; i >= 0; i-- {
		row := rows[i]
		step := contracts.page_app_ancestor(row.app in by_id, inherited != '', row.app == inherited)
		if step == 2 { break }
		if step == 1 {
			inherited = row.app
			root = row.workspace
		}
	}
	return match contracts.page_app_pick(apps.loading, face.kind == 'view',
		face.kind == 'app' && face.id in by_id, inherited != '') {
		1 { PageFace{ kind: 'loading' } }
		2 { PageFace{ kind: 'app', id: face.id, root: if inherited == face.id { root } else { '' } } }
		3 { PageFace{ kind: 'app', id: inherited, root: root } }
		else { PageFace{} }
	}
}

pub fn (apps PageApps) home(asked string, preferred string, pending bool) !PageFace {
	by_id := apps.index()!
	listed := apps.entries.filter(it.listed)
	return match contracts.page_app_home(apps.loading, asked in by_id, pending, preferred in by_id,
		listed.len > 0) {
		1 { PageFace{ kind: 'loading' } }
		2 { PageFace{ kind: 'app', id: asked } }
		3 { PageFace{ kind: 'app', id: preferred } }
		4 { PageFace{ kind: 'app', id: listed[0].id } }
		else { PageFace{} }
	}
}

fn app_link(from string, target string, own string, by_id map[string]PageApp) PageFace {
	if from !in by_id { return PageFace{} }
	next := if contracts.page_app_handover(target == 'workspace', own in by_id) { own } else { from }
	return PageFace{ kind: 'app', id: next }
}

// Resolve against fresh rows supplied by the target's authorized lookup.
// Explicit view pieces are owned by that view. A withdrawn app cannot
// pass its segments to a newly selected default.
pub fn (apps PageApps) arrive(target string, face PageFace, from string, rows []PageRow,
	piece []string) !PageAddress {
	if apps.loading || rows.len == 0 || target !in ['workspace', 'thing', 'person', 'group'] {
		return error(refused)
	}
	by_id := apps.index()!
	registered := face.id in by_id
	mut next := PageFace{}
	mut inner := []string{}
	if contracts.page_app_piece(face.kind == 'settings', face.kind == 'app', registered) {
		inner = piece.clone()
	}
	match face.kind {
		'settings' {
			if source := by_id[from] {
				if source.settings {
					next = PageFace{ kind: 'app', id: from }
					inner = source.piece.clone()
				} else {
					next = PageFace{ kind: 'settings', from: from }
				}
			} else {
				next = PageFace{ kind: 'settings' }
			}
		}
		'app' {
			if registered { next = PageFace{ kind: 'app', id: face.id } }
		}
		'view' {
			if face.id == '' { return error(refused) }
			next = PageFace{ kind: 'view', id: face.id }
		}
		'none' { next = app_link(from, target, rows.last().app, by_id) }
		else { return error(refused) }
	}
	return PageAddress{face: next, path: rows.map(it.workspace), piece: inner}
}

pub fn (apps PageApps) tiles(drawing string) ![]string {
	apps.index()!
	mut ids := []string{}
	for app in apps.entries {
		if contracts.page_app_tile(!apps.loading, app.listed, drawing == app.id) { ids << app.id }
	}
	return ids
}

pub fn (apps PageApps) searchable(drawing string) !bool {
	tiles := apps.tiles(drawing)!
	return contracts.page_app_search(tiles.len)
}
