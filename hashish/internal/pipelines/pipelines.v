module pipelines

import hashish.internal.contracts
import hashish.internal.delivery
import hashish.internal.inventory
import hashish.internal.model { digest, field, parse_json, render, str_field, valid_digest }
import hashish.internal.storage { private_sqlite_reader, private_sqlite_writer, write_new }
import json2
import os
import time

const database = '.hashstack/pipelines.sqlite'
const settings = 'PRAGMA trusted_schema = OFF; PRAGMA busy_timeout = 5000;'
const tables = 'CREATE TABLE IF NOT EXISTS runs (
	seq INTEGER PRIMARY KEY,
	digest TEXT NOT NULL, at TEXT NOT NULL, body TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS pipeline_digest ON runs(digest);'
const version = 'hashish.pipeline-board/v1'
const board = $embed_file('@VMODROOT/hashish/internal/pipelines/board.html').to_string()

fn input_file(path string) !json2.Any {
	if !os.is_file(path) || os.file_size(path) > 8 * 1024 * 1024 {
		return error('Choose a local JSON file of at most 8 MiB')
	}
	body := os.read_file(path)!
	if body.len > 8 * 1024 * 1024 { return error('Pipeline input exceeds 8 MiB') }
	return parse_json(body) or { return error('Expected strict JSON in pipeline input') }
}

fn build(input json2.Any) !json2.Any {
	system := inventory.normalize(input)!
	result := delivery.run(system)!
	mut doc := {
		'schema':    json2.Any(version)
		'inventory': system
		'delivery':  result
		'ready':     field(result.as_map(), 'ready')
	}
	doc['digest'] = digest(doc)
	return doc
}

// Keep historical evidence independent of later changes to rules and guidance.
fn checked(text string, expected string) !json2.Any {
	data := parse_json(text)!
	if data !is map[string]json2.Any { return error('Invalid pipeline snapshot') }
	mut body := data.as_map().clone()
	actual := str_field(body, 'digest')
	body.delete('digest')
	system := inventory.validate(field(body, 'inventory'))!.as_map()
	mut result := field(body, 'delivery').as_map().clone()
	delivery_id := str_field(result, 'digest')
	result.delete('digest')
	if str_field(result, 'schema') != delivery.schema || delivery_id != digest(result) {
		return error('Invalid delivery report')
	}
	valid := valid_digest(expected) && str_field(body, 'schema') == version && body.len == 4
		&& field(body, 'ready') is bool && field(result, 'ready') is bool
	linked := valid_digest(str_field(system, 'digest')) && str_field(system, 'digest') == str_field(result, 'inventoryDigest')
	if !contracts.pipeline_snapshot(valid, actual == expected && digest(body) == actual,
		linked, field(result, 'ready').bool(), field(body, 'ready').bool()) {
		return error('Pipeline snapshot integrity check failed')
	}
	return data
}

fn persist(root string, value json2.Any) ! {
	body := render(value, .canonical)
	id := str_field(value.as_map(), 'digest')
	checked(body, id)!
	mut db := private_sqlite_writer(root, database)!
	defer { db.close() }
	db.exec(settings + 'PRAGMA synchronous = FULL; BEGIN IMMEDIATE;')!
	db.exec(tables)!
	last := db.query('SELECT digest,body FROM runs ORDER BY seq DESC LIMIT 1', [])!
	if last.len > 0 && last[0][0] == id {
		if last[0][1] != body { return error('Existing pipeline snapshot is inconsistent') }
		db.commit()!
		return
	}
	stmt := db.prepare('INSERT INTO runs(digest,at,body) VALUES(?,?,?)')!
	defer { stmt.close() }
	at := time.utc().format_ss_milli().replace(' ', 'T') + 'Z'
	stmt.insert_one([id, at, body], 'Pipeline run was not recorded')!
	db.commit()!
}

fn load(root string, selector string) !json2.Any {
	if selector != '' && !valid_digest(selector) {
		return error('Expected a pipeline SHA-256 digest')
	}
	mut db := private_sqlite_reader(root, database)!
	defer { db.close() }
	db.exec(settings)!
	rows := if selector == '' {
		db.query('SELECT digest,body FROM runs ORDER BY seq DESC LIMIT 1', [])!
	} else {
		db.query('SELECT digest,body FROM runs WHERE digest=? ORDER BY seq DESC LIMIT 1', [selector])!
	}
	if rows.len != 1 { return error('No matching pipeline run') }
	return checked(rows[0][1], rows[0][0])!
}

fn history(root string) !json2.Any {
	mut db := private_sqlite_reader(root, database)!
	defer { db.close() }
	db.exec(settings)!
	rows := db.query('SELECT seq,at,digest FROM runs ORDER BY seq DESC LIMIT 101', [])!
	mut entries := []json2.Any{}
	for i, row in rows {
		if i >= 100 { break }
		if !valid_digest(row[2]) { return error('Invalid pipeline history') }
		entries << json2.Any({
			'sequence': json2.Any(row[0].i64())
			'at':       row[1]
			'digest':   row[2]
		})
	}
	return {
		'runs':      json2.Any(entries)
		'truncated': rows.len > 100
	}
}

// Never interpolate source strings into HTML or executable script syntax.
fn html(snapshot json2.Any) string {
	data := render(snapshot, .canonical).replace('<', r'\u003c').replace('>', r'\u003e').replace('&', r'\u0026')
	return board.replace('%%HASHISH_DATA%%', data)
}

pub fn execute(root string, args []string) !json2.Any {
	action := args[0] or { '' }
	if !contracts.pipeline_command(action, args.len) { return error('Invalid pipeline command') }
	value := args[1] or { '' }
	match action {
		'inventory' { return inventory.normalize(input_file(value)!)! }
		'delivery' { return delivery.run(input_file(value)!)! }
		'run' {
			result := build(input_file(value)!)!
			persist(root, result)!
			return parse_json(render(result, .canonical))!
		}
		'history' { return history(root)! }
		'latest' { return load(root, '')! }
		'show' {
			if !valid_digest(value) { return error('Expected a pipeline SHA-256 digest') }
			return load(root, value)!
		}
		'export' {
			doc := load(root, '')!
			write_new(value, html(doc))!
			return {
				'digest': field(doc.as_map(), 'digest')
				'file':   json2.Any(value)
			}
		}
		else { return error('Unknown pipeline action') }
	}
}
