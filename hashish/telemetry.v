module hashish

import json2
import os
import time

// Keep user activity out of the searchable catalog and the agent's context.
// Only emit trusted action names, never request fields or diagnostic text.
struct AuditEvent {
	trace       string
	user        string
	agent       string
	action      string
	node        string
	outcome     string
	duration_ms i64
}

const audit_database = '.hashstack/audit.sqlite'
const audit_pragmas = 'PRAGMA trusted_schema = OFF; PRAGMA busy_timeout = 5000;'
const audit_schema = "
CREATE TABLE IF NOT EXISTS activity (
  seq INTEGER PRIMARY KEY,
  at TEXT NOT NULL, trace TEXT NOT NULL, principal TEXT NOT NULL,
  agent TEXT NOT NULL, action TEXT NOT NULL, node TEXT NOT NULL,
  outcome TEXT NOT NULL CHECK(outcome IN ('started','success','failure','denied')),
  duration_ms INTEGER NOT NULL CHECK(duration_ms >= 0)
);
CREATE INDEX IF NOT EXISTS activity_user ON activity(principal, seq);
CREATE INDEX IF NOT EXISTS activity_trace ON activity(trace, seq);
"

fn audit_principal(value string) bool {
	return value == 'anonymous' || valid_principal(value)
}

fn audit_label(value string) bool {
	return value.len <= 128 && value.bytes().all(it.is_alnum() || it in [`-`, `_`, `:`, `.`])
}

fn audit_path(root string) !string {
	path := local(root, audit_database)!
	$if !windows {
		dir := os.dir(path)
		if os.exists(dir) && os.lstat(dir)!.mode & 0o022 != 0 {
			return error('Audit directory writable by other users')
		}
	}
	for suffix in ['', '-journal', '-wal', '-shm'] {
		file := local(root, audit_database + suffix)!
		info := os.lstat(file) or {
			if os.is_not_exist(err) { continue }
			return err
		}
		if info.get_filetype() != .regular || info.nlink > 1 {
			return error('Unsafe audit file')
		}
	}
	return path
}

fn audit_event(root string, event AuditEvent) ! {
	if !audit_principal(event.user) || event.trace == '' || !audit_label(event.trace)
		|| event.action == '' || !audit_label(event.action) || !audit_label(event.agent)
		|| !audit_label(event.node) || event.duration_ms < 0
		|| event.outcome !in ['started', 'success', 'failure', 'denied'] {
		return error('Invalid audit event')
	}
	path := audit_path(root)!
	os.mkdir_all(os.dir(path), mode: 0o700)!
	ignore := local(root, '.hashstack/.gitignore')!
	if !os.exists(ignore) {
		write_new(ignore, '*\n') or {
			if !os.is_file(ignore) { return err }
		}
	}
	mut db := connect_sqlite(path, sqlite_read_write_create)!
	defer { db.close() }
	$if !windows {
		os.chmod(path, 0o600)!
	}
	db.exec(audit_pragmas + 'PRAGMA synchronous = FULL; BEGIN IMMEDIATE;')!
	db.exec(audit_schema)!
	insert := db.prepare('INSERT INTO activity (at,trace,principal,agent,action,node,outcome,duration_ms)
		VALUES (?,?,?,?,?,?,?,?)')!
	defer { insert.close() }
	at := time.utc().format_ss_milli().replace(' ', 'T') + 'Z'
	insert.run([at, event.trace, event.user, event.agent, event.action, event.node, event.outcome,
		event.duration_ms.str()])!
	// A trigger may ignore an INSERT without returning a SQLite error.
	if db.query('SELECT changes()', [])![0][0] != '1' {
		return error('Audit event was not recorded')
	}
	db.exec('COMMIT')!
}

// Starts and completions are independent log entries. Count only completed
// actions in latency metrics, even for traces interrupted by a process crash.
const audit_aggregates = "
  COUNT(*), COUNT(DISTINCT trace),
  COUNT(CASE WHEN outcome = 'started' THEN 1 END),
  COUNT(CASE WHEN outcome = 'success' THEN 1 END),
  COUNT(CASE WHEN outcome = 'failure' THEN 1 END),
  COUNT(CASE WHEN outcome = 'denied' THEN 1 END),
  COALESCE(ROUND(AVG(CASE WHEN outcome != 'started' THEN duration_ms END), 2), 0),
  COALESCE(MAX(CASE WHEN outcome != 'started' THEN duration_ms END), 0)"

fn audit_metrics(row []string) map[string]json2.Any {
	return {
		'events':         json2.Any(row[0].i64())
		'traces':         row[1].i64()
		'started':        row[2].i64()
		'success':        row[3].i64()
		'failure':        row[4].i64()
		'denied':         row[5].i64()
		'meanDurationMs': row[6].f64()
		'maxDurationMs':  row[7].i64()
	}
}

// The aggregate and detail queries share one consistent read snapshot.
// The requested limit applies to event details, independently of the metrics.
fn audit_report(root string, user string, trace string, limit int) !json2.Any {
	if limit < 1 || limit > 500 { return error('Activity limit must be 1 to 500') }
	if (user != '' && !audit_principal(user)) || !audit_label(trace) {
		return error('Invalid activity filter')
	}
	path := audit_path(root)!
	exists := os.exists(path)
	mut db := if exists {
		connect_sqlite(path, sqlite_read_only)!
	} else {
		connect_sqlite(':memory:', sqlite_read_write_create)!
	}
	defer { db.close() }
	if !exists { db.exec(audit_schema)! }
	db.exec(audit_pragmas + 'BEGIN;')!
	mut source := ' FROM activity WHERE 1'
	mut args := []string{}
	if user != '' {
		source += ' AND principal = ?'
		args << user
	}
	if trace != '' {
		source += ' AND trace = ?'
		args << trace
	}
	summary := audit_metrics(db.query('SELECT ' + audit_aggregates + source, args)![0])
	mut actions := []json2.Any{}
	for row in db.query('SELECT action,' + audit_aggregates + source + ' GROUP BY action ORDER BY action', args)! {
		mut metrics := audit_metrics(row[1..])
		metrics['action'] = row[0]
		actions << json2.Any(metrics)
	}
	args << limit.str()
	mut events := []json2.Any{}
	for row in db.query('SELECT seq,at,trace,principal,agent,action,node,outcome,duration_ms' +
		source + ' ORDER BY seq DESC LIMIT ?', args)! {
		events << json2.Any({
			'seq':        json2.Any(row[0].i64())
			'at':         row[1]
			'trace':      row[2]
			'user':       row[3]
			'agent':      row[4]
			'action':     row[5]
			'node':       row[6]
			'outcome':    row[7]
			'durationMs': row[8].i64()
		})
	}
	return {
		'summary':   json2.Any(summary)
		'actions':   json2.Any(actions)
		'events':    json2.Any(events)
		'truncated': json2.Any(field(summary, 'events').i64() > events.len)
	}
}
