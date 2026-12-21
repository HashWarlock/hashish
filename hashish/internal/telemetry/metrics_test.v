module telemetry

import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, sha, str_field }
import json2
import os
import rand

fn test_metrics_empty_and_invalid_scope_stay_read_only() ! {
	root := os.join_path(os.temp_dir(), 'hs-metrics-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	report := metrics(root, '', '')!
	summary := field(report.as_map(), 'summary').as_map()
	assert field(summary, 'events').i64() == 0
	assert field(summary, 'completed').i64() == 0
	assert field(report.as_map(), 'categories').as_array().len == 0
	assert prometheus(report)!.contains('hashish_events_total 0\n')
	if _ := metrics(root, 'email@example.org', '') {
		assert false
	}
	if _ := metrics(root, '', "' OR 1=1") {
		assert false
	}
	assert !os.exists(root)
}

fn test_metrics_count_completions_and_protect_labels() ! {
	root := os.join_path(os.temp_dir(), 'hs-metrics-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('metrics user')
	trace := rand.uuid_v4()
	base := AuditEvent{trace, user, 'privateAgent', 'skill.privateName', 'privateNode', 'started', 9999}
	for event in [
		base,
		AuditEvent{ ...base, outcome: 'success', duration_ms: 5 },
		AuditEvent{ ...base, outcome: 'failure', duration_ms: 6 },
		AuditEvent{ ...base, outcome: 'denied', duration_ms: 10001 },
		AuditEvent{ ...base, trace: 'privateTrace', action: 'unknown.privateAction', outcome: 'success', duration_ms: 0 },
		AuditEvent{ ...base, trace: 'privateTrace', action: 'workflow.privateWorkflow', user: 'anonymous' },
		AuditEvent{ ...base, trace: 'secondTrace', action: 'cli.activity', user: sha('another user'), outcome: 'success', duration_ms: 250 },
	] {
		audit_event(root, event)!
	}
	all := metrics(root, '', '')!
	summary := field(all.as_map(), 'summary').as_map()
	assert field(summary, 'events').i64() == 7
	assert field(summary, 'traces').i64() == 3
	assert field(summary, 'completed').i64() == 5
	assert field(summary, 'durationSumMs').i64() == 10262
	series := field(all.as_map(), 'categories').as_array()
	assert series.map(str_field(it.as_map(), 'category')) == ['cli', 'other', 'skill', 'workflow']
	own := metrics(root, user, '')!
	assert field(field(own.as_map(), 'summary').as_map(), 'events').i64() == 5
	scoped := metrics(root, user, trace)!
	group := field(scoped.as_map(), 'categories').as_array()
	assert group.len == 1
	skill := group[0].as_map()
	assert str_field(skill, 'category') == 'skill'
	assert field(skill, 'started').i64() == 1
	assert field(skill, 'completed').i64() == 3
	assert field(skill, 'durationSumMs').i64() == 10012
	assert field(skill, 'meanDurationMs').f64() == 3337.33
	assert field(skill, 'maxDurationMs').i64() == 10001
	buckets := field(skill, 'durationBucketsMs').as_map()
	assert field(buckets, '5').i64() == 1
	assert field(buckets, '10').i64() == 2
	assert field(buckets, '10000').i64() == 2
	assert field(buckets, '+Inf').i64() == 3
	text := prometheus(parse_json(encode(all))!)!
	assert text.ends_with('\n')
	assert text.contains('hashish_events_total 7\n')
	assert text.contains('hashish_traces_total 3\n')
	assert text.contains('hashish_action_starts_total{category="workflow"} 1\n')
	for outcome in ['success', 'failure', 'denied'] {
		assert text.contains('hashish_actions_total{category="skill",outcome="${outcome}"} 1\n')
	}
	assert text.contains('hashish_action_duration_seconds_bucket{category="skill",le="0.005"} 1\n')
	assert text.contains('hashish_action_duration_seconds_bucket{category="skill",le="10"} 2\n')
	assert text.contains('hashish_action_duration_seconds_bucket{category="skill",le="+Inf"} 3\n')
	assert text.contains('hashish_action_duration_seconds_sum{category="skill"} 10.012\n')
	assert text.contains('hashish_action_duration_seconds_count{category="skill"} 3\n')
	assert text.contains('hashish_action_duration_seconds_count{category="workflow"} 0\n')
	for private_label in [trace, user, 'private', 'anonymous', 'unknown', 'cli.activity'] {
		assert !encode(all).contains(private_label)
		assert !text.contains(private_label)
	}
}

fn test_prometheus_rejects_untrusted_category_labels() ! {
	for category in ['skill.secret', 'user', 'tool"\nother_metric 5'] {
		bad := json2.Any({
			'summary':    json2.Any({
				'events': json2.Any(1)
				'traces': 1
			})
			'categories': [json2.Any({
				'category': json2.Any(category)
			})]
		})
		if _ := prometheus(bad) {
			assert false
		} else {
			assert err.msg() == 'Invalid telemetry category'
		}
	}
}

fn test_metrics_reject_inconsistent_counts_and_histograms() {
	assert contracts.telemetry_completed(max_i64, max_i64) == 0
	assert contracts.telemetry_completed(0, 1) == -1
	assert contracts.telemetry_outcomes_valid(max_i64, 1, max_i64 - 1, 0)
	assert !contracts.telemetry_outcomes_valid(max_i64, 1, max_i64, 0)
	assert !contracts.telemetry_outcomes_valid(2, 0, 1, 0)
	assert !contracts.telemetry_bucket_valid(3, 2, 3, false)
	assert !contracts.telemetry_bucket_valid(2, 4, 3, false)
	assert !contracts.telemetry_bucket_valid(1, 2, 3, true)
	assert contracts.telemetry_bucket_valid(1, 3, 3, true)
}

fn test_metric_counts_are_exact_nonnegative_integers() ! {
	for invalid in [json2.Any(-1), 0.25, max_u64, '1', false, json2.null] {
		if _ := metric_count({
			'events': invalid
		}, 'events') {
			assert false
		}
	}
	assert metric_count({
		'events': json2.Any(-0.0)
	}, 'events')! == 0
	assert metric_count({
		'events': json2.Any(u64(max_i64))
	}, 'events')! == max_i64
	assert metric_seconds(max_i64) == '9223372036854775.807'
}

fn test_export_checks_counts_again_after_serialization() ! {
	root := os.join_path(os.temp_dir(), 'hs-metrics-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	audit_event(root, AuditEvent{'trace', 'anonymous', '', 'auth.login', '', 'failure', 5})!
	source := metrics(root, '', '')!
	mut report := source.as_map().clone()
	mut row := field(report, 'categories').as_array()[0].as_map().clone()
	row['success'] = 1
	report['categories'] = [json2.Any(row)]
	if _ := prometheus(report) {
		assert false, 'Contradictory terminal outcomes reached the exporter'
	} else {
		assert err.msg() == 'Inconsistent telemetry counts'
	}
}
