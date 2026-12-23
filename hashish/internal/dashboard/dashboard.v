module dashboard

import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, parse_json, sorted_keys, str_field, string_list, strings_any, valid_principal }
import hashish.internal.schema { catalog_blank, schema_integer }
import hashish.internal.storage { private_sqlite_path, private_sqlite_reader, private_sqlite_writer }
import json2
import os

pub const database = '.hashstack/dashboard.sqlite'
pub const conflict = 'Dashboard revision conflict'
const pragmas = 'PRAGMA trusted_schema = OFF; PRAGMA busy_timeout = 5000;'
const definition = '
CREATE TABLE IF NOT EXISTS dashboards (
  scope TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL CHECK(revision BETWEEN 1 AND 2147483647),
  theme TEXT NOT NULL, tiles TEXT NOT NULL
);'

struct Board {
	key     string
	visible map[string]bool
}

// Only the engine supplies cards. Match complete IDs against the authorized
// set, never interpret a client-provided string as a product or a file path.
fn board(user string, cards []json2.Any) !Board {
	if !valid_principal(user) || cards.len !in 1 .. 17 {
		return error('Invalid dashboard scope')
	}
	mut ids := []string{}
	mut visible := map[string]bool{}
	for value in cards {
		card := value.as_map()
		product := str_field(card, 'id')
		permissions := string_list(card, 'permissions')
		if product.len > 128 || catalog_blank(product) || product.contains('\x00')
			|| product in ids || 'map.view' !in permissions {
			return error('Invalid dashboard product')
		}
		ids << product
		visible['product:' + product] = true
		cases := 'case.get' in permissions
		rooms := 'vroom.read' in permissions
		for kind in ['cases', 'components', 'connectors', 'standards', 'agents', 'skills', 'tools',
			'rooms'] {
			if contracts.dashboard_metric(kind, cases, rooms) {
				visible['metric:' + product + ':' + kind] = true
			}
		}
		if !rooms { continue }
		for room in field(card, 'vrooms').as_array() {
			summary := room.as_map()
			id := str_field(summary, 'id')
			archived := field(summary, 'archived')
			if id.len == 36 && str_field(summary, 'product') == product
				&& archived is bool && !archived {
				visible['room:' + product + ':' + id] = true
			}
		}
	}
	key := digest({
		'user':     json2.Any(user)
		'products': strings_any(sorted_keys(ids))
	})
	return Board{key, visible}
}

fn response(revision i64, theme string, tiles []json2.Any) json2.Any {
	return {
		'revision': json2.Any(revision)
		'theme':    theme
		'tiles':    tiles
	}
}

fn (b Board) project(fields int, theme string, tiles json2.Any, saving bool) ![]json2.Any {
	if tiles !is []json2.Any || !contracts.dashboard_settings(fields, theme, tiles.as_array().len) {
		return error('Invalid dashboard preferences')
	}
	mut seen := map[string]bool{}
	mut panes := map[string]string{}
	mut result := []json2.Any{}
	for item in tiles.as_array() {
		if item !is map[string]json2.Any { return error('Invalid dashboard tile') }
		tile := item.as_map()
		id := str_field(tile, 'id')
		size := str_field(tile, 'size')
		has_pane := 'pane' in tile
		valid, include := contracts.dashboard_tile(tile.len, size, id in seen, id in b.visible, saving,
			has_pane)
		if id == '' || !valid { return error('Invalid or inaccessible dashboard tile') }
		seen[id] = true
		if has_pane {
			path := field(tile, 'pane')
			if path !is string { return error('Invalid dashboard pane') }
			panes[id] = path
		}
		if include {
			result << json2.Any({
				'id':   json2.Any(id)
				'size': size
			})
		}
	}
	if panes.len == 0 { return result }
	if panes.len != seen.len { return error('Every split dashboard tile requires a pane') }
	// Validate all stored leaves before filtering. Rebuild paths in the
	// caller's tile order so keyboard navigation stays stable.
	paths := pane_paths(panes, b.visible)!
	for i, item in result {
		mut tile := item.as_map().clone()
		tile['pane'] = paths[str_field(tile, 'id')]!
		result[i] = json2.Any(tile)
	}
	return result
}

pub fn read(root string, user string, cards []json2.Any) !json2.Any {
	b := board(user, cards)!
	empty := response(0, 'paper', [])
	path := private_sqlite_path(root, database)!
	if !os.exists(path) { return empty }
	mut db := private_sqlite_reader(root, database)!
	defer { db.close() }
	db.exec(pragmas + 'BEGIN;')!
	// A first writer may still be committing the schema and initial row.
	if db.query('SELECT 1 FROM sqlite_master LIMIT 1', [])!.len == 0 { return empty }
	rows := db.query('SELECT revision,theme,tiles FROM dashboards WHERE scope = ?', [b.key])!
	if rows.len == 0 { return empty }
	row := rows[0]
	revision := row[0].i64()
	if revision.str() != row[0] || revision < 1 || revision > 2147483647 || row[2].len > 65536 {
		return error('Invalid stored dashboard')
	}
	return response(revision, row[1], b.project(3, row[1], parse_json(row[2])!, false)!)
}

pub fn save(root string, user string, cards []json2.Any, args map[string]json2.Any) !json2.Any {
	b := board(user, cards)!
	expected, outside := schema_integer(field(args, 'revision'))
	if outside != 0 || expected < 0 || expected > 2147483647 {
		return error('Invalid dashboard revision')
	}
	theme := str_field(args, 'theme')
	tiles := b.project(args.len, theme, field(args, 'tiles'), true)!
	payload := encode(tiles)
	if payload.len > 65536 { return error('Dashboard too large') }
	mut db := private_sqlite_writer(root, database)!
	defer { db.close() }
	// Serialize the compare and replace so concurrent tabs never lose an edit.
	db.exec(pragmas + 'PRAGMA synchronous = FULL; BEGIN IMMEDIATE;')!
	db.exec(definition)!
	rows := db.query('SELECT revision FROM dashboards WHERE scope = ?', [b.key])!
	current := if rows.len == 0 { i64(0) } else { rows[0][0].i64() }
	next := contracts.dashboard_revision(expected, current)
	if next == -1 { return error(conflict) }
	stmt := db.prepare('INSERT OR REPLACE INTO dashboards(scope,revision,theme,tiles) VALUES (?,?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([b.key, next.str(), theme, payload], 'Dashboard preferences not saved')!
	db.commit()!
	return response(next, theme, tiles)
}
