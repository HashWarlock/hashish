module roomplugins

import hashish.internal.contracts
import hashish.internal.model { parse_json, valid_digest }
import hashish.internal.storage { private_sqlite_path, private_sqlite_reader, private_sqlite_writer }
import json2
import os

const sources_db = '.hashstack/plugin-sources.sqlite'
const sources_table = 'CREATE TABLE installed_sources (' +
	'id INTEGER PRIMARY KEY CHECK(id=1), ' +
	'revision INTEGER NOT NULL CHECK(revision BETWEEN 1 AND 2147483647), ' +
	'payload TEXT NOT NULL CHECK(length(CAST(payload AS BLOB)) BETWEEN 2 AND 1048576)' +
	') WITHOUT ROWID'

fn sources_initialized(db PreferenceQuery) !bool {
	version := db.query('PRAGMA user_version', [])!
	app := db.query('PRAGMA application_id', [])!
	schema := db.query("SELECT CASE WHEN type='table' AND name='installed_sources'
		AND sql=? THEN 1 ELSE 0 END FROM sqlite_master LIMIT 2", [sources_table])!
	if version == [['0']] && app == [['0']] && schema.len == 0 { return false }
	if version != [['1']] || app != [['1213419602']] || schema != [['1']] {
		return error(source_invalid)
	}
	return true
}

fn valid_source_record(record InstalledRecord) ! {
	if record.layer !in 1 .. 4 || record.pending !in ['', 'install', 'remove']
		|| record.failure !in ['', 'missing', 'denied', 'candidate', 'duplicate', 'ambiguous',
			'dependencies', 'provisional', 'load'] {
		return error(source_invalid)
	}
	if record.excluded != '' && (record.layer != 3 || !copy_name(record.excluded) || record.excluded == record.copy) {
		return error(source_invalid)
	}
	pin := record.pin
	if source_pin(pin.request, parse_json(pin.artifact)!)! != pin { return error(source_invalid) }
	if record.copy == '' {
		if record.running != SourcePin{} || record.stamp != ''
			|| (record.pending == '' && record.failure == '') {
			return error(source_invalid)
		}
	} else if !copy_name(record.copy) || !valid_digest(record.stamp) || record.running != pin
		|| record.failure != '' || record.pending == 'remove' {
		return error(source_invalid)
	}
}

fn source_snapshot(db PreferenceQuery) !InstalledSnapshot {
	rows := db.query("SELECT id, revision, CASE WHEN typeof(payload)='text' AND
		length(CAST(payload AS BLOB)) BETWEEN 2 AND 1048576 THEN payload ELSE '' END
		FROM installed_sources LIMIT 2", [])!
	if rows.len == 0 { return InstalledSnapshot{} }
	if rows.len != 1 || rows[0].len != 3 || rows[0][0] != '1' { return error(source_invalid) }
	revision := rows[0][1].int()
	text := rows[0][2]
	if revision <= 0 || revision.str() != rows[0][1] || !discovery_json(text, 1048576, 6) {
		return error(source_invalid)
	}
	records := json2.decode[[]InstalledRecord](text, strict: true)!
	if records.len > 128 || json2.encode(records) != text { return error(source_invalid) }
	mut last := ''
	for record in records {
		valid_source_record(record)!
		if record.pin.source <= last { return error(source_invalid) }
		last = record.pin.source
	}
	return InstalledSnapshot{revision, records}
}

fn read_installed(root string) !InstalledSnapshot {
	path := private_sqlite_path(root, sources_db)!
	if !os.exists(path) { return InstalledSnapshot{} }
	mut db := private_sqlite_reader(root, sources_db)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !sources_initialized(db)! { return error(source_invalid) }
	return source_snapshot(db)!
}

// Each writer compares the entire prior snapshot while holding the write
// transaction. Never overwrite a concurrent follow, even with the same pins.
fn write_installed(root string, before InstalledSnapshot, next InstalledSnapshot) ! {
	if next.records.len > 128 { return error(source_invalid) }
	mut db := private_sqlite_writer(root, sources_db)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;
		PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	if !sources_initialized(db)! {
		db.exec(sources_table + '; PRAGMA application_id=1213419602; PRAGMA user_version=1;')!
	}
	if source_snapshot(db)! != before { return error(source_conflict) }
	stmt := db.prepare('INSERT OR REPLACE INTO installed_sources(id,revision,payload) VALUES(1,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([next.revision.str(), json2.encode(next.records)], source_invalid)!
	if source_snapshot(db)! != next { return error(source_invalid) }
	db.commit()!
}

fn prepare_sources(root string, before InstalledSnapshot, plan SourcePlan, review string) !InstalledSnapshot {
	revision := contracts.source_begin(before.revision, review == plan.review, before.records != plan.finish)
	if revision < 0 { return error(source_conflict) }
	if revision == before.revision { return before }
	staged := InstalledSnapshot{revision, plan.prepare}
	write_installed(root, before, staged)!
	return staged
}

fn finish_sources(root string, before InstalledSnapshot, staged InstalledSnapshot, plan SourcePlan) !InstalledSnapshot {
	// Repeat the same projection after persisting intent. If the disk changed,
	// leave pending records for the next review, never finish an unseen plan.
	recheck := plan_sources(root, before)!
	revision := contracts.source_finish(staged.revision, before.revision + 1,
		staged.records == plan.prepare, plan.review == recheck.review)
	if revision == 0 { return error(source_conflict) }
	next := InstalledSnapshot{revision, plan.finish}
	write_installed(root, staged, next)!
	return next
}

fn (plan SourcePlan) report(revision int, applied bool) json2.Any {
	return {
		'mode':     json2.Any('installedSources')
		'revision': json2.Any(revision)
		'review':   json2.Any(plan.review)
		'status':   json2.Any(if plan.refused { 'refused' } else { 'ready' })
		'applied':  json2.Any(applied)
		'sources':  json2.Any(plan.rows)
	}
}

fn inspect_installed(root string, review string, follow bool) !json2.Any {
	before := read_installed(root)!
	plan := plan_sources(root, before)!
	if !follow { return plan.report(before.revision, false) }
	if !valid_digest(review) { return error(source_conflict) }
	staged := prepare_sources(root, before, plan, review)!
	if staged == before { return plan.report(before.revision, false) }
	next := finish_sources(root, before, staged, plan)!
	return plan_sources(root, next)!.report(next.revision, true)
}

pub fn installed_report(root string, path string, review string, follow bool) !json2.Any {
	if root == '' || os.is_link(root) || path.len !in 1 .. 1025 || path.split('/').len > 60
		|| !path.split('/').all(storage.windows_component(it)) {
		return error(source_invalid)
	}
	dir := storage.local(os.abs_path(root), path) or { return error(source_invalid) }
	if !os.is_dir(dir) { return error(source_invalid) }
	return inspect_installed(dir, review, follow) or {
		if err.msg() == source_conflict { return error(source_conflict) }
		return error(source_invalid)
	}
}
