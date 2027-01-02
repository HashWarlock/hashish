module dashboard

import crypto.rand as cryptorand
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, str_field, unique_json_keys }
import hashish.internal.schema { schema_integer }
import hashish.internal.storage { private_sqlite_path, private_sqlite_reader, private_sqlite_writer }
import json2
import os

const pane_definition = '
CREATE TABLE IF NOT EXISTS pane_trees (
 scope TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL CHECK(revision BETWEEN 1 AND 2147483647),
 state TEXT NOT NULL
);'

const pane_snapshot = 'SELECT revision,state FROM pane_trees WHERE scope = ?'

fn restore_panes(rows [][]string) !(i64, PaneNode) {
	if rows.len == 0 { return i64(0), initial_panes() }
	if rows.len != 1 || rows[0].len != 2 { return error(invalid_panes) }
	row := rows[0]
	rev := row[0].i64()
	if rev.str() != row[0] || rev < 1 || rev > 2147483647 || row[1].len > 65536 {
		return error(invalid_panes)
	}
	raw := parse_json(row[1])!
	if !unique_json_keys(row[1], raw) { return error(invalid_panes) }
	return rev, parse_panes(raw)!
}

fn (b Board) show_panes(revision i64, result PaneOutcome) json2.Any {
	view := result.tree.visible_tree(b.visible)
	mut neighbours := map[string]json2.Any{}
	for row in view.groups() {
		mut entries := map[string]json2.Any{}
		for dir in ['left', 'right', 'up', 'down'] {
			if near := view.neighbour(row.active, dir) { entries[dir] = near.active }
		}
		neighbours[row.group] = entries
	}
	focus := if result.focus in b.visible { result.focus } else { '' }
	replaced := if result.replaced in b.visible { result.replaced } else { '' }
	return {
		'revision':   json2.Any(revision)
		'tree':       view.json_tree()
		'focus':      pane_string(focus)
		'replaced':   pane_string(replaced)
		'neighbours': neighbours
		'dividers': view.dividers()
	}
}

// Depth-first boundaries of the authorized projection. Report the actual
// range in the split's units, even where a divider cannot move at all.
fn (n PaneNode) dividers() []json2.Any {
	mut bounds := []json2.Any{}
	for i, child in n.children {
		if i > 0 {
			a, b := n.sizes[i - 1], n.sizes[i]
			low, high := divider_bounds(a, b)
			bounds << json2.Any({
				'first': json2.Any(n.children[i - 1].groups()[0].group)
				'second': child.groups()[0].group
				'min': low
				'max': high
				'fixed': high <= low
			})
		}
		bounds << child.dividers()
	}
	return bounds
}

pub fn read_panes(root string, user string, cards []json2.Any) !json2.Any {
	b := board(user, cards)!
	empty := b.show_panes(0, PaneOutcome{ tree: initial_panes() })
	path := private_sqlite_path(root, database)!
	if !os.exists(path) { return empty }
	mut db := private_sqlite_reader(root, database)!
	defer { db.close() }
	db.exec(pragmas + 'BEGIN;')!
	if db.query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='pane_trees'", [])!.len == 0 {
		return empty
	}
	rev, tree := restore_panes(db.query_limited(pane_snapshot, [b.key], 1, 65568)!)!
	return b.show_panes(rev, PaneOutcome{ tree: tree })
}

fn (b Board) admits_edit(tree PaneNode, e PaneEdit) bool {
	mut visible := true
	for id in [e.pane, e.anchor, e.focused] {
		if id != '' && id !in b.visible { visible = false }
	}
	for id in e.closed {
		if id !in b.visible { visible = false }
	}
	shown := tree.visible_tree(b.visible)
	mut target := true
	for id in [e.group, e.first, e.second] {
		if id != '' && (shown.named(id) == none || tree.named(id) == none) { target = false }
	}
	if e.op == 'tab' {
		return contracts.pane_append_allowed(tree.order().len, tree.containing(e.pane) != none,
			visible, target)
	}
	known := e.op in ['focus', 'open', 'pending', 'zoom', 'close', 'resize', 'activate', 'keep', 'mark',
		'move', 'split', 'replace']
	return contracts.pane_edit_allowed(known, visible, target, e.closed.len)
}

// Always edit the private tree, never the reduced view sent to the
// client. Check membership changes again before committing. In
// particular, opening a preview may implicitly replace an old tab.
fn (b Board) can_commit_panes(tree PaneNode, changed PaneNode, next i64, size int) bool {
	before := tree.order()
	after := changed.order()
	mut retained := true
	mut authorized := true
	for id in before {
		if !contracts.pane_tab_transition(true, id in after, id in b.visible) { retained = false }
	}
	for id in after {
		if !contracts.pane_tab_transition(id in before, true, id in b.visible) {
			authorized = false
		}
	}
	return contracts.pane_commit_allowed(next > 0, retained, authorized, after.len, size)
}

pub fn save_panes(root string, user string, cards []json2.Any, args map[string]json2.Any) !json2.Any {
	b := board(user, cards)!
	expected, outside := schema_integer(field(args, 'revision'))
	if args.len != 3 || str_field(args, 'view') != 'panes' || outside != 0 || expected < 0 || expected > 2147483647 {
		return error(invalid_panes)
	}
	edit := decode_edit(field(args, 'edit'))!
	mut db := private_sqlite_writer(root, database)!
	defer { db.close() }
	db.exec(pragmas + 'PRAGMA synchronous = FULL; BEGIN IMMEDIATE;')!
	// A grouped layout can be the user's first preference. Keep the
	// original dashboard table available to readers on the same database.
	db.exec(definition)!
	db.exec(pane_definition)!
	current, tree := restore_panes(db.query_limited(pane_snapshot, [b.key], 1, 65568)!)!
	next := contracts.dashboard_revision(expected, current)
	if next == -1 { return error(conflict) }
	if edit.op == 'seed' {
		seen := tab_set(edit.tabs)
		if !contracts.pane_seed_allowed(current, edit.tabs.len, seen.len == edit.tabs.len,
			edit.tabs.all(it in b.visible)) {
			return error(invalid_panes)
		}
	} else if !b.admits_edit(tree, edit) {
		return error(invalid_panes)
	}
	fresh := 'g-' + cryptorand.bytes(8)!.hex()
	if tree.named(fresh) != none { return error(invalid_panes) }
	mut result := tree.edit(edit, fresh)
	// The host follows a moved tab just like a keyboard focus change.
	// Persist the end of zoom in the same revision as the move or split.
	if edit.op in ['move', 'split'] {
		if from := tree.containing(edit.pane) {
			if from.zoomed {
				result = PaneOutcome{ ...result, tree: result.tree.focus_tab(edit.pane) }
			}
		}
	}
	state := encode(result.tree.json_tree())
	if !b.can_commit_panes(tree, result.tree, next, state.len) {
		return error(invalid_panes)
	}
	// Reopen exactly the bytes that would be committed. Reject invalid
	// depth, duplicate tabs and unusable sizes before touching the row.
	persisted := parse_panes(parse_json(state)!)!
	stmt := db.prepare('INSERT OR REPLACE INTO pane_trees(scope,revision,state) VALUES (?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([b.key, next.str(), state], 'Pane layout not saved')!
	db.commit()!
	return b.show_panes(next, PaneOutcome{ ...result, tree: persisted })
}
