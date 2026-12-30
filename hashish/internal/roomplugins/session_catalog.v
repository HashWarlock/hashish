module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage
import json2

// A profile and its observations have separate columns. Worker reports have
// no UPDATE path to the owner's defaults. Every row is scoped to this product.
const session_data_schema = 'CREATE TABLE session_data (session TEXT PRIMARY KEY NOT NULL, agent TEXT NOT NULL, profile TEXT NOT NULL, roster TEXT NOT NULL, checksum TEXT NOT NULL) WITHOUT ROWID'
const session_agent_schema = 'CREATE UNIQUE INDEX session_agent ON session_data(agent)'
const session_history_schema = 'CREATE TABLE session_history (bucket TEXT PRIMARY KEY NOT NULL, folders TEXT NOT NULL, checksum TEXT NOT NULL) WITHOUT ROWID'
const session_links_schema = 'CREATE TABLE session_links (session TEXT NOT NULL, conversation TEXT NOT NULL, agent TEXT NOT NULL, machine TEXT NOT NULL, provider TEXT NOT NULL, checksum TEXT NOT NULL, PRIMARY KEY(session,conversation)) WITHOUT ROWID'
const session_machine_schema = 'CREATE INDEX session_machine ON session_links(machine,session)'
const session_provider_schema = 'CREATE INDEX session_provider ON session_links(provider,session)'
const session_member_schema = 'CREATE INDEX session_member ON session_links(agent,conversation)'

interface ProfileQuery {
	query_limited(statement string, args []string, max_rows int, max_bytes i64) ![][]string
}

struct SessionChange {
	sql    string
	values []string
	remove bool
}

// All writes use the caller's existing transaction. This keeps the SQL
// binding in the private storage adapter and leaves commit to the owner.
fn apply_session_changes[T](db T, writes []SessionChange) ! {
	for change in writes {
		stmt := db.prepare(change.sql)!
		defer { stmt.close() }
		if change.remove {
			stmt.delete_rows(change.values)!
		} else {
			stmt.insert_one(change.values, owner_unavailable)!
		}
	}
}

struct SessionStored {
	id      string
	agent   string
	profile string
	roster  string
}

fn (s &DeploymentState) profile_digest(row SessionStored) string {
	return model.sha([s.scope, 'profile', row.id, row.agent, row.profile, row.roster].join('\x00'))
}

fn (s &DeploymentState) read_profile(db ProfileQuery, id string) !(SessionStored, SessionBook) {
	rows := db.query_limited('SELECT agent,profile,roster,checksum FROM session_data WHERE session=?', [id], 1, 1100000)!
	if rows.len == 0 { return SessionStored{ id: id }, SessionBook{} }
	r := rows[0]
	if r.len != 4 || !profile_label(r[0]) || r[1].len > 16384 || r[2].len > 1048576 {
		return error(owner_unavailable)
	}
	stored := SessionStored{id, r[0], r[1], r[2]}
	if r[3] != s.profile_digest(stored) { return error(owner_unavailable) }
	profile := source_body(r[1])!
	data := source_body(r[2])!
	if !profile_keys(data, ['settings', 'listed', 'archived'], []) || data.as_map().values().any(it !is map[string]json2.Any) {
		return error(owner_unavailable)
	}
	b := SessionBook{profile.as_map(), source_value(data, 'settings').as_map(), source_value(data, 'listed').as_map(), source_value(data, 'archived').as_map()}
	b.check()!
	return stored, b
}

fn (s &DeploymentState) changes(before SessionStored, book SessionBook, worker bool) ![]SessionChange {
	book.check()!
	profile := model.render(book.profile, .canonical)
	roster := model.render({
		'settings': json2.Any(book.settings)
		'listed':   book.listed
		'archived': book.archived
	}, .canonical)
	after := SessionStored{before.id, before.agent, profile, roster}
	if profile.len > 16384 || roster.len > 1048576 || (worker && before.profile != profile) {
		return error(owner_invalid)
	}
	if before == after { return []SessionChange{} }
	seal := s.profile_digest(after)
	mut changes := []SessionChange{}
	if before.profile == '' {
		changes << SessionChange{'INSERT INTO session_data(session,agent,profile,roster,checksum) VALUES(?,?,?,?,?)', [
			after.id,
			after.agent,
			profile,
			roster,
			seal,
		], false}
	} else if worker {
		changes << SessionChange{'UPDATE session_data SET roster=?,checksum=? WHERE session=? AND checksum=?', [
			roster,
			seal,
			after.id,
			s.profile_digest(before),
		], false}
	} else {
		changes << SessionChange{'UPDATE session_data SET profile=?,roster=?,checksum=? WHERE session=? AND checksum=?', [
			profile,
			roster,
			seal,
			after.id,
			s.profile_digest(before),
		], false}
	}
	changes << s.link_changes(before, book)!
	return changes
}

// Trusted product owner API. The caller binds the authenticated person
// and the stable agent ID independently of the JSON edit. Empty person
// denotes a system or agent action and never writes to personal history.
pub fn (h PluginDeployment) edit_session(id string, agent string, method string, input string, person string, at i64) ! {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	if !failure_label(id) || !profile_label(agent) || !work_clock(at)
		|| (person != '' && !profile_label(person)) {
		return error(owner_invalid)
	}
	data := source_body(input)!
	mut db := storage.private_sqlite_writer(s.root, deployment_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	s.work_authority(db)!
	stored, mut book := s.read_profile(db, id)!
	mut base := stored
	if method == 'insert' {
		if stored.agent != '' || !profile_keys(data, ['model', 'location', 'standIn'], [])
			|| db.query('SELECT COUNT(*) < 4096 FROM session_data', [])! != [['1']]
			|| db.query('SELECT 1 FROM session_data WHERE agent=?', [agent])!.len != 0 {
			return error(owner_invalid)
		}
		base = SessionStored{ id: id, agent: agent }
		book.profile = data.as_map().clone()
		book.profile['main'] = '1'
		book.profile['createdAt'] = at
	} else {
		if stored.agent == '' { return }
		if stored.agent != agent { return error(owner_forbidden) }
		if method == 'remember' {
			if person == '' || !profile_keys(data, ['location'], []) || !profile_location(source_value(data, 'location')) {
				return error(owner_invalid)
			}
		} else {
			book.edit(method, data)!
		}
	}
	mut writes := s.changes(base, book, false)!
	location := source_value(data, 'location')
	if method in ['remember', 'moveLocation'] && person != '' && location !is json2.Null {
		used := if method == 'remember' { model.field(book.profile, 'createdAt').i64() } else { at }
		writes << s.folder_changes(db, person, source_text(location, 'machine'), source_text(location, 'folder'), used)!
	}
	apply_session_changes(db, writes)!
	if !contracts.session_choice_commit(!s.closed, base.id == id, s.granted(), base.agent == agent, false, base.profile != model.render(book.profile, .canonical)) {
		return error(owner_forbidden)
	}
	db.exec('COMMIT;')!
}

// Host-only, detached settings and observations in a single read snapshot.
// Missing profiles return JSON null. The host filters this for each viewer.
pub fn (h PluginDeployment) session_details(id string) !string {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	if !failure_label(id) { return error(owner_invalid) }
	mut db := storage.private_sqlite_reader(s.root, deployment_file)!
	defer { db.close() }
	db.exec('BEGIN;')!
	s.work_authority(db)!
	row, book := s.read_profile(db, id)!
	result := if row.agent == '' {
		'null'
	} else {
		book.snapshot(id, row.agent, s.read_work(db, id)!)
	}
	if !s.granted() { return error(owner_forbidden) }
	return result
}
