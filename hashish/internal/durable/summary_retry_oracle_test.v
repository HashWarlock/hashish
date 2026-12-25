module durable

import hashish.internal.contracts
import hashish.internal.model { ModelFailure, field, parse_json, str_field }
import hashish.internal.schema
import json2

fn summary_retry_fixture() !map[string]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-summary-retry.json').to_string()
	fixture := parse_json(raw)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return fixture
}

fn test_summary_retry_http_agrees_with_compaction_task() ! {
	fixture := summary_retry_fixture()!
	policy := schema.retry_policy(field(fixture, 'defaults'))!
	start := field(fixture, 'from').i64()
	rows := field(fixture, 'http').as_array()
	assert rows.len == 200
	mut scheduled := 0
	for i, row in rows {
		status := number(field(row.as_map(), 'status'))!
		assert status == 400 + i
		expected := field(row.as_map(), 'until').i64()
		assert contracts.retry_http(status, false) == (expected > 0)
		deadline := summary_retry_action(policy, 1, start, ModelFailure{http_status: status})!
		assert deadline == expected, 'HTTP ' + status.str()
		if deadline > 0 { scheduled++ }
	}
	assert scheduled == 8
}

fn test_summary_retry_backoff_and_wakes_agree_with_compaction_task() ! {
	rows := field(summary_retry_fixture()!, 'cases').as_array()
	assert rows.len == 44
	mut scheduled := 0
	for i, row in rows {
		item := row.as_map()
		policy := schema.retry_policy(field(item, 'policy'))!
		attempt := number(field(item, 'attempt'))!
		start := field(item, 'from').i64()
		expected := field(item, 'until').i64()
		failure := ModelFailure{
			http_status:    number(field(item, 'status'))!
			provider_limit: field(item, 'limited').bool()
		}
		at := summary_retry_action(policy, attempt, start, failure)!
		assert at == expected, 'Retry case ' + i.str()
		if at == 0 {
			assert 'nextAttempt' !in item
			continue
		}
		scheduled++
		assert at - start == delay_for(policy, attempt)
		prior := {
			'retry': json2.Any({
				'from':   json2.Any(start)
				'at':     at
				'reason': 'transient'
			})
		}
		// Use the live checkpoint reader and claim decisions. A premature
		// wake must leave the deadline and attempt unchanged.
		draft := SummaryDraft{
			policy:    policy
			guard:     fn () ! {}
			scheduled: fn () ! {}
		}
		assert draft.retry_route(prior, 'retry', attempt, false, at - 1)! == 3
		assert str_field(item, 'early') == 'sleeping'
		assert draft.retry_route(prior, 'retry', attempt, true, at)! == 0
		assert draft.retry_route(prior, 'retry', attempt, false, at)! == 1
		assert str_field(item, 'due') == 'running'
		assert number(field(item, 'nextAttempt'))! == attempt + 1
	}
	assert scheduled == 25
}

fn test_summary_retry_abort_agrees_with_compaction_task() ! {
	rows := field(summary_retry_fixture()!, 'cancellations').as_array()
	assert rows.len == 3
	for i, row in rows {
		item := row.as_map()
		assert str_field(item, 'stage') == ['before', 'inFlight', 'waiting'][i]
		assert number(field(item, 'calls'))! == [0, 1, 1][i]
		assert str_field(item, 'outcome') == 'aborted'
		phase := str_field(item, 'before')
		assert phase == ['summarize', 'summarize', 'retry'][i]
		// Pi's 'before' case already has a selected task, matching an
		// issued V lease before dispatch. An unclaimed request has no
		// such checkpoint and cannot create a cancellation receipt.
		assert contracts.summary_cancel('new', true, true) == 0
		state := if phase == 'summarize' { 'running' } else { 'retry' }
		assert contracts.summary_cancel(state, true, true) == 1
		assert contracts.summary_cancel(state, false, true) == 0
		assert contracts.summary_cancel(state, true, false) == 0
	}
	assert contracts.summary_cancel('cancelled', true, true) == 2
	for state in ['complete', 'failed'] {
		assert contracts.summary_cancel(state, true, true) == 0
	}
}

fn test_summary_retry_completion_agrees_with_compaction_task() ! {
	rows := field(summary_retry_fixture()!, 'outcomes').as_array()
	assert rows.len == 5
	mut completed := 0
	for row in rows {
		item := row.as_map()
		if summary := compaction_summary_text(field(item, 'reply')) {
			assert str_field(item, 'outcome') == 'completed'
			assert summary == str_field(item, 'summary')
			completed++
		} else {
			assert str_field(item, 'outcome') == 'failed'
			assert str_field(item, 'summary') == ''
		}
	}
	assert completed == 1
}
