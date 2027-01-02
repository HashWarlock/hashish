module dashboard

// Pi coding/area-moves.ts (MIT, docs/vroom/PI-LICENSE). Resolve the
// history action and new focus in the same revision as the layout edit.
// The caller applies the route only after the host accepts the write.
import crypto.rand as cryptorand
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

pub struct AreaMove {
pub:
	grid    SessionArea
	focus   string
	history string
	route   []string
}

fn (a SessionArea) at_view(focused string, how int, fresh string) !AreaMove {
	if how == 0 { return AreaMove{ grid: a, focus: focused } }
	mut route := []string{}
	if focused != transcript_id {
		view := a.views[focused] or { return error(invalid_panes) }
		route << if view.kind == 'part' { '~side' } else { '~thing' }
		route << view.key
		route << view.piece
	}
	active := a.tree.edit(PaneEdit{ op: 'activate', pane: focused }, fresh).tree
	return AreaMove{
		grid: SessionArea{
			...a
			tree: active
			recent: area_start(focused, a.recent.filter(it != focused))
			unseen: a.unseen.filter(it != focused)
		}
		focus: focused
		history: if how == 1 { 'push' } else { 'replace' }
		route: route
	}
}

fn (a SessionArea) navigate(row map[string]json2.Any, fresh string) !AreaMove {
	current := edit_id(row, 'focused', false)!
	group := a.tree.containing(current) or { return error(invalid_panes) }
	raw := field(row, 'action')
	phone := field(row, 'narrow')
	if raw !is map[string]json2.Any || phone !is bool { return error(invalid_panes) }
	narrow := phone.bool()
	action := raw.as_map()
	match str_field(action, 'kind') {
		'seen', 'arrange' {
			grid, _ := a.changed(raw, fresh)!
			return grid.at_view(current, 0, fresh)
		}
		'open' {
			view := area_view(field(action, 'view'))!
			opts := read_open(action, false)!
			opened := a.area_open(view, AreaOpen{
				...opts
				focused: group.group
				tab: if opts.tab == 'pending' { 'pending' } else { 'kept' }
			}, fresh)!
			id := view.pane()
			displaced := opened.tree.containing(current) == none
			same := current == id && (a.views[current] or { AreaView{} }).piece == view.piece
			how := contracts.area_navigation(opts.focus, same, displaced, narrow, current != transcript_id)
			return opened.at_view(if opts.focus { id } else { current }, how, fresh)
		}
		'close' {
			gone := area_list(field(action, 'closed'))!
			closed, next := a.area_close(gone, current, fresh)
			pick := contracts.area_close_move(next != current, narrow, closed.recent.len > 0)
			if pick == 0 { return closed.at_view(current, 0, fresh) }
			target := if pick == 1 { next } else if pick == 2 { closed.recent[0] } else { transcript_id }
			return closed.at_view(target, 2, fresh)
		}
		'activate' {
			id := edit_id(action, 'pane', false)!
			by := str_field(action, 'by')
			if by !in ['tab', 'press'] || a.tree.containing(id) == none { return error(invalid_panes) }
			how := contracts.area_navigation(current != id, false, by == 'press', narrow,
				current != transcript_id && id != transcript_id)
			return a.at_view(id, how, fresh)
		}
		'piece' {
			id := edit_id(action, 'pane', false)!
			how := str_field(action, 'how')
			if how !in ['push', 'replace'] { return error(invalid_panes) }
			view := a.views[id] or { AreaView{} }
			step := contracts.area_piece_move(id in a.views, view.tabs == 'each', id == current,
				id == str_field(row, 'pending'), how == 'push', narrow, current != transcript_id)
			if step == 0 { return a.at_view(current, 0, fresh) }
			if step == 1 {
				grid, _ := a.changed(raw, fresh)!
				return grid.at_view(current, 0, fresh)
			}
			next := AreaView{ ...view, piece: area_list(field(action, 'piece'))! }
			if next.pane().len > 256 { return error(invalid_panes) }
			grid := a.area_open(next, read_open(action, true)!, fresh)!
			return grid.at_view(next.pane(), step - 1, fresh)
		}
		else { return error(invalid_panes) }
	}
}

pub fn (a SessionArea) move_area(raw json2.Any) !AreaMove {
	if raw is map[string]json2.Any && str_field(raw, 'kind') == 'navigate' {
		result := a.navigate(raw, 'g-' + cryptorand.bytes(8)!.hex())!
		result.grid.checked()!
		return result
	}
	grid, focus := a.change_area(raw)!
	return AreaMove{ grid: grid, focus: focus }
}
