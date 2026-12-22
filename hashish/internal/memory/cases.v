module memory

import hashish.internal.catalog { GraphBuilder }
import hashish.internal.contracts
import hashish.internal.knowledge
import hashish.internal.model { Graph, encode, field, str_field }
import hashish.internal.schema { catalog_blank }
import hashish.internal.storage { connect_sqlite, local, object_from, write_new }
import json2
import os
import time

// This log is authoritative, unlike the disposable FTS snapshot. Catalog sync
// never rebuilds it. Sequence numbers, not wall clocks, determine event order.
pub const lifecycle_database = '.hashstack/lifecycle.sqlite'
const lifecycle_pragmas = 'PRAGMA trusted_schema = OFF; PRAGMA busy_timeout = 5000;'
const lifecycle_schema = "
CREATE TABLE IF NOT EXISTS events (
  seq INTEGER PRIMARY KEY, product TEXT NOT NULL, entity TEXT NOT NULL,
  action TEXT NOT NULL, actor TEXT NOT NULL, at TEXT NOT NULL, payload TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS history ON events(product, entity, seq);
CREATE UNIQUE INDEX IF NOT EXISTS once_per_entity ON events(product, entity, action)
  WHERE action != 'case.message';
"

fn lifecycle_path(root string) !string {
	for suffix in ['-journal', '-wal', '-shm'] {
		local(root, lifecycle_database + suffix)!
	}
	return local(root, lifecycle_database)!
}

pub fn lifecycle_required(tool string) []string {
	return match tool {
		'case.open' { ['id', 'stage', 'description'] }
		'case.message' { ['id', 'message'] }
		'case.decide' { ['id', 'message', 'reason', 'why'] }
		'case.close', 'case.get' { ['id'] }
		'memory.record' { ['id', 'stage', 'description', 'evidence'] }
		else { []string{} }
	}
}

// Links are exact graph IDs (kind:key), never paths or executable queries.
// The orchestrator checks the target against the current product context.
fn lifecycle_args(tool string, args map[string]json2.Any) !string {
	required := lifecycle_required(tool)
	if required.len == 0 { return error('Unknown lifecycle tool') }
	for key in required {
		if key !in args {
			return error('Missing ${key} for ${tool}')
		}
	}
	if tool == 'case.open' && ('topic' in args || 'intent' in args) {
		if !knowledge.slug(str_field(args, 'topic')) || !knowledge.slug(str_field(args, 'intent')) {
			return error('Expected both topic and intent as lowercase slugs')
		}
	}
	for key, value in args {
		if key == 'links' && tool in ['case.open', 'memory.record'] {
			if value !is []json2.Any || value.as_array().len > 64 {
				return error('links must be an array of up to 64 node IDs')
			}
			mut seen := map[string]bool{}
			for link in value.as_array() {
				target := link.str()
				if link !is string || !target.contains(':') || target.len > 1024
					|| target.contains_any('\x00\r\n') || catalog_blank(target.all_before(':'))
					|| catalog_blank(target.all_after_first(':')) || target in seen {
					return error('Expected unique links in kind:key form')
				}
				seen[target] = true
			}
			continue
		}
		if key !in required && !(tool == 'case.close' && key == 'message')
			&& !(tool == 'case.open' && key in ['topic', 'intent', 'outcome', 'check', 'alternative']) {
			return error('Unknown argument for ${tool}: ${key}')
		}
		if value !is string || catalog_blank(value.str()) || value.str().contains('\x00')
			|| value.str().len > 16384 {
			return error('${key} must be a nonblank string of at most 16384 bytes')
		}
	}
	id := str_field(args, 'id')
	if id.len > 128 || !id.bytes().all(it.is_alnum() || it in [`-`, `.`, `_`]) {
		return error('Invalid lifecycle ID')
	}
	return tool.all_before('.') + ':' + id
}

// Both writes and replay use the same transition. Only the verified decision
// can grant a transition. The remaining branches explain a rejection.
fn lifecycle_transition(last string, tool string) !string {
	match contracts.lifecycle_next(last, tool) {
		contracts.lifecycle_open { return 'open' }
		contracts.lifecycle_decided { return 'decided' }
		contracts.lifecycle_closed { return 'closed' }
		contracts.lifecycle_observation { return '' }
		else {}
	}
	if tool in ['memory.record', 'case.open'] {
		return error('Lifecycle ID already exists')
	} else if last == '' {
		return error('Case not found')
	} else if last == 'case.close' {
		return error('Case is closed')
	} else if tool == 'case.decide' {
		return error('Only an open case can be decided')
	} else if tool == 'case.close' {
		return error('Only a decided case can be closed')
	}
	return error('Invalid lifecycle transition')
}

// Replaying a given stream yields the same projection for case.get and for
// graph traversal. The opening statement and closing event stay in the log.
fn lifecycle_record(rows [][]string) !map[string]json2.Any {
	if rows.len == 0 {
		return error('Case not found')
	}
	mut result := map[string]json2.Any{}
	mut log := []json2.Any{}
	mut last := ''
	for row in rows {
		entity, action, actor, at := row[0], row[1], row[2], row[3]
		args := object_from(row[4], lifecycle_database)!
		if lifecycle_args(action, args)! != entity || action == 'case.get' {
			return error('Invalid lifecycle event')
		}
		status := lifecycle_transition(last, action)!
		if action != 'case.message' { last = action }
		if action in ['case.open', 'memory.record'] {
			result = args.clone()
			if 'links' !in result { result['links'] = []json2.Any{} }
			if action == 'memory.record' {
				if rows.len != 1 { return error('Duplicate lifecycle observation') }
				result['actor'] = actor
				result['at'] = at
				return result
			}
			result['decision'] = ''
			result['reason'] = ''
			result['why'] = ''
		} else if action == 'case.decide' {
			result['decision'] = field(args, 'message')
			result['reason'] = field(args, 'reason')
			result['why'] = field(args, 'why')
		}
		result['status'] = status
		log << json2.Any({
			'event':   json2.Any(action)
			'actor':   actor
			'at':      at
			'message': str_field(args, if action == 'case.open' { 'description' } else { 'message' })
		})
	}
	result['messageLog'] = log
	return result
}

const lifecycle_select = 'SELECT entity, action, actor, at, payload FROM events WHERE product = ?'

// Called after broker authorization. Writers acquire the SQLite lock before
// checking the last transition, so two actors cannot decide the same case.
pub fn memory_tool(root string, product_id string, actor string, tool string, args map[string]json2.Any) !json2.Any {
	if catalog_blank(actor) || catalog_blank(product_id) {
		return error('Product and actor are required')
	}
	entity := lifecycle_args(tool, args)!
	path := lifecycle_path(root)!
	if !os.exists(path) && tool !in ['case.open', 'memory.record'] {
		return error('Case not found')
	}
	if tool == 'case.get' {
		mut db := connect_sqlite(path, storage.sqlite_read_only)!
		defer { db.close() }
		db.exec(lifecycle_pragmas)!
		rows := db.query(lifecycle_select + ' AND entity = ? ORDER BY seq', [
			product_id,
			entity,
		])!
		return lifecycle_record(rows)!
	}
	os.mkdir_all(os.dir(path), mode: 0o700)!
	ignore := local(root, '.hashstack/.gitignore')!
	if !os.exists(ignore) { write_new(ignore, '*\n')! }
	mut db := connect_sqlite(path, storage.sqlite_read_write_create)!
	defer { db.close() }
	db.exec(lifecycle_pragmas)!
	db.exec(lifecycle_schema)!
	db.exec('BEGIN IMMEDIATE')!
	rows := db.query("SELECT action FROM events WHERE product = ? AND entity = ?
		AND action != 'case.message' ORDER BY seq DESC LIMIT 1", [product_id, entity])!
	last := if rows.len == 0 { '' } else { rows[0][0] }
	status := lifecycle_transition(last, tool)!
	insert := db.prepare('INSERT INTO events (product, entity, action, actor, at, payload)
		VALUES (?, ?, ?, ?, ?, ?)')!
	defer { insert.close() }
	at := time.utc().format_ss_milli().replace(' ', 'T') + 'Z'
	insert.insert_one([product_id, entity, tool, actor, at, encode(args)],
		'Lifecycle event was not recorded')!
	db.commit()!
	// A grant to append a message does not confer access to prior messages.
	mut receipt := {
		'id': field(args, 'id')
	}
	if tool != 'memory.record' {
		receipt['status'] = status
	}
	return receipt
}

// Graph delta for the harness only. The product and historical references
// may live in other layers, so the caller resolves them after composition.
pub fn memory_graph(root string, product_id string) !Graph {
	path := lifecycle_path(root)!
	if !os.exists(path) { return Graph{} }
	mut db := connect_sqlite(path, storage.sqlite_read_only)!
	defer { db.close() }
	db.exec(lifecycle_pragmas)!
	rows := db.query(lifecycle_select + ' ORDER BY entity, seq', [product_id])!
	mut b := GraphBuilder{ root: root, main_id: 'product:' + product_id }
	mut start := 0
	for start < rows.len {
		entity := rows[start][0]
		mut end := start + 1
		for end < rows.len && rows[end][0] == entity { end++ }
		record := lifecycle_record(rows[start..end])!
		kind := entity.all_before(':')
		relation := if kind == 'case' { 'tracks' } else { 'remembers' }
		id := b.own(relation, kind, str_field(record, 'id'), str_field(record, 'description').limit(120),
			record, lifecycle_database)!
		for link in field(record, 'links').as_array() {
			b.link(id, 'references', link.str())
		}
		start = end
	}
	return b.snapshot(map[string]json2.Any{}, lifecycle_database)
}
