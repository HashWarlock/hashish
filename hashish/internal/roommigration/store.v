module roommigration

// Compatible with the frozen Chord 3 -> 4 boundary and Roam reset
// manifests at docs/vroom/upstream.json (MIT, docs/vroom/PI-LICENSE).
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { parse_json, unique_json_keys }
import hashish.internal.sqlite
import json2

const invalid = 'Incompatible or unreadable Pi Roam installation'
const wrong_schema = "Not the pre-reset build's 3 store schema"
const unknown = 'A record has a version or fingerprint which the pre-reset build does not have'
const behind = 'An older table is installed. Please start this Pi once with the pre-reset build first'
const live_task = 'Incompatible active task. Please finish it with the pre-reset build first'

struct Definition {
	origin      string
	version     int
	fingerprint string
	state       string
	summary     Form
}

struct Form {
	version     int
	fingerprint string
}

struct Table {
	origin      string
	version     int
	fingerprint string
	columns     map[string]json2.Any
	key         []string
	indexes     map[string][]string
	older       map[string]string
}

struct Manifest {
	revision          string
	tables            map[string]Table
	documents         map[string]Definition
	jobs              map[string]Definition
	durable_documents map[string]Definition @[json: 'durableDocuments']
	durable_tasks     map[string]Definition @[json: 'durableTasks']
	requests          map[string]Definition
	preferences       map[string]Definition
	kinds             map[string]Definition
	workspace_kinds   map[string]Definition @[json: 'workspaceKinds']
}

struct Catalog {
	pre    Manifest
	target Manifest
}

fn catalog() !Catalog {
	pre := json2.decode[Manifest]($embed_file('@VMODROOT/hashish/internal/roommigration/pre.json').to_string(),
		strict: true
	)!
	target := json2.decode[Manifest]($embed_file('@VMODROOT/hashish/internal/roommigration/reset.json').to_string(),
		strict: true
	)!
	if pre.revision == '' || pre.revision != target.revision || pre.tables.len != 80
		|| pre.durable_tasks.len == 0 || target.durable_documents.len == 0 {
		return error(invalid)
	}
	return Catalog{pre, target}
}

struct Store {
	db   &sqlite.Connection
	info Catalog
mut:
	tables map[string]bool
	lines  []string
}

// Quote single identifiers only. Bind every scalar. All statements are
// bounded, single-statement transactions on the newly created copy.
fn quoted(name string) string {
	return '"' + name.replace('"', '""') + '"'
}

fn (s Store) rows(statement string, args []string) ![][]string {
	return s.db.query_limited(statement, args, 100_000, 64 * 1024 * 1024)!
}

fn (s Store) write(statement string, args []string) ! {
	stmt := s.db.prepare(statement)!
	defer { stmt.close() }
	stmt.delete_rows(args)!
}

fn (s Store) one(statement string, args []string) ! {
	stmt := s.db.prepare(statement)!
	defer { stmt.close() }
	stmt.insert_one(args, invalid)!
}

fn (s Store) exists(statement string, args []string) !bool {
	return s.db.query_limited(statement + ' LIMIT 1', args, 1, 1024)!.len != 0
}

fn strict_json(text string) !json2.Any {
	if text.len > 8_388_608 || !utf8.validate_str(text) { return error(invalid) }
	mut depth := 0
	mut escaped := false
	mut inside := false
	for b in text {
		if b < 32 && (inside || b !in [9, 10, 13]) { return error(invalid) }
		if escaped {
			escaped = false
		} else if b == `"` {
			inside = !inside
		} else if inside {
			escaped = b == `\\`
		} else if b in [`{`, `[`] {
			depth++
			if depth > 64 { return error(invalid) }
		} else if b in [`}`, `]`] {
			depth--
			if depth < 0 { return error(invalid) }
		}
	}
	if depth != 0 || inside { return error(invalid) }
	value := parse_json(text)!
	if !unique_json_keys(text, value) { return error(invalid) }
	return value
}

fn (mut s Store) inspect(converting bool) ! {
	if s.rows('PRAGMA quick_check(1)', [])! != [['ok']] || s.rows('PRAGMA encoding', [])! != [['UTF-8']] {
		return error(invalid)
	}
	s.tables = map[string]bool{}
	for row in s.rows("SELECT name, type, sql FROM sqlite_master WHERE type IN ('table','trigger','view')", [])! {
		if row[1] != 'table' || row[2].trim_space().to_upper().starts_with('CREATE VIRTUAL TABLE')
			|| row[0].contains('\x00') {
			return error(invalid)
		}
		s.tables[row[0]] = true
	}
	for name in ['chord_store_schema', 'chord_meta', 'chord_tables', 'chord_documents',
		'chord_revisions', 'chord_outbox'] {
		if name !in s.tables { return error(invalid) }
	}
	schema := s.rows('SELECT version FROM chord_store_schema WHERE singleton=1', [])!
	if schema.len != 1 || !contracts.migration_schema(schema[0][0].int(), converting,
		schema[0][0] == schema[0][0].int().str()) {
		return error(wrong_schema)
	}
	if !s.exists('SELECT 1 FROM chord_meta WHERE singleton=1 AND last_seq>=0 AND next_id>=2', [])! {
		return error(invalid)
	}
}

// Always re-open the finished file to validate its catalog and history.
// No source database is ever opened for writing.
fn (mut s Store) convert() ! {
	s.db.exec('BEGIN IMMEDIATE')!
	defer { s.db.exec('ROLLBACK') or {} }
	s.inspect(true)!
	plans := s.plan_tables()!
	s.tasks(false)!
	s.prepare_data()!
	for plan in plans { s.table(plan)! }
	s.documents(true)!
	s.tasks(true)!
	s.stamps()!
	s.write('DELETE FROM chord_outbox', [])!
	s.one('UPDATE chord_meta SET outbox_floor=last_seq WHERE singleton=1', [])!
	s.one('UPDATE chord_store_schema SET version=4 WHERE singleton=1 AND version=3', [])!
	s.verify()!
	s.db.commit()!
}

fn (mut s Store) verify() ! {
	s.inspect(false)!
	s.check_tables()!
	s.documents(false)!
	if s.exists('SELECT 1 FROM chord_revisions r JOIN chord_documents d ON d.id=r.document_id WHERE r.version>d.version', [])!
		|| s.exists('SELECT 1 FROM chord_outbox', [])!
		|| s.exists('SELECT 1 FROM chord_meta WHERE last_seq!=outbox_floor', [])! {
		return error(invalid)
	}
	s.providers(false)!
}
