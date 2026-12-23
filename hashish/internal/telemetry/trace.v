module telemetry

import hashish.internal.model { sorted_keys, valid_principal }
import hashish.internal.storage { connect_sqlite }
import time

// Use fixed action labels or approved registry names only. Never put an
// untrusted name, input, tool result, token or error message in an event.
pub struct RunTrace {
pub:
	root string
	id   string
	user string
}

pub fn (t RunTrace) event(agent string, action string, node string, outcome string, timer time.StopWatch) ! {
	t.record_elapsed(agent, action, node, outcome, if outcome == 'started' { i64(0) } else { timer.elapsed().milliseconds() })!
}

fn (t RunTrace) record_elapsed(agent string, action string, node string, outcome string, duration_ms i64) ! {
	audit_event(t.root, AuditEvent{
		trace:       t.id
		user:        t.user
		agent:       agent
		action:      action
		node:        node
		outcome:     outcome
		duration_ms: duration_ms
	}) or {
		return error('Audit write failed for trace ${t.id}. Check activity before retrying any change.')
	}
}

pub fn recorded_steps(trace RunTrace, completed []string) !bool {
	if !valid_principal(trace.user) || completed.len == 0 { return false }
	mut db := connect_sqlite(audit_path(trace.root)!, storage.sqlite_read_only)!
	defer { db.close() }
	db.exec(audit_pragmas)!
	rows := db.query("SELECT node FROM activity WHERE trace = ? AND principal = ?
		AND outcome = 'success' AND (action LIKE 'node.%' OR action LIKE 'skill.%')
		ORDER BY node LIMIT 33", [trace.id, trace.user])!
	return rows.map(it[0]) == sorted_keys(completed)
}

// Persist each start before touching a tool or driver. A process interruption
// leaves a visible start and contributes no completed latency observation.
pub struct Span {
	trace  RunTrace
	agent  string
	action string
	node   string
	timer  time.StopWatch
}

pub fn (t RunTrace) start(agent string, action string, node string) !Span {
	timer := time.new_stopwatch()
	t.event(agent, action, node, 'started', timer)!
	return Span{t, agent, action, node, timer}
}

pub fn (s Span) finish(outcome string) ! {
	s.trace.event(s.agent, s.action, s.node, outcome, s.timer)!
}
