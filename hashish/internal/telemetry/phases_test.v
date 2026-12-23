module telemetry

import hashish.internal.model { encode, field, render, sha, str_field }
import hashish.internal.storage { private_sqlite_writer }
import json2
import os
import rand
import time

fn test_phase_labels_cover_only_committed_attempts() ! {
	root := os.join_path(os.temp_dir(), 'phase-check-' + rand.uuid_v4())
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	user := sha('owner')
	trace := RunTrace{root, 'fixture', user}
	timer := time.new_stopwatch()
	for status in ['completed', 'aborted', 'pending', 'failed'] {
		trace.record_phase('mapper', .request, status, false, timer)!
		trace.record_phase('mapper', .check, status, false, timer)!
	}
	trace.record_phase('mapper', .request, 'pending', true, timer)!
	for status in ['failed', 'aborted', 'running', 'completed', 'private-data'] {
		if _ := trace.record_phase('mapper', .request, status, true, timer) {
			assert false
		}
	}
	if _ := trace.record_phase('mapper', .check, 'pending', true, timer) {
		assert false
	}
	if _ := trace.record_phase('mapper', .request, 'running', false, timer) {
		assert false
	}
	if _ := phase_metrics(root, 'anonymous') {
		assert false
	}
	if _ := phase_batch(root, '', 10000, 10000) {
		assert false
	}
	assert phase_metrics(root, sha('other'))!.as_array().len == 0
	assert vroom_metrics(root, user)!.as_array().len == 0
	rows := phase_metrics(root, user)!.as_array()
	assert rows.len == 9
	mut observed := []string{}
	for item in rows {
		row := item.as_map()
		assert field(row, 'count').int() == 1
		observed << str_field(row, 'outcome')
	}
	assert observed == ['aborted', 'done', 'faulted', 'next=check', 'aborted', 'done', 'faulted',
		'next=request', 'sleeping']
}

// Exercise the upper and lower bounds without sleeping or reading the wall clock.
fn test_personal_batch_matches_chord_intervals_and_percentiles() ! {
	root := os.join_path(os.temp_dir(), 'phase-export-' + rand.uuid_v4())
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	user := sha('reader')
	other := sha('second')
	mut db := private_sqlite_writer(root, audit_database)!
	defer { db.close() }
	db.exec(audit_schema)!
	db.exec("WITH RECURSIVE durations(n) AS (SELECT 1 UNION ALL
		SELECT n+1 FROM durations WHERE n<20)
		INSERT INTO activity SELECT n,'1970-01-01T00:00:19.999Z','private','${user}',
		'agent','vroom.phase.request.done','','success',n FROM durations;
		INSERT INTO activity VALUES
		(21,'1970-01-01T00:00:10.000Z','private','${user}','','vroom.phase.check.next','','success',0),
		(22,'1970-01-01T00:00:09.999Z','private','${user}','','vroom.phase.request.aborted','','success',8),
		(23,'1970-01-01T00:15:10.000Z','private','${user}','','vroom.phase.request.faulted','','failure',3),
		(24,'1970-01-01T00:00:10.000Z','private','${other}','','vroom.phase.check.next','','success',2),
		(25,'1970-01-01T00:00:10.000Z','private','${user}','','vroom.phase.check.extra','','failure',9),
		(26,'1970-01-01T00:00:10.000Z','private','${user}','','vroom.phase.request.done','','started',0);")!
	rows := phase_metrics(root, user)!.as_array()
	assert rows.len == 4
	row := rows[2].as_map()
	for key, expected in {
		'count': 20
		'p50Ms': 10
		'p95Ms': 19
		'p99Ms': 20
	} {
		assert field(row, key).int() == expected
	}
	for invalid in [-10000, 0, 1, 910001, 920000] {
		if _ := phase_batch(root, user, invalid, 910002) {
			assert false
		}
	}
	batch := phase_batch(root, user, 910000, 910001)!
	assert encode(batch) == encode(phase_batch(root, user, 910000, 940000)!)
	assert !encode(batch).contains('private') && !encode(batch).contains(user)
	mut recorder := ingest_recorder(100)!
	recorder.measure(10000, 'histogram', phase_duration, 0, phase_labels('vroom.phase.check.next'), 'ms')!
	for n in 1 .. 21 {
		recorder.measure(19999, 'histogram', phase_duration, n, phase_labels('vroom.phase.request.done'), 'ms')!
	}
	expected := recorder.take(910000, false)!
	assert render(batch, .canonical) == render(expected, .canonical)
	assert field(phase_batch(root, other, 910000, 910002)!.as_map(), 'metrics').as_array().len == 1
}

fn test_buffered_stream_timing_has_no_side_effects_before_release() ! {
	root := os.join_path(os.temp_dir(), 'stream-timing-' + rand.uuid_v4())
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	trace := RunTrace{root, 'fixture', sha('owner')}
	mut timings := StreamTimings{}
	timer := time.new_stopwatch()
	timings.delta(timer)
	timings.preview(timer)
	initial := timings.first_delta_ms
	timings.delta(timer)
	assert timings.first_delta_ms == initial
	assert !os.exists(audit_path(root)!)
	timings.record(trace, 'mapper')!
	results := vroom_metrics(root, trace.user)!.as_array()
	assert results.len == 2
	assert str_field(results[0].as_map(), 'action') == 'vroom.first_delta'
	assert str_field(results[1].as_map(), 'action') == 'vroom.first_preview'
	assert field(results[0].as_map(), 'durationSumMs').i64() == initial
	assert field(results[1].as_map(), 'durationSumMs').i64() >= initial
}

fn test_phase_window_benchmark() ! {
	if os.getenv('HASHISH_PHASE_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'phase-window-' + rand.uuid_v4())
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	user := sha('reader')
	mut db := private_sqlite_writer(root, audit_database)!
	defer { db.close() }
	db.exec(audit_schema)!
	// Prior history plus every allowed outcome in each of 90 closed intervals.
	db.exec("WITH RECURSIVE nums(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM nums WHERE i<100000)
		INSERT INTO activity SELECT i,'1970-01-01T00:00:00.000Z','fixture','${user}','','vroom.phase.request.done','','success',i FROM nums;
		WITH RECURSIVE buckets(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM buckets WHERE i<90),
		labels(name) AS (VALUES ('request.done'),('request.aborted'),('request.faulted'),
			('request.next'),('request.sleeping'),('check.done'),('check.aborted'),('check.faulted'),('check.next'))
		INSERT INTO activity SELECT NULL,strftime('%Y-%m-%dT%H:%M:%fZ',i*10,'unixepoch'),
		'fixture','${user}','','vroom.phase.' || name,'','success',i FROM buckets, labels;")!
	mut samples := []i64{}
	for i in 0 .. 110 {
		timer := time.new_stopwatch()
		batch := phase_batch(root, user, 910000, 910001)!
		elapsed := timer.elapsed().nanoseconds()
		assert field(batch.as_map(), 'metrics').as_array().len == 810
		if i >= 10 { samples << elapsed }
	}
	mut sorted := samples.clone()
	sorted.sort()
	println(encode(json2.Any({
		'warmup': json2.Any(10)
		'samples': samples.len
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
		'ns': json2.Any(samples.map(json2.Any(it)))
	})))
}
