module durable

// pi_sqlite.sql is generated from Pi Durable's immutable migrations.
// See docs/vroom/PI-LICENSE and scripts/vroom-sqlite-conformance.mjs.
import hashish.internal.contracts
import hashish.internal.sqlite

const pi_invalid = 'Invalid Durable SQLite session'
const pi_corrupt = 'Incompatible or corrupt Durable SQLite database'

struct PiSchema {
	prefix string
	steps  [][]string
}

fn pi_schema(prefix string) !PiSchema {
	if prefix.len > 64 || prefix.to_lower().starts_with('sqlite_')
		|| (prefix.len > 0 && prefix[0].is_digit())
		|| !prefix.bytes().all(it.is_alnum() || it == `_`) {
		return error(pi_invalid)
	}
	source := $embed_file('@VMODROOT/hashish/internal/durable/pi_sqlite.sql').to_string()
	mut steps := [][]string{}
	for section in source.replace('\r\n', '\n').replace('PiPrefix_', prefix).split('-- version ')[1..] {
		if section.all_before('\n') != steps.len.str() { return error(pi_invalid) }
		steps << section.all_after('\n').trim_space().trim_right(';').split(';\n')
	}
	if steps.len != 4 { return error(pi_invalid) }
	return PiSchema{prefix, steps}
}

// Compare the exact pinned tables and indexes, including CHECK clauses.
// Other prefixes may coexist. Reject extra objects on these tables, such
// as a trigger that could rewrite an unrelated product during migration.
fn (s &PiSchema) matches(db &sqlite.Connection, version int) !bool {
	if version < 0 || version > 3 { return false }
	mut expected := map[string]string{}
	mut tables := []string{}
	for step in 0 .. 2 {
		for ddl in s.steps[step] {
			if !ddl.starts_with('CREATE ') { continue }
			name := ddl.fields()[2]
			if ddl.starts_with('CREATE TABLE ') { tables << name }
			if step <= version { expected[name] = ddl }
		}
	}
	if version >= 2 {
		name := s.prefix + 'tasks'
		expected[name] = s.steps[2][0].replace(name + '_v2', '"' + name + '"')
	}
	rows := db.query_limited('SELECT name,sql FROM sqlite_schema WHERE tbl_name COLLATE NOCASE IN (?,?,?,?,?,?,?,?,?) AND sql IS NOT NULL',
		tables, expected.len, 131072)!
	if rows.len != expected.len { return false }
	for row in rows {
		if row[0] !in expected || expected[row[0]] != row[1].replace('\r\n', '\n') { return false }
		expected.delete(row[0])
	}
	return expected.len == 0
}

fn pi_number(raw string) !i64 {
	n := raw.i64()
	if n.str() != raw || n < -jsonl_safe_max || n > jsonl_safe_max + 1 { return error(pi_corrupt) }
	return n
}

fn (s &PiSchema) check(db &sqlite.Connection, create bool, writer bool) ! {
	if create {
		if !writer || db.query_limited('SELECT name FROM sqlite_schema LIMIT 1', [], 1, 128)!.len != 0 {
			return error(pi_invalid)
		}
		for ddl in s.steps[0] { db.exec(ddl)! }
	}
	table := s.prefix + 'durable_schema'
	// Validate the version table before querying it. A view or virtual
	// table supplied in its place must never be evaluated.
	meta := db.query_limited("SELECT sql FROM sqlite_schema WHERE type='table' AND name=?", [table], 1, 2048)!
	if meta.len != 1 || meta[0][0].replace('\r\n', '\n') != s.steps[0][0] {
		return error(pi_corrupt)
	}
	for _ in 0 .. 4 {
		rows := db.query_limited('SELECT singleton, version FROM ${table}', [], 1, 24)!
		if rows.len != 1 || rows[0][0] != '1' { return error(pi_corrupt) }
		version := pi_number(rows[0][1])!
		if version < 0 || version > 3 { return error(pi_corrupt) }
		step := contracts.pi_schema_step(int(version), s.matches(db, int(version))!, writer)
		if step < 0 { return error(pi_corrupt) }
		if step == 0 { return }
		for ddl in s.steps[step] { db.exec(ddl)! }
		pi_one(db, 'UPDATE ${table} SET version=? WHERE singleton=1 AND version=?',
			[step.str(), version.str()])!
	}
	return error(pi_corrupt)
}

fn pi_one(db &sqlite.Connection, statement string, args []string) ! {
	stmt := db.prepare(statement)!
	defer { stmt.close() }
	stmt.insert_one(args, pi_corrupt)!
}
