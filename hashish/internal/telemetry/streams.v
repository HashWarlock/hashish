module telemetry

import hashish.internal.contracts
import hashish.internal.model { valid_principal }
import hashish.internal.storage { private_sqlite_writer }
import json2

// Store one aggregate observation after settlement, outside the transcript.
// Only a registered provider and fixed outcomes can become dimensions.
const stream_schema = "
CREATE TABLE IF NOT EXISTS provider_streams (
	principal TEXT NOT NULL, provider TEXT NOT NULL,
	outcome TEXT NOT NULL CHECK(outcome IN ('completed','interrupted','failed','aborted')),
	deltas INTEGER NOT NULL CHECK(deltas BETWEEN 0 AND 300),
	provider_ms INTEGER NOT NULL CHECK(provider_ms BETWEEN -1 AND 55000),
	worker_ms INTEGER NOT NULL CHECK(worker_ms >= provider_ms),
	preview_ms INTEGER NOT NULL CHECK(preview_ms = -1 OR preview_ms >= worker_ms),
	CHECK((deltas = 0 AND worker_ms = -1 AND preview_ms = -1) OR (deltas > 0 AND worker_ms >= 0))
);
CREATE INDEX IF NOT EXISTS stream_user ON provider_streams(principal, provider, outcome);
"

pub fn (mut s StreamTimings) observe(count int, provider_ms i64) {
	s.observed = true
	s.deltas = count
	s.provider_ms = provider_ms
}

pub fn (mut s StreamTimings) interrupt() {
	s.interrupted = true
}

pub fn (mut s StreamTimings) wait_for_poll() {
	s.waiting = true
}

pub fn (s &StreamTimings) record_stream(t RunTrace, provider string, status string) ! {
	outcome := match contracts.stream_terminal(status, s.observed, s.waiting, s.interrupted) {
		1 { 'completed' }
		2 { 'interrupted' }
		3 { 'failed' }
		4 { 'aborted' }
		else { return }
	}
	if !valid_principal(t.user) || provider.len !in 1 .. 65 || !audit_label(provider)
		|| !contracts.stream_sample(s.deltas, s.provider_ms, s.first_delta_ms, s.first_preview_ms) {
		return error('Invalid provider stream observation')
	}
	mut db := private_sqlite_writer(t.root, audit_database)!
	defer { db.close() }
	db.exec(audit_pragmas + 'PRAGMA synchronous = FULL; BEGIN IMMEDIATE;')!
	db.exec(stream_schema)!
	insert := db.prepare('INSERT INTO provider_streams
		(principal,provider,outcome,deltas,provider_ms,worker_ms,preview_ms) VALUES (?,?,?,?,?,?,?)')!
	defer { insert.close() }
	insert.insert_one([t.user, provider, outcome, s.deltas.str(), s.provider_ms.str(),
		s.first_delta_ms.str(), s.first_preview_ms.str()], 'Stream observation was not recorded')!
	db.commit()!
}

// Rank each clock independently, putting missing durations last. The
// denominator counts only measured values and includes real zeroes.
pub fn stream_metrics(root string, user string) !json2.Any {
	if !valid_principal(user) { return error('Signed-in Vroom principal required') }
	mut db, _, args := audit_snapshot(root, user, '')!
	defer { db.close() }
	mut results := []json2.Any{}
	if db.query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='provider_streams'", [])!.len == 0 {
		return results
	}
	group := 'PARTITION BY provider, outcome'
	mut ranks := ['provider', 'outcome', 'deltas']
	mut columns := ['provider', 'outcome', 'COUNT(*)', 'SUM(deltas)', 'SUM(deltas > 0)']
	for col in ['provider_ms', 'worker_ms', 'preview_ms'] {
		ranks << col
		ranks << 'ROW_NUMBER() OVER (' + group + ' ORDER BY ' + col + ' < 0, ' + col + ') AS pos_' + col
		ranks << 'COUNT(NULLIF(' + col + ',-1)) OVER (' + group + ') AS n_' + col
		columns << 'MAX(n_' + col + ')'
		columns << 'COALESCE(SUM(NULLIF(' + col + ',-1)),0)'
		for pct in ['50', '95', '99'] {
			columns << 'MAX(CASE WHEN pos_' + col + ' = (n_' + col + '*' + pct + '+99)/100 THEN ' + col + ' ELSE -1 END)'
		}
	}
	sql := 'WITH ranked AS (SELECT ' + ranks.join(',') + ' FROM provider_streams WHERE principal = ?)
		SELECT ' + columns.join(',') + ' FROM ranked GROUP BY provider, outcome ORDER BY provider, outcome'
	for row in db.query(sql, args)! {
		mut item := {
			'provider': json2.Any(row[0])
			'outcome':  row[1]
			'attempts': row[2].i64()
			'deltas':   row[3].i64()
			'withText': row[4].i64()
		}
		for i, key in ['firstText', 'firstDelta', 'firstPreview'] {
			start := 5 + i * 5
			if row[start].i64() == 0 { continue }
			mut metric := map[string]json2.Any{}
			for j, label in ['count', 'totalMs', 'p50Ms', 'p95Ms', 'p99Ms'] {
				metric[label] = row[start + j].i64()
			}
			item[key] = metric
		}
		results << json2.Any(item)
	}
	return results
}
