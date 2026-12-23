module telemetry

import hashish.internal.model { field, sha }
import os
import rand

fn test_vroom_metrics_use_nearest_rank_and_respect_identity() ! {
	root := os.join_path(os.temp_dir(), 'vroom-telemetry-' + rand.uuid_v4())
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	user := sha('user')
	if _ := vroom_metrics(root, '') { assert false }
	assert vroom_metrics(root,user)!.as_array().len == 0
	for i in 0 .. 22 {
		audit_event(root, AuditEvent{
			trace: 'fixture'
			user: if i == 0 { sha('other') } else { user }
			action: 'vroom.create'
			outcome: if i == 21 { 'started' } else if i == 20 { 'failure' } else { 'success' }
			duration_ms: i64(i)
		})!
	}
	rows := vroom_metrics(root,user)!.as_array()
	assert rows.len == 1
	row := rows[0].as_map()
	for key, expected in {'completed':20, 'success':19, 'failure':1, 'durationSumMs':210,
		'p50Ms':10, 'p95Ms':19, 'p99Ms':20, 'maxMs':20, 'minMs':1} {
		assert field(row,key).int() == expected
	}
}

fn test_preview_metrics_exclude_other_subjects_and_unfinished_writes() ! {
	root := os.join_path(os.temp_dir(), 'preview-metrics-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(root)!
	user := sha('owner')
	for i, outcome in ['started', 'success', 'denied', 'failure', 'success'] {
		audit_event(root, AuditEvent{
			trace: 'fixture'
			user: if i == 4 { sha('other') } else { user }
			action: 'vroom.preview'
			outcome: outcome
			duration_ms: i64(i)
		})!
	}
	rows := vroom_metrics(root, user)!.as_array()
	assert rows.len == 1
	row := rows.first().as_map()
	assert field(row, 'action').str() == 'vroom.preview'
	for key, expected in {'completed':3, 'success':1, 'failure':1, 'denied':1, 'durationSumMs':6,
		'p50Ms':2, 'p95Ms':3, 'p99Ms':3} {
		assert field(row, key).int() == expected
	}
}
