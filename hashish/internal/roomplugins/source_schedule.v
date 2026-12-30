module roomplugins

import hashish.internal.model
import hashish.internal.storage { private_sqlite_path, private_sqlite_reader, private_sqlite_writer }
import json2
import os

// Only public update metadata and the preference survive a restart. Never
// save a ticket, its copy, a credential or an in-flight operation here.
const checks_path = '.hashstack/source-checks.sqlite'
const checks_schema = 'CREATE TABLE checks (' +
	'scope TEXT PRIMARY KEY NOT NULL CHECK(length(scope)=71), ' +
	'revision INTEGER NOT NULL CHECK(revision BETWEEN 1 AND 2147483647), ' +
	'payload TEXT NOT NULL CHECK(length(CAST(payload AS BLOB)) BETWEEN 2 AND 1048576)' +
	') WITHOUT ROWID'

struct SourceSchedule {
	revision  int
	automatic bool = true
	last      i64
	results   map[string]json2.Any
}

fn (v SourceSchedule) payload() string {
	return model.render({
		'automatic': json2.Any(v.automatic)
		'last':      v.last
		'results':   v.results
	}, .canonical)
}

fn check_source_header(db PreferenceQuery) !bool {
	version := db.query('PRAGMA user_version', [])!
	app := db.query('PRAGMA application_id', [])!
	tables := db.query("SELECT CASE WHEN type='table' AND name='checks' AND sql=? THEN 1 ELSE 0 END
		FROM sqlite_master LIMIT 2", [checks_schema])!
	if version == [['0']] && app == [['0']] && tables.len == 0 { return false }
	if version != [['1']] || app != [['1213419653']] || tables != [['1']] {
		return error(source_unavailable)
	}
	return true
}

fn source_uint(v json2.Any) bool {
	n := v.i64()
	return n >= 0 && n <= 9007199254740991 && n.str() == model.encode(v)
}

fn check_source_payload(db PreferenceQuery, scope string) !SourceSchedule {
	rows := db.query("SELECT revision,CASE WHEN typeof(payload)='text' AND
		length(CAST(payload AS BLOB)) BETWEEN 2 AND 1048576 THEN payload ELSE '' END
		FROM checks WHERE scope=? LIMIT 2", [scope])!
	if rows.len == 0 { return SourceSchedule{} }
	if rows.len != 1 || rows[0].len != 2 { return error(source_unavailable) }
	revision := rows[0][0].int()
	payload := rows[0][1]
	row := source_object(payload, 1048576)!
	values := model.field(row, 'results')
	last := model.field(row, 'last')
	if revision < 1 || revision.str() != rows[0][0] || values !is map[string]json2.Any
		|| !source_uint(last) || model.field(row, 'automatic') !is bool {
		return error(source_unavailable)
	}
	results := values.as_map()
	if results.len > 256 { return error(source_unavailable) }
	for key, result in results {
		if key != source_key(result) || !valid_check_entry(result) {
			return error(source_unavailable)
		}
	}
	state := SourceSchedule{revision, model.field(row, 'automatic').bool(), last.i64(), results}
	if state.payload() != payload { return error(source_unavailable) }
	return state
}

fn read_source_schedule(root string, scope string) !SourceSchedule {
	path := private_sqlite_path(root, checks_path)!
	if !os.exists(path) { return SourceSchedule{} }
	mut db := private_sqlite_reader(root, checks_path)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !check_source_header(db)! { return SourceSchedule{} }
	return check_source_payload(db, scope)!
}

// Commit the complete run and its timestamp together. Another server's
// newer write wins over this stale view, including an intervening toggle.
fn (mut s SourceDesk) persist(next SourceSchedule) ! {
	if !s.authorized() || s.saved.revision >= 2147483647 { return error(source_unavailable) }
	payload := next.payload()
	if payload.len > 1048576 { return error(source_unavailable) }
	mut db := private_sqlite_writer(s.root, checks_path)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;
		PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	if !check_source_header(db)! {
		db.exec(checks_schema + '; PRAGMA application_id=1213419653; PRAGMA user_version=1;')!
	}
	before := check_source_payload(db, s.scope)!
	if s.saved.revision != before.revision || before.payload() != s.saved.payload() {
		return error(source_conflict)
	}
	stmt := db.prepare('INSERT OR REPLACE INTO checks(scope,revision,payload) VALUES(?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([s.scope, (before.revision + 1).str(), payload], source_unavailable)!
	verified := check_source_payload(db, s.scope)!
	if !s.authorized() || verified.revision != before.revision + 1 || verified.payload() != payload {
		return error(source_unavailable)
	}
	db.commit()!
	s.saved = verified
}

fn (s &SourceDesk) automatic() bool {
	if s.override is json2.Null { return s.saved.automatic }
	return source_flag(s.override, 'value')
}

fn (s &SourceDesk) schedule() json2.Any {
	return {
		'lastRunAt': json2.Any(s.saved.last)
		'automatic': s.automatic()
		'setIn':     source_value(s.override, 'setIn')
		'running':   s.checks.started > 0
	}
}

struct SourceChecks {
	started i64
mut:
	active  int
	queue   []json2.Any
	done    map[string]json2.Any
	waiters []i64
}

fn (mut s SourceDesk) check_updates(id i64) {
	if s.checks.started == 0 {
		s.checks = SourceChecks{ started: s.now, queue: s.rows.filter(check_candidate(it)) }
	}
	if id > 0 { s.checks.waiters << id }
	s.next_checks()
}

fn (mut s SourceDesk) next_checks() {
	for s.checks.room() {
		row := s.checks.queue[0]
		s.checks.queue.delete(0)
		s.checks.active++
		s.emit(0, 'check', json2.Any(source_key(row)), row)
	}
	if s.checks.active != 0 { return }
	mut results := s.saved.results.clone()
	for key, value in s.checks.done {
		if row := s.current[key] {
			if check_candidate(row) && same_source_field(row, value, 'request') && same_source_field(row, value, 'revision')
				&& same_source_artifact(source_value(row, 'running'), source_value(value, 'against')) {
				results[key] = value
			}
		}
	}
	waiters := s.checks.waiters.clone()
	at := s.checks.started
	s.checks = SourceChecks{}
	s.persist(SourceSchedule{ ...s.saved, last: at, results: results }) or {
		for id in waiters { s.reject(id, 'Could not save source checks') }
		return
	}
	for id in waiters { s.finish(id, json2.Any(s.list())) }
}

fn (mut s SourceDesk) checked(row json2.Any, reply json2.Any) {
	key := source_key(row)
	mut result := reply
	if !valid_update_result(row, reply) {
		result = source_problem('failed', 'Update check unavailable')
	}
	s.checks.done[key] = json2.Any({
		'source':    json2.Any(key)
		'against':   source_value(row, 'running')
		'request':   source_value(row, 'request')
		'revision':  source_value(row, 'revision')
		'checkedAt': s.now
		'result':    result
	})
	s.checks.active--
	s.next_checks()
}
