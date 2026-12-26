module telemetry

import hashish.internal.model { encode, field, sha, str_field }
import json2
import os
import rand
import time

fn test_stream_metrics_omit_absent_clocks_and_isolate_accounts() ! {
	root := os.join_path(os.temp_dir(), 'vroom-stream-' + rand.uuid_v4())
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	trace := RunTrace{root, 'private-trace', sha('owner')}
	peer := RunTrace{root, 'private-other', sha('other')}
	assert stream_metrics(root, trace.user)!.as_array().len == 0
	assert !os.exists(os.join_path(root, audit_database))
	trace.event('mapper', 'vroom.inference', '', 'success', time.new_stopwatch())!
	assert stream_metrics(root, trace.user)!.as_array().len == 0
	mut deferred := StreamTimings{}
	deferred.record_stream(trace, 'review', 'failed')!
	deferred.observe(0, -1)
	deferred.wait_for_poll()
	deferred.record_stream(trace, 'review', 'pending')!
	assert stream_metrics(root, trace.user)!.as_array().len == 0

	for i in 0 .. 20 {
		mut sample := StreamTimings{ first_delta_ms: i + 5, first_preview_ms: i + 105 }
		sample.observe(3, i)
		sample.record_stream(trace, 'review', 'completed')!
	}
	mut legacy := StreamTimings{first_delta_ms: 0}
	legacy.observe(1, -1)
	legacy.record_stream(trace, 'review', 'completed')!
	legacy.interrupt()
	legacy.record_stream(trace, 'review', 'pending')!
	legacy.record_stream(trace, 'review', 'aborted')!
	mut no_text := StreamTimings{}
	no_text.observe(0, -1)
	no_text.record_stream(trace, 'review', 'completed')!
	no_text.record_stream(trace, 'review', 'pending')!
	no_text.record_stream(peer, 'peer_provider', 'failed')!
	rows := stream_metrics(root, trace.user)!.as_array()
	assert rows.len == 4
	assert rows.map(str_field(it.as_map(), 'outcome')) == ['aborted','completed','failed','interrupted']
	assert !encode(json2.Any(rows)).contains('private') && !encode(json2.Any(rows)).contains('peer_provider')
	row := rows[1].as_map()
	assert field(row, 'attempts').int() == 22 && field(row, 'withText').int() == 21
	assert field(row, 'deltas').int() == 61
	for key, expected in {
		'firstText': [20, 190, 9, 18, 19]
		'firstDelta': [21, 290, 14, 23, 24]
		'firstPreview': [20, 2290, 114, 123, 124]
	} {
		values := field(row, key).as_map()
		for i, label in ['count', 'totalMs', 'p50Ms', 'p95Ms', 'p99Ms'] {
			assert field(values, label).int() == expected[i], key + ' ' + label
		}
	}
	assert rows[2].as_map().len == 5
	assert 'firstText' !in rows[3].as_map() && 'firstPreview' !in rows[3].as_map()
	assert field(field(rows[3].as_map(), 'firstDelta').as_map(), 'p50Ms').int() == 0
	assert stream_metrics(root, peer.user)!.as_array().len == 1
	if _ := stream_metrics(root, 'anonymous') { assert false }
}

fn test_stream_metrics_reject_impossible_combinations_before_opening_the_database() ! {
	root := os.join_path(os.temp_dir(), 'bad-stream-' + rand.uuid_v4())
	trace := RunTrace{root, 'fixture', sha('owner')}
	for tuple in [[0, 0, 0, 0], [0, -1, -1, 1], [301, 2, 2, 2], [1, -1, -1, -1],
		[1, 5, 4, 6], [1, 2, 5, 4], [1, -2, 1, -1], [1, 55001, 59000, 59100]] {
		mut s := StreamTimings{ first_delta_ms: tuple[2], first_preview_ms: tuple[3] }
		s.observe(tuple[0], tuple[1])
		if _ := s.record_stream(trace, 'review', 'completed') { assert false }
	}
	assert !os.exists(root)
}
