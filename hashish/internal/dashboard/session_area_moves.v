module dashboard

import crypto.rand as cryptorand
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

fn (n PaneNode) area_right(id string) string {
	for i, child in n.children {
		if child.named(id) == none { continue }
		inner := child.area_right(id)
		if inner != '' || n.axis != 'row' || i + 1 == n.children.len { return inner }
		return n.children[i + 1].groups()[0].group
	}
	return ''
}

// Only the adjacent pair gives up space. Closing a preview gives its
// share back to the transcript without changing the width of Files.
fn (n PaneNode) area_share(group string, fresh string, share f64) PaneNode {
	for i, child in n.children {
		if child.group == group && i + 1 < n.children.len && n.children[i + 1].group == fresh {
			mut sizes := n.sizes.clone()
			total := sizes[i] + sizes[i + 1]
			sizes[i] = total * share
			sizes[i + 1] = total * (1 - share)
			return PaneNode{ ...n, sizes: sizes }
		}
	}
	if n.axis == '' { return n }
	return PaneNode{ ...n, children: n.children.map(it.area_share(group, fresh, share)) }
}

struct AreaOpen {
	focus     bool
	focused   string
	picked    string
	placement int
	tab       string
}

fn read_open(obj map[string]json2.Any, focused bool) !AreaOpen {
	placement := if 'placement' in obj { str_field(obj, 'placement') } else { 'beside' }
	tab := str_field(obj, 'tab')
	focus := field(obj, 'focus')
	if placement !in ['beside', 'below', 'grouped'] || ('tab' in obj && tab !in ['pending', 'kept'])
		|| (!focused && focus !is bool) { return error(invalid_panes) }
	return AreaOpen{
		focus: focused || focus.bool()
		focused: edit_id(obj, 'focusedGroup', true)!
		picked: edit_id(obj, 'group', true)!
		placement: ['beside', 'below', 'grouped'].index(placement)
		tab: tab
	}
}

fn (a SessionArea) destination(view AreaView, opts AreaOpen) (int, string) {
	mut matching, mut other := '', ''
	for group in a.tree.groups() {
		if transcript_id !in group.tabs && other == '' { other = group.group }
		if view.kind == 'part' && matching == '' {
			for pane in group.tabs {
				tab := a.views[pane] or { continue }
				if tab.kind == 'part' && tab.key == view.key {
					matching = group.group
					break
				}
			}
		}
	}
	picked := a.tree.named(opts.picked) or { PaneNode{} }
	right := if picked.group != '' { a.tree.area_right(picked.group) } else { '' }
	at := contracts.area_destination(opts.placement, picked.group != '', transcript_id in picked.tabs,
		right != '', matching != '', a.tree.named(a.last) != none, other != '')
	return at, ['', picked.group, right, matching, a.last, other, '', ''][at]
}

fn (a SessionArea) area_open(view AreaView, opts AreaOpen, fresh string) !SessionArea {
	id := view.pane()
	mut views := a.views.clone()
	views[id] = view
	if a.tree.containing(id) != none {
		mut shown := a.tree
		if contracts.area_activate(true, opts.focus, false) {
			shown = shown.edit(PaneEdit{ op: 'activate', pane: id }, fresh).tree
		}
		if opts.tab == 'kept' { shown = shown.edit(PaneEdit{ op: 'keep', pane: id }, fresh).tree }
		return SessionArea{ ...a, views: views, tree: shown }
	}
	at, group := a.destination(view, opts)
	preview := contracts.area_preview(false, a.tree.named(opts.picked) != none, opts.tab == 'pending', at)
	mut tree := a.tree
	mut unseen := a.unseen.clone()
	if !opts.focus { unseen << id }
	mut recent := a.recent.clone()
	if preview == 2 {
		result := a.tree.edit(PaneEdit{ op: 'pending', group: group, pane: id }, fresh)
		tree = result.tree
		if result.replaced != '' {
			views.delete(result.replaced)
			unseen = unseen.filter(it != result.replaced)
			recent = recent.filter(it != result.replaced)
		}
	} else if at in [6, 7] {
		anchor := a.tree.containing(transcript_id) or { return error(invalid_panes) }
		if a.tree.named(fresh) != none { return error(invalid_panes) }
		tree = a.tree.split(anchor.group, id, if at == 7 { 'bottom' } else { 'right' },
			preview == 1, fresh)
		if at == 7 || a.tree.axis == '' {
			tree = tree.area_share(anchor.group, fresh, if at == 7 { 0.65 } else { 0.6 })
		}
	} else {
		row := tree.named(group) or { return error(invalid_panes) }
		mut tabs := row.tabs.clone()
		tabs << id
		active := if contracts.area_activate(false, opts.focus, group == opts.focused) { id } else { row.active }
		tree = tree.substitute(group, PaneNode{ ...row, tabs: tabs, active: active })
	}
	landed := tree.containing(id) or { return error(invalid_panes) }
	return SessionArea{
		tree: tree
		views: views
		last: if opts.placement == 0 { landed.group } else { a.last }
		unseen: unseen
		recent: recent
	}
}

fn (a SessionArea) area_arrange(raw json2.Any, fresh string) !SessionArea {
	e := decode_edit(raw)!
	if e.op !in ['activate', 'move', 'split', 'resize', 'keep', 'zoom'] { return error(invalid_panes) }
	if e.op == 'split' && a.tree.named(fresh) != none { return error(invalid_panes) }
	tree := a.tree.edit(e, fresh).tree
	before := a.tree.containing(e.pane) or { PaneNode{} }
	after := tree.containing(e.pane) or { PaneNode{} }
	moved := contracts.area_landing(e.op in ['move', 'split'], e.pane == transcript_id,
		after.group != '', before.group != after.group)
	return SessionArea{ ...a, tree: tree, last: if moved { after.group } else { a.last } }
}

fn (a SessionArea) area_close(closed []string, focused string, fresh string) (SessionArea, string) {
	removed := closed.filter(it != transcript_id)
	gone := tab_set(removed)
	next := a.tree.close_tabs(removed, focused, fresh)
	recent := a.recent.filter(it !in gone)
	mut tree := next.tree
	for group in a.tree.groups() {
		if group.active !in gone { continue }
		for id in recent {
			if id in group.tabs {
				tree = tree.edit(PaneEdit{ op: 'activate', pane: id }, fresh).tree
				break
			}
		}
	}
	before := a.tree.containing(focused) or { PaneNode{} }
	after := tree.named(before.group) or { PaneNode{} }
	pick := contracts.area_fallback(focused in gone, after.active != '', recent.len > 0, next.focus != '')
	target := [focused, after.active, recent[0] or { '' }, next.focus, transcript_id][pick]
	mut views := a.views.clone()
	for id in removed { views.delete(id) }
	return SessionArea{
		tree: tree
		views: views
		last: if tree.named(a.last) != none { a.last } else { '' }
		unseen: a.unseen.filter(it !in gone)
		recent: recent
	}, target
}

fn (a SessionArea) changed(raw json2.Any, fresh string) !(SessionArea, string) {
	if raw !is map[string]json2.Any { return error(invalid_panes) }
	row := raw.as_map()
	match str_field(row, 'kind') {
		'open' {
			return a.area_open(area_view(field(row, 'view'))!, read_open(row, false)!, fresh)!, ''
		}
		'arrange' { return a.area_arrange(field(row, 'edit'), fresh)!, '' }
		'focus' {
			mut grid := a
			mut id := transcript_id
			if 'view' in row {
				view := area_view(field(row, 'view'))!
				id = view.pane()
				grid = a.area_open(view, read_open(row, true)!, fresh)!
			} else {
				shown := a.tree.edit(PaneEdit{ op: 'activate', pane: id }, fresh).tree
				grid = SessionArea{ ...a, tree: shown }
			}
			return SessionArea{
				...grid
				unseen: grid.unseen.filter(it != id)
				recent: area_start(id, grid.recent.filter(it != id))
			}, ''
		}
		'seen' {
			id := edit_id(row, 'pane', false)!
			return SessionArea{ ...a, unseen: a.unseen.filter(it != id) }, ''
		}
		'piece' {
			id := edit_id(row, 'pane', false)!
			view := a.views[id] or { return a, '' }
			next := AreaView{ ...view, piece: area_list(field(row, 'piece'))! }
			// A per-piece tab opens a different pane through focus.
			if next.pane() != id { return error(invalid_panes) }
			mut views := a.views.clone()
			views[id] = next
			return SessionArea{ ...a, views: views }, ''
		}
		'close' {
			e := decode_edit(raw)!
			if a.tree.containing(e.focused) == none { return error(invalid_panes) }
			closed, target := a.area_close(e.closed, e.focused, fresh)
			return closed, target
		}
		else { return error(invalid_panes) }
	}
}

// A caller can submit one edit, never a layout or a replacement group ID.
pub fn (a SessionArea) change_area(raw json2.Any) !(SessionArea, string) {
	fresh := 'g-' + cryptorand.bytes(8)!.hex()
	next, focus := a.changed(raw, fresh)!
	return next.checked()!, focus
}
