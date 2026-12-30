module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage { local, private_sqlite_path, private_sqlite_writer, write_new }
import os

// Retain only the identity and request digests, phase and times. Neither
// tool arguments nor model output are needed for replay suppression.
const agent_receipt_file = '.hashstack/plugin-agent.sqlite'
const agent_receipt_schema = 'CREATE TABLE calls (' +
	'scope TEXT PRIMARY KEY NOT NULL CHECK(length(scope)=71),' +
	'digest TEXT NOT NULL CHECK(length(digest)=71),' +
	'phase INTEGER NOT NULL CHECK(phase BETWEEN 1 AND 6),' +
	'origin INTEGER NOT NULL CHECK(origin>0),' +
	'sent INTEGER NOT NULL CHECK(sent>=origin)' +
	') WITHOUT ROWID'

struct AgentReceipt {
	digest string
	phase  int
	origin i64
	sent   i64
}

fn agent_receipt_header(db PreferenceQuery) !bool {
	app := db.query('PRAGMA application_id', [])!
	version := db.query('PRAGMA user_version', [])!
	schema := db.query("SELECT CASE WHEN type='table' AND name='calls' AND sql=? THEN 1 ELSE 0 END
		FROM sqlite_master LIMIT 2", [agent_receipt_schema])!
	if app == [['0']] && version == [['0']] && schema.len == 0 { return false }
	if app != [['1213419655']] || version != [['1']] || schema != [['1']] {
		return error(agent_control_denied)
	}
	return true
}

fn agent_receipt(db PreferenceQuery, scope string) !AgentReceipt {
	rows := db.query('SELECT digest,phase,origin,sent FROM calls WHERE scope=? LIMIT 2', [scope])!
	if rows.len == 0 { return AgentReceipt{} }
	if rows.len != 1 || rows[0].len != 4 { return error(agent_control_denied) }
	row := rows[0]
	r := AgentReceipt{row[0], row[1].int(), row[2].i64(), row[3].i64()}
	if !model.valid_digest(r.digest) || r.phase !in 1 .. 7 || r.phase.str() != row[1] || r.origin <= 0
		|| r.origin.str() != row[2] || r.sent < r.origin || r.sent.str() != row[3] || r.sent > 9007199254740991 {
		return error(agent_control_denied)
	}
	return r
}

fn (a AgentAction) claim() !AgentReceipt {
	return a.transition(0, 1)!
}

fn (a AgentAction) finish(expected int, next int) ! {
	a.transition(expected, next)!
}

// BEGIN IMMEDIATE serializes independent workers and processes. Never
// hold the transaction open over the tool call or a supervisor restart.
fn (a AgentAction) transition(expected int, next int) !AgentReceipt {
	if !a.live() { return error(agent_control_denied) }
	// An empty or lost ledger must not silently convert retries into new
	// work. Keep the marker alongside the ledger when restoring a backup.
	marker := local(a.agent.root, '.hashstack/plugin-agent.initialized')!
	existing := os.exists(private_sqlite_path(a.agent.root, agent_receipt_file)!)
	if !existing && os.exists(marker) { return error(agent_control_denied) }
	mut db := private_sqlite_writer(a.agent.root, agent_receipt_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	if !agent_receipt_header(db)! {
		if existing || expected != 0 || os.exists(marker) { return error(agent_control_denied) }
		write_new(marker, 'Vroom agent receipts v1\n')!
		db.exec(agent_receipt_schema + '; PRAGMA application_id=1213419655; PRAGMA user_version=1;')!
	}
	if !os.is_file(marker) { return error(agent_control_denied) }
	prior := agent_receipt(db, a.scope)!
	apply := a.method == 'apply'
	restart := a.method == 'restart'
	same := prior.phase == 0 || prior.digest == a.digest
	state := contracts.plugin_agent_resume(a.live(), same, prior.phase, apply, restart)
	if state < 0 { return error(agent_control_denied) }
	if expected == 0 && state != 0 { return prior }
	if !contracts.plugin_agent_transition(a.live(), same, state, expected, next, apply, restart) {
		return error(agent_control_denied)
	}
	origin := if state == 0 { a.agent.worker.started } else { prior.origin }
	now := a.agent.runtime.clock()
	if now < origin || now < prior.sent || now > 9007199254740991 {
		return error(agent_control_denied)
	}
	sent := if state == 0 || next == 4 { now } else { prior.sent }
	record := AgentReceipt{a.digest, next, origin, sent}
	stmt := db.prepare('INSERT OR REPLACE INTO calls(scope,digest,phase,origin,sent) VALUES(?,?,?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([a.scope, record.digest, next.str(), origin.str(), sent.str()], agent_control_denied)!
	if agent_receipt(db, a.scope)! != record || !a.live() { return error(agent_control_denied) }
	db.commit()!
	return prior
}
