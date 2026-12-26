module durable

import hashish.internal.model { ModelFailure, field, parse_json, str_field }
import hashish.internal.schema
import json2

fn test_pinned_provider_delay_composes_with_durable_backoff() ! {
	raw := $embed_file('@VMODROOT/sdk/extension/testdata/pi-provider-delay.json').to_string()
	fixture := parse_json(raw)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	now := field(fixture, 'now').i64()
	mut checked := 0
	for row in field(fixture, 'schedule').as_array() {
		item := row.as_map()
		settings := {
			'enabled': json2.Any(true)
			'maxRetries': json2.Any(3)
			'baseDelayMs': field(item, 'base')
			'maxAgentDelayMs': field(item, 'cap')
		}
		policy := schema.retry_policy(settings)!
		attempt := field(item, 'attempt').int()
		assert delay_for(policy, attempt) == field(item, 'local').int()
		waits := field(item, 'waits').as_array()
		for index, input in field(fixture, 'cases').as_array() {
			hint := field(input.as_map(), 'hint').int()
			delay := waits[index].int()
			mut task := {
				'kind': json2.Any('generation')
				'status': json2.Any('running')
				'retryPolicy': json2.Any(settings)
				'attempt': json2.Any(attempt)
				'leaseUntil': json2.Any(0)
			}
			failure := ModelFailure{http_status:429, retry_after_ms:hint}
			schedule_generation(mut task, now, true, false, hint)!
			summary_at := summary_retry_action(policy, attempt, now, failure)!
			checked++
			if delay == 0 {
				assert str_field(task, 'status') == 'failed' && 'retry' !in task
				assert summary_at == 0
				continue
			}
			retry := field(task, 'retry').as_map()
			assert ('retryAfterMs' in retry) == (delay > field(item, 'local').int())
			assert field(retry, 'at').i64() == now + delay && summary_at == now + delay
			assert claim_decision(task, true, now + delay - 1)! == 0
			assert claim_decision(task, false, now + delay)! == 0
			assert claim_decision(task, true, now + delay)! == 1
		}
	}
	assert checked == 112
}
