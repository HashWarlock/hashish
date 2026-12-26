module telemetry

import hashish.internal.contracts
import hashish.internal.model { valid_principal }
import json2
import time

pub enum TaskPhase {
	request
	check
}

// Only these nine actions can become signals. Audit labels cannot include
// '=' so immediate retries regain their target phase at the read boundary.
const phase_filter = " AND outcome != 'started' AND action IN (
	'vroom.phase.request.done','vroom.phase.request.aborted','vroom.phase.request.faulted',
	'vroom.phase.request.next','vroom.phase.request.sleeping','vroom.phase.check.done',
	'vroom.phase.check.aborted','vroom.phase.check.faulted','vroom.phase.check.next')"

const phase_duration = 'pi.durable.phase.duration'

fn phase_labels(action string) map[string]json2.Any {
	phase := action.all_before_last('.').all_after_last('.')
	outcome := action.all_after_last('.')
	return {
		'task':    json2.Any(if phase == 'request' { 'pi.generation' } else { 'vroom.context' })
		'phase':   json2.Any(phase)
		'outcome': json2.Any(if outcome == 'next' { 'next=' + phase } else { outcome })
	}
}

pub fn (t RunTrace) record_phase(agent string, phase TaskPhase, status string, scheduled bool, timer time.StopWatch) ! {
	duration := timer.elapsed().milliseconds()
	if !valid_principal(t.user) { return error('Signed-in Vroom principal required') }
	outcome := match contracts.phase_outcome(status, scheduled, phase == .request) {
		contracts.phase_done { 'done' }
		contracts.phase_aborted { 'aborted' }
		contracts.phase_faulted { 'faulted' }
		contracts.phase_next { 'next' }
		contracts.phase_sleeping { 'sleeping' }
		else { return error('Invalid Vroom phase checkpoint') }
	}
	action := 'vroom.phase.' + phase.str() + '.' + outcome
	validate_durable(DurableSignal{
		kind:  .histogram
		name:  phase_duration
		unit:  'ms'
		value: f64(duration)
		attrs: phase_labels(action)
	}, DurableRegistry{ tasks: ['pi.generation', 'vroom.context'], phases: ['request', 'check'] })!
	t.record_elapsed(agent, action, '', if outcome == 'faulted' { 'failure' } else { 'success' }, duration)!
}

// Stream callbacks run serially. Buffer only elapsed times, so blocking on
// audit storage cannot delay the stream or be mistaken for provider failure.
@[heap]
pub struct StreamTimings {
mut:
	first_delta_ms   i64 = -1
	first_preview_ms i64 = -1
	provider_ms      i64 = -1
	deltas           int
	observed         bool
	waiting          bool
	interrupted      bool
}

pub fn (mut s StreamTimings) delta(timer time.StopWatch) {
	if s.first_delta_ms < 0 { s.first_delta_ms = timer.elapsed().milliseconds() }
}

pub fn (mut s StreamTimings) preview(timer time.StopWatch) {
	if s.first_preview_ms < 0 { s.first_preview_ms = timer.elapsed().milliseconds() }
}

pub fn (s &StreamTimings) record(t RunTrace, agent string) ! {
	if s.first_delta_ms >= 0 {
		t.record_elapsed(agent, 'vroom.first_delta', '', 'success', s.first_delta_ms)!
	}
	if s.first_preview_ms >= 0 {
		t.record_elapsed(agent, 'vroom.first_preview', '', 'success', s.first_preview_ms)!
	}
}

pub fn phase_metrics(root string, user string) !json2.Any {
	if !valid_principal(user) { return error('Signed-in Vroom principal required') }
	mut db, source, args := audit_snapshot(root, user, '')!
	defer { db.close() }
	sql := 'WITH observations AS (
		SELECT action, duration_ms,
			ROW_NUMBER() OVER (PARTITION BY action ORDER BY duration_ms) AS position,
			COUNT(*) OVER (PARTITION BY action) AS n' + source + phase_filter + ')
		SELECT action, COUNT(*),
			MAX(CASE WHEN position = (n*50+99)/100 THEN duration_ms END),
			MAX(CASE WHEN position = (n*95+99)/100 THEN duration_ms END),
			MAX(CASE WHEN position = (n*99+99)/100 THEN duration_ms END)
		FROM observations GROUP BY action ORDER BY action'
	mut results := []json2.Any{}
	for row in db.query(sql, args)! {
		mut metric := phase_labels(row[0])
		for i, key in ['count', 'p50Ms', 'p95Ms', 'p99Ms'] {
			metric[key] = row[i + 1].i64()
		}
		results << json2.Any(metric)
	}
	return results
}

// A pull snapshot of the last 90 closed Chord intervals. At most nine
// series per interval fit a single worker batch without truncation. No
// exporter, network destination or acknowledgement cursor is implied.
pub fn phase_batch(root string, user string, before_ms i64, now_ms i64) !json2.Any {
	if !valid_principal(user) || before_ms < ingest_interval_ms || before_ms > now_ms
		|| before_ms > 9007199254740991 || before_ms != ingest_interval(before_ms) {
		return error('Expected a closed 10-second UTC interval boundary in Unix milliseconds')
	}
	mut db, source, mut args := audit_snapshot(root, user, '')!
	defer { db.close() }
	// Audit UTC timestamps have fixed width. Restrict by the principal/at
	// index before converting any timestamps to Chord interval numbers.
	start_ms := before_ms - 90 * ingest_interval_ms
	for ms in [if start_ms > 0 { start_ms } else { i64(0) }, before_ms] {
		args << time.unix_milli(ms).format_ss_milli().replace(' ', 'T') + 'Z'
	}
	sql := "WITH samples AS (
		SELECT action, duration_ms, CAST(strftime('%s',at) AS INTEGER)/10*10000 AS bucket" +
		source + phase_filter + ' AND at >= ? AND at < ?)
		SELECT bucket, action, COUNT(*), SUM(duration_ms), MIN(duration_ms), MAX(duration_ms)
		FROM samples
		GROUP BY bucket, action ORDER BY bucket, action'
	mut rows := []json2.Any{}
	for row in db.query(sql, args)! {
		if row[3].i64() > 9007199254740991 {
			return error('Vroom phase duration exceeds export range')
		}
		rows << json2.Any({
			'intervalMs': json2.Any(row[0].i64())
			'name':       json2.Any(phase_duration)
			'kind':       json2.Any('histogram')
			'unit':       json2.Any('ms')
			'attributes': json2.Any(phase_labels(row[1]))
			'count':      json2.Any(row[2].i64())
			'sum':        json2.Any(row[3].i64())
			'min':        json2.Any(row[4].i64())
			'max':        json2.Any(row[5].i64())
		})
	}
	result := json2.Any({
		'spans':   json2.Any([]json2.Any{})
		'metrics': json2.Any(rows)
	})
	validate_worker_batch(result)!
	return result
}
