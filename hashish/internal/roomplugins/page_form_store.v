module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage
import json2

const page_form_schema = 'CREATE TABLE web_forms (' +
	'bucket TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL,' +
	'state TEXT NOT NULL, checksum TEXT NOT NULL) WITHOUT ROWID'

// State belongs to a single signed-in person and an exact reviewed
// artifact. New releases cannot implicitly read old answers.
fn (p ProductPage) bucket(script PageScript) string {
	return model.sha([p.mount.base.scope, p.mount.viewer.principal, script.plugin, script.digest].join('\x00'))
}

fn (value PageValue) checksum(bucket string) string {
	return model.sha([bucket, value.revision.str(), value.state].join('\x00'))
}

fn read_page_value(db PreferenceQuery, bucket string) !PageValue {
	rows := db.query("SELECT CASE WHEN typeof(revision)='integer' AND revision BETWEEN 1 AND 9007199254740991 THEN revision ELSE 0 END,
		CASE WHEN typeof(state)='text' AND length(CAST(state AS BLOB)) <= 4096 AND instr(state,char(0))=0 THEN state ELSE NULL END,
		CASE WHEN typeof(checksum)='text' AND length(CAST(checksum AS BLOB))=71 THEN checksum ELSE '' END,
		typeof(state)='text' AND length(CAST(state AS BLOB)) <= 4096 AND instr(state,char(0))=0
		FROM web_forms WHERE bucket=? LIMIT 2", [bucket])!
	if rows.len == 0 { return PageValue{} }
	if rows.len != 1 || rows[0].len != 4 || rows[0][3] != '1' { return error(report_denied) }
	value := PageValue{rows[0][0].i64(), rows[0][1]}
	if value.revision <= 0 || !page_public_text(value.state) || value.checksum(bucket) != rows[0][2] {
		return error(report_denied)
	}
	return value
}

fn (p ProductPage) read_form(script PageScript) !PageValue {
	s := p.mount.base
	s.gate.lock()
	defer { s.gate.unlock() }
	mut db := storage.private_sqlite_reader(s.root, deployment_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; BEGIN;')!
	s.work_authority(db)!
	return read_page_value(db, p.bucket(script))!
}

// Keep the reducer outside locks. Validate the exact previous value in a
// write transaction, including concurrent submissions by another mount.
// All grant callbacks are read-only and must not reenter the host.
fn (p ProductPage) commit_form(seq int, change PageChange, allowed fn () bool) ! {
	state := p.mount
	bucket := p.bucket(change.script)
	s := state.base
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	mut db := storage.private_sqlite_writer(s.root, deployment_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	s.work_authority(db)!
	prior := read_page_value(db, bucket)!
	if !state.page.change_current(change, i64(seq), prior, state.viewer.live()) {
		return error(report_denied)
	}
	if prior.revision == 0 && db.query('SELECT COUNT(*) < 4096 FROM web_forms', [])! != [['1']] {
		return error(report_denied)
	}
	stmt := db.prepare('INSERT OR REPLACE INTO web_forms(bucket,revision,state,checksum) VALUES(?,?,?,?)')!
	defer { stmt.close() }
	value := change.next
	stmt.insert_one([bucket, value.revision.str(), value.state, value.checksum(bucket)], report_denied)!
	if read_page_value(db, bucket)! != value || !allowed() || !state.page.change_current(change,
		i64(s.journal.seq), prior, state.viewer.live()) || !contracts.product_page_release(state.viewer.open(), s.granted(), s.faults.started, s.stage, seq, s.journal.seq) {
		return error(report_denied)
	}
	db.exec('COMMIT;')!
}

pub fn (p ProductPage) submit(args map[string]json2.Any, allowed fn () bool) ! {
	p.enter()!
	defer { p.finish() }
	mut state := p.mount
	seq, _ := p.publication()!
	if seq < 0 || !state.viewer.live() { return error(report_denied) }
	change := state.page.prepare_change(i64(seq), args, p.read_form, allowed) or {
		return error(report_denied)
	}
	p.confirm(seq, [])!
	p.commit_form(seq, change, allowed) or { return error(report_denied) }
	state.page.consume(change)
	state.serial++
}
