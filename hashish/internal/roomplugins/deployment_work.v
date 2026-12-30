module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage
import json2

const deployment_work_schema = 'CREATE TABLE session_work (' +
	'session TEXT PRIMARY KEY NOT NULL, work TEXT NOT NULL, checksum TEXT NOT NULL) WITHOUT ROWID'

const work_read = "SELECT CASE WHEN typeof(session)='text' AND length(CAST(session AS BLOB)) BETWEEN 1 AND 256 THEN session ELSE '' END,
	CASE WHEN typeof(work)='text' AND length(CAST(work AS BLOB)) BETWEEN 2 AND 1024 THEN work ELSE '' END,
	CASE WHEN typeof(checksum)='text' AND length(CAST(checksum AS BLOB))=71 THEN checksum ELSE '' END FROM session_work"

fn work_digest(scope string, session string, raw string) string {
	return model.sha(scope + '\x00' + session + '\x00' + raw)
}

fn work_load(scope string, row []string) !SessionWork {
	if row.len != 3 || !failure_label(row[0]) || row[2] != work_digest(scope, row[0], row[1]) {
		return error(owner_unavailable)
	}
	work := json2.decode[SessionWork](row[1], strict: true) or { return error(owner_unavailable) }
	if !work.valid() || work.seq == 0 || json2.encode(work) != row[1] {
		return error(owner_unavailable)
	}
	return work
}

fn (s &DeploymentState) read_work(db PreferenceQuery, id string) !SessionWork {
	rows := db.query(work_read + ' WHERE session=? LIMIT 2', [id])!
	if rows.len == 0 { return SessionWork{} }
	if rows.len != 1 || rows[0].len != 3 || rows[0][0] != id { return error(owner_unavailable) }
	return work_load(s.scope, rows[0])!
}

fn (s &DeploymentState) work_authority(db PreferenceQuery) ! {
	if deployment_version(db)! != 3 || deployment_load(db)! != s.journal || !s.granted() {
		return error(owner_forbidden)
	}
}

// Only the host-issued handle identifies the session and incarnation.
// Include the persistent deployment term. The in-memory sequence starts
// over after a reboot and is not by itself a unique worker identity.
pub fn (notice DeploymentNotice) report(report WorkReport) !WorkReply {
	return notice.commit_report(report, json2.null, fn () bool { return true })
}

fn (notice DeploymentNotice) commit_report(report WorkReport, data json2.Any, current_worker fn () bool) !WorkReply {
	mut s := notice.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	id := notice.session
	if notice.exited || id !in s.workers || s.workers[id].incarnation != notice.incarnation {
		return WorkReply{ kind: 'stale' }
	}
	mut db := storage.private_sqlite_writer(s.root, deployment_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	s.work_authority(db)!
	stored, mut book := s.read_profile(db, id)!
	full := data !is json2.Null
	if full && stored.agent == '' { return WorkReply{ kind: 'gone' } }
	if !full && stored.agent != '' { return error(owner_invalid) }
	if !current_worker() { return WorkReply{ kind: 'stale' } }
	prior := s.read_work(db, id)!
	incarnation := s.journal.term.str() + ':' + notice.incarnation.str()
	reply, next := prior.observe(incarnation, true, report)!
	if reply.kind != 'applied' { return reply }
	if prior.seq == 0 && db.query('SELECT COUNT(*) < 4096 FROM session_work', [])! != [['1']] {
		return error(owner_unavailable)
	}
	raw := json2.encode(next)
	stmt := db.prepare('INSERT OR REPLACE INTO session_work(session,work,checksum) VALUES(?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([id, raw, work_digest(s.scope, id, raw)], owner_unavailable)!
	if full {
		book.observe_threads(data, report.whole)!
		changes := s.changes(stored, book, true)!
		if !contracts.session_choice_commit(!s.closed, stored.id == id, s.granted(), stored.agent != '', true,
			stored.profile != model.render(book.profile, .canonical)) {
			return error(owner_forbidden)
		}
		apply_session_changes(db, changes)!
	}
	if !current_worker() { return WorkReply{ kind: 'stale' } }
	current := id in s.workers && s.workers[id].incarnation == notice.incarnation
	if !contracts.session_report_commit(3, !notice.exited, s.granted(), current, !s.closed) {
		return error(owner_forbidden)
	}
	db.exec('COMMIT;')!
	return reply
}

// Host-only inspection. A never-reported session has the idle state.
pub fn (h PluginDeployment) session_work(session string) !SessionWork {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	if !failure_label(session) { return error(owner_invalid) }
	mut db := storage.private_sqlite_reader(s.root, deployment_file)!
	defer { db.close() }
	db.exec('BEGIN;')!
	s.work_authority(db)!
	work := s.read_work(db, session)!
	if !s.granted() { return error(owner_forbidden) }
	return work
}

fn (s &DeploymentState) resumable() ![]string {
	mut db := storage.private_sqlite_reader(s.root, deployment_file)!
	defer { db.close() }
	db.exec('BEGIN;')!
	s.work_authority(db)!
	rows := db.query(work_read + ' ORDER BY session LIMIT 4097', [])!
	if rows.len > 4096 { return error(owner_unavailable) }
	mut selected := []string{}
	for row in rows {
		work := work_load(s.scope, row)!
		if work.pending() && row[0] !in s.workers {
			s.read_profile(db, row[0])!
			selected << row[0]
		}
	}
	return selected
}

// A product owner supplies a live, non-reentrant eligibility lookup.
// Validate the complete snapshot before any mount. Each worker goes
// through the same grant and artifact checks as a new worker. Serial
// delivery preserves the deployment's single-writer contract.
pub fn (h PluginDeployment) resume_workers(eligible fn (string) bool) ![]DeploymentNotice {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	mut started := []DeploymentNotice{}
	for id in s.resumable()! {
		// Keep the remaining checkpoints queued. Do not discard handles for
		// workers already mounted when the deployment reaches capacity.
		if !s.worker_slot(id) { continue }
		if !contracts.session_resume(s.granted(), eligible(id), false, true, 0) { continue }
		started << s.activate_worker(id)!
	}
	s.current()!
	return started
}

pub fn (notice DeploymentNotice) session_id() string {
	return notice.session
}

// Only the trusted directory can confirm permanent removal. A stopped
// or archived worker retains its checkpoint by default.
pub fn (h PluginDeployment) forget_session(session string, removed fn (string) bool) ! {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	if !failure_label(session) || session in s.workers || !removed(session) {
		return error(owner_forbidden)
	}
	mut db := storage.private_sqlite_writer(s.root, deployment_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	s.work_authority(db)!
	s.read_work(db, session)!
	s.read_profile(db, session)!
	apply_session_changes(db, [
		SessionChange{'DELETE FROM session_links WHERE session=?', [session], true},
		SessionChange{'DELETE FROM session_data WHERE session=?', [session], true},
		SessionChange{'DELETE FROM session_work WHERE session=?', [session], true},
	])!
	if !removed(session) || !s.granted() { return error(owner_forbidden) }
	db.exec('COMMIT;')!
}
