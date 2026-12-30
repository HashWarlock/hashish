module dashboard

import hashish.internal.model { field, str_field }
import json2

fn edit_id(row map[string]json2.Any, key string, optional bool) !string {
	value := field(row, key)
	if optional && value is json2.Null { return '' }
	if value !is string { return error(invalid_panes) }
	id := value.str()
	if id.len !in 1 .. 257 || id.contains('\x00') {
		return error(invalid_panes)
	}
	return id
}

// Only edits cross the map boundary. Clients cannot import an arbitrary
// tree, choose a fresh group ID or specify which panes are visible.
fn decode_edit(raw json2.Any) !PaneEdit {
	if raw !is map[string]json2.Any { return error(invalid_panes) }
	row := raw.as_map()
	op := str_field(row, 'kind')
	if op == 'resize' {
		axis := str_field(row, 'direction')
		share := pane_number(field(row, 'share'))!
		if row.len != 5 || axis !in ['row', 'column'] || share < 0 || share > 1 {
			return error(invalid_panes)
		}
		return PaneEdit{ op: op, direction: axis, first: edit_id(row, 'first', false)!, second: edit_id(row, 'second', false)!, share: share }
	}
	if op in ['close', 'seed'] {
		key := if op == 'seed' { 'tabs' } else { 'closed' }
		list := field(row, key)
		if row.len != 2 + int(op == 'close' && 'focused' in row) || list !is []json2.Any || list.as_array().len !in 1 .. 49 {
			return error(invalid_panes)
		}
		mut closed := []string{}
		for entry in list.as_array() {
			if entry !is string { return error(invalid_panes) }
			id := entry.str()
			if id.len !in 1 .. 257 || id.contains('\x00') {
				return error(invalid_panes)
			}
			closed << id
		}
		if op == 'seed' { return PaneEdit{ op: op, tabs: closed } }
		return PaneEdit{ op: op, closed: closed, focused: edit_id(row, 'focused', true)! }
	}
	if 'pane' !in row { return error(invalid_panes) }
	pane := edit_id(row, 'pane', op == 'zoom')!
	match op {
		'activate', 'focus', 'zoom', 'keep', 'mark' {
			if row.len != 2 { return error(invalid_panes) }
			return PaneEdit{ op: op, pane: pane }
		}
		'open' {
			if row.len != 2 + int('anchor' in row) { return error(invalid_panes) }
			return PaneEdit{ op: op, pane: pane, anchor: edit_id(row, 'anchor', true)! }
		}
		'replace' {
			if row.len != 3 { return error(invalid_panes) }
			return PaneEdit{ op: op, pane: pane, anchor: edit_id(row, 'next', false)! }
		}
		'tab', 'pending', 'move', 'split' {
			group := edit_id(row, 'paneGroup', false)!
			if op in ['tab', 'pending'] && row.len == 3 {
				return PaneEdit{ op: op, pane: pane, group: group }
			}
			if row.len != 4 { return error(invalid_panes) }
			if op == 'move' && 'before' in row {
				return PaneEdit{ op: op, pane: pane, group: group, anchor: edit_id(row, 'before', true)! }
			}
			edge := str_field(row, 'edge')
			if op != 'split' || edge !in ['left', 'right', 'top', 'bottom'] {
				return error(invalid_panes)
			}
			return PaneEdit{ op: op, pane: pane, group: group, direction: edge }
		}
		else { return error(invalid_panes) }
	}
}

fn (n PaneNode) visible_tree(visible map[string]bool) PaneNode {
	gone := n.order().filter(it !in visible)
	if gone.len == 0 { return n }
	return n.prune(gone, true).tidy() or { initial_panes() }
}
