module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage
import json2
import os

const deployment_file = '.hashstack/plugin-deployment.sqlite'
const deployment_marker = '.hashstack/plugin-deployment.initialized'
const deployment_schema = 'CREATE TABLE rollout (' +
	'id INTEGER PRIMARY KEY CHECK(id=1), scope TEXT NOT NULL, term INTEGER NOT NULL,' +
	'seq INTEGER NOT NULL, pending INTEGER NOT NULL, record TEXT NOT NULL, checksum TEXT NOT NULL)'

struct DeploymentJournal {
	scope   string
	term    int
	seq     int
	pending bool
	record  string = 'null'
}

fn (j DeploymentJournal) checksum() string {
	return model.sha([j.scope, j.term.str(), j.seq.str(), j.pending.str(), j.record].join('\x00'))
}

// Version one has only the rollout. Version two adds worker checkpoints.
// Check the complete schema, including indexes, before migrating on boot.
fn deployment_version(db PreferenceQuery) !int {
	app := db.query('PRAGMA application_id', [])!
	version := db.query('PRAGMA user_version', [])!
	schema := db.query("SELECT CASE
		WHEN type='table' AND name='rollout' AND sql=? THEN 1
		WHEN type='index' AND name='session_agent' AND sql=? THEN 2
		WHEN type='table' AND name='session_data' AND sql=? THEN 3
		WHEN type='table' AND name='session_history' AND sql=? THEN 4
		WHEN type='table' AND name='session_links' AND sql=? THEN 5
		WHEN type='index' AND name='session_machine' AND sql=? THEN 6
		WHEN type='index' AND name='session_member' AND sql=? THEN 7
		WHEN type='index' AND name='session_provider' AND sql=? THEN 8
		WHEN type='table' AND name='session_work' AND sql=? THEN 9
		WHEN type='table' AND name='web_forms' AND sql=? THEN 10 ELSE 0 END
		FROM sqlite_master ORDER BY name LIMIT 11", [deployment_schema, session_agent_schema,
		session_data_schema, session_history_schema, session_links_schema, session_machine_schema,
		session_member_schema, session_provider_schema, deployment_work_schema, page_form_schema])!
	if app == [['0']] && version == [['0']] && schema.len == 0 { return 0 }
	if app != [['1213419656']] { return error(owner_unavailable) }
	if version == [['1']] && schema == [['1']] { return 1 }
	if version == [['2']] && schema == [['1'], ['9']] { return 2 }
	if version == [['3']] && schema == [['1'], ['2'], ['3'], ['4'], ['5'], ['6'], ['7'], ['8'],
		['9']] {
		return 3
	}
	if version == [['4']] && schema == [['1'], ['2'], ['3'], ['4'], ['5'], ['6'], ['7'], ['8'],
		['9'], ['10']] {
		return 4
	}
	return error(owner_unavailable)
}

fn deployment_load(db PreferenceQuery) !DeploymentJournal {
	rows := db.query("SELECT id,scope,term,seq,pending,CASE WHEN typeof(record)='text' AND length(CAST(record AS BLOB)) BETWEEN 2 AND 524288 THEN record ELSE '' END,checksum FROM rollout LIMIT 2", [])!
	if rows.len != 1 || rows[0].len != 7 { return error(owner_unavailable) }
	r := rows[0]
	j := DeploymentJournal{r[1], r[2].int(), r[3].int(), r[4] == '1', r[5]}
	if r[0] != '1' || !model.valid_digest(j.scope) || j.term < 1 || j.term.str() != r[2] || j.seq < 0 || j.seq.str() != r[3] || r[4] !in [
		'0',
		'1',
	] || r[6] != j.checksum() {
		return error(owner_unavailable)
	}
	if j.seq == 0 {
		if j.pending || j.record != 'null' { return error(owner_unavailable) }
	} else {
		data := source_body(j.record)!
		if model.encode(source_value(data, 'seq')) != r[3] || source_value(data, 'steps') !is []json2.Any {
			return error(owner_unavailable)
		}
		apply_lines(data, 'restart', map[string]string{})!
	}
	return j
}

// First reserve an interrupted record. A restarted base takes a new term
// and keeps that record as history without trying the operation again.
fn (s &DeploymentState) persist(boot bool, finish bool, seq int, record string) !DeploymentJournal {
	marker := storage.local(s.root, deployment_marker)!
	existing := os.exists(storage.private_sqlite_path(s.root, deployment_file)!)
	if !s.granted() || (!existing && (!boot || os.exists(marker))) || record.len > 524288 {
		return error(owner_unavailable)
	}
	mut db := storage.private_sqlite_writer(s.root, deployment_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	mut old := DeploymentJournal{ scope: s.scope }
	version := deployment_version(db)!
	if version > 0 {
		if !os.is_file(marker) { return error(owner_unavailable) }
		old = deployment_load(db)!
	} else {
		if existing || !boot || os.exists(marker) { return error(owner_unavailable) }
		storage.write_new(marker, 'Vroom deployment journal v1\n')!
		db.exec(deployment_schema + '; PRAGMA application_id=1213419656;')!
	}
	if version < 2 {
		if !boot { return error(owner_unavailable) }
		db.exec(deployment_work_schema + '; PRAGMA user_version=2;')!
	}
	if version < 3 {
		if !boot { return error(owner_unavailable) }
		db.exec([session_data_schema, session_agent_schema, session_history_schema,
			session_links_schema, session_machine_schema, session_member_schema,
			session_provider_schema, 'PRAGMA user_version=3;'].join('; '))!
	}
	if version < 4 {
		if !boot { return error(owner_unavailable) }
		db.exec(page_form_schema + '; PRAGMA user_version=4;')!
	}
	mut next := DeploymentJournal{s.scope, old.term, seq, !finish, record}
	if boot {
		term := contracts.deployment_boot(s.granted(), old.scope == s.scope, old.term)
		if term < 1 { return error(owner_unavailable) }
		next = DeploymentJournal{s.scope, term, old.seq, false, old.record}
	} else {
		live := contracts.deployment_live(!s.closed && old == s.journal, s.grant, s.owner(), s.journal.term, old.term)
		if !contracts.deployment_store(live, old.pending, old.seq, seq, finish) {
			return error(owner_unavailable)
		}
	}
	stmt := db.prepare('INSERT OR REPLACE INTO rollout(id,scope,term,seq,pending,record,checksum) VALUES(1,?,?,?,?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([next.scope, next.term.str(), next.seq.str(), if next.pending {
		'1'
	} else {
		'0'
	}, next.record, next.checksum()], owner_unavailable)!
	if !s.granted() || deployment_load(db)! != next { return error(owner_unavailable) }
	db.exec('COMMIT;')!
	return next
}

fn (s &DeploymentState) current() ! {
	if !s.granted() || !os.is_file(storage.local(s.root, deployment_marker)!) {
		return error(owner_forbidden)
	}
	mut db := storage.private_sqlite_reader(s.root, deployment_file)!
	defer { db.close() }
	db.exec('BEGIN;')!
	if deployment_version(db)! != 4 { return error(owner_unavailable) }
	// Match the validated row in SQLite so a torn record cannot authorize
	// dispatch by an otherwise current server. Compare the full SQLite
	// term before narrowing it to a V int for the decision contract.
	j := s.journal
	rows := db.query('SELECT term FROM rollout WHERE id=1 AND scope=? AND term=? AND seq=? AND pending=? AND record=? AND checksum=?',
		[s.scope, j.term.str(), j.seq.str(), if j.pending { '1' } else { '0' }, j.record, j.checksum()])!
	if rows.len != 1 || rows[0].len != 1 || !contracts.deployment_live(!s.closed, s.grant, s.owner(), j.term, rows[0][0].int()) {
		return error(owner_forbidden)
	}
}
