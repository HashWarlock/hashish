module telemetry

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.schema { schema_integer }
import hashish.internal.sqlite
import hashish.internal.storage { connect_sqlite }
import json2
import os

// Both activity and telemetry read a consistent snapshot with the same
// authorized scope. A product with no events needs no on-disk database.
fn audit_snapshot(root string, user string, trace string) !(&sqlite.Connection, string, []string) {
	if (user != '' && !audit_principal(user)) || !audit_label(trace) {
		return error('Invalid activity filter')
	}
	path := audit_path(root)!
	exists := os.exists(path)
	mut db := if exists {
		connect_sqlite(path, storage.sqlite_read_only)!
	} else {
		connect_sqlite(':memory:', storage.sqlite_read_write_create)!
	}
	mut ready := false
	defer {
		if !ready {
			db.close()
		}
	}
	if !exists {
		db.exec(audit_schema)!
	}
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
	ready = true
	return db, source, args
}

// Keep the series count bounded even when a registry has many agents, skills,
// policies and rule versions. Only these fixed prefixes leave SQLite.
const categories = ['auth', 'cli', 'mcp', 'map', 'vroom', 'workflow', 'skill', 'tool', 'connector', 'node', 'edge', 'rule',
	'policy', 'broker', 'extension', 'other']
const outcomes = ['success', 'failure', 'denied']
const bucket_bounds_ms = [5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000]

fn metric_columns() string {
	mut columns := [audit_aggregates,
		"COALESCE(SUM(CASE WHEN outcome != 'started' THEN duration_ms END), 0)"]
	for ms in bucket_bounds_ms {
		columns << "COUNT(CASE WHEN outcome != 'started' AND duration_ms <= ${ms} THEN 1 END)"
	}
	return columns.join(', ')
}

fn metric_values(row []string) !map[string]json2.Any {
	mut values := audit_metrics(row)
	completed := contracts.telemetry_completed(row[0].i64(), row[2].i64())
	if !contracts.telemetry_outcomes_valid(completed, row[3].i64(), row[4].i64(), row[5].i64()) {
		return error('Inconsistent activity counts')
	}
	values['completed'] = completed
	values['durationSumMs'] = row[8].i64()
	mut buckets := map[string]json2.Any{}
	for i, ms in bucket_bounds_ms {
		buckets[ms.str()] = row[9 + i].i64()
	}
	buckets['+Inf'] = completed
	values['durationBucketsMs'] = buckets
	return values
}

// Aggregate the entire filtered history in SQLite. Each terminal event
// contributes one measurement, even if there is no matching start.
pub fn metrics(root string, user string, trace string) !json2.Any {
	mut db, source, args := audit_snapshot(root, user, trace)!
	defer { db.close() }
	columns := metric_columns()
	summary := metric_values(db.query('SELECT ' + columns + source, args)![0])!
	mut by_category := []json2.Any{}
	// Only constants are interpolated. Both caller-supplied filters are bound.
	prefix := "substr(action, 1, instr(action || '.', '.') - 1)"
	category := "CASE WHEN ${prefix} IN ('" + categories.join("','") + "') THEN ${prefix} ELSE 'other' END"
	for row in db.query('SELECT ' + category + ', ' + columns + source + ' GROUP BY 1 ORDER BY 1', args)! {
		mut values := metric_values(row[1..])!
		values['category'] = row[0]
		by_category << json2.Any(values)
	}
	return {
		'summary':    json2.Any(summary)
		'categories': json2.Any(by_category)
	}
}

// A native report carries i64 counts. json2 decodes small JSON numbers as
// f64, so allow a round trip only when the value is integral and in range.
fn metric_count(values map[string]json2.Any, key string) !i64 {
	number, outside := schema_integer(field(values, key))
	if outside != 0 || number < 0 {
		return error('Invalid telemetry value')
	}
	return number
}

fn metric_seconds(ms i64) string {
	if ms % 1000 == 0 {
		return (ms / 1000).str()
	}
	return '${ms / 1000}.${ms % 1000:03}'.trim_right('0')
}

// Only fixed category, outcome and bucket labels can reach this text format.
// No diagnostic, user, agent, trace, or raw action name is interpolated.
pub fn prometheus(report json2.Any) !string {
	summary := field(report.as_map(), 'summary').as_map()
	events := metric_count(summary, 'events')!
	traces := metric_count(summary, 'traces')!
	rows := field(report.as_map(), 'categories')
	if rows !is []json2.Any || rows.len > categories.len || traces > events {
		return error('Invalid telemetry categories')
	}
	mut lines := [
		'# HELP hashish_events_total Activity events in the selected history.',
		'# TYPE hashish_events_total counter',
		'hashish_events_total ${events}',
		'# HELP hashish_traces_total Distinct traces in the selected history.',
		'# TYPE hashish_traces_total counter',
		'hashish_traces_total ${traces}',
		'# HELP hashish_action_starts_total Recorded action starts.',
		'# TYPE hashish_action_starts_total counter',
	]
	mut actions := [
		'# HELP hashish_actions_total Terminal actions by outcome.',
		'# TYPE hashish_actions_total counter',
	]
	mut durations := [
		'# HELP hashish_action_duration_seconds Elapsed seconds for terminal actions.',
		'# TYPE hashish_action_duration_seconds histogram',
	]
	mut remaining := events
	mut seen := map[string]bool{}
	for row in rows.as_array() {
		values := row.as_map()
		label := str_field(values, 'category')
		if label !in categories || label in seen {
			return error('Invalid telemetry category')
		}
		seen[label] = true
		started := metric_count(values, 'started')!
		total := metric_count(values, 'events')!
		completed := metric_count(values, 'completed')!
		if total > remaining || contracts.telemetry_completed(total, started) != completed
			|| !contracts.telemetry_outcomes_valid(completed, metric_count(values, 'success')!,
				metric_count(values, 'failure')!, metric_count(values, 'denied')!) {
			return error('Inconsistent telemetry counts')
		}
		remaining -= total
		lines << 'hashish_action_starts_total{category="${label}"} ${started}'
		for outcome in outcomes {
			count := metric_count(values, outcome)!
			actions << 'hashish_actions_total{category="${label}",outcome="${outcome}"} ${count}'
		}
		buckets := field(values, 'durationBucketsMs').as_map()
		mut previous := i64(0)
		for i in 0 .. bucket_bounds_ms.len + 1 {
			last := i == bucket_bounds_ms.len
			key := if last { '+Inf' } else { bucket_bounds_ms[i].str() }
			le := if last { '+Inf' } else { metric_seconds(bucket_bounds_ms[i]) }
			count := metric_count(buckets, key)!
			if !contracts.telemetry_bucket_valid(previous, count, completed, last) {
				return error('Invalid telemetry histogram')
			}
			previous = count
			durations << 'hashish_action_duration_seconds_bucket{category="${label}",le="${le}"} ${count}'
		}
		sum := metric_seconds(metric_count(values, 'durationSumMs')!)
		durations << 'hashish_action_duration_seconds_sum{category="${label}"} ${sum}'
		durations << 'hashish_action_duration_seconds_count{category="${label}"} ${completed}'
	}
	if remaining != 0 {
		return error('Inconsistent telemetry counts')
	}
	lines << actions
	lines << durations
	return lines.join('\n') + '\n'
}
