module extension

import json2

fn test_retry_headers_match_pinned_pi_with_integer_lower_bounds() ! {
	raw := $embed_file('@VMODROOT/sdk/extension/testdata/pi-provider-delay.json').to_string()
	fixture := json2.decode[map[string]json2.Any](raw, strict: true)!
	assert fixture['revision']!.str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	rows := fixture['cases']!.as_array()
	assert rows.len == 28
	for entry in rows {
		item := entry.as_map()
		hint := model_retry_after(item['ms']!.str(), item['after']!.str(), fixture['now']!.i64())
		assert hint == item['hint']!.int(), item.str()
	}
}

fn test_retry_headers_refuse_ambiguous_or_excessive_values() {
	for invalid in ['.', '1.2.3', '2s', '1e4', '+5', '-1', '0x40', '2:3',
		'3 4', '1,20', 'Sunday', 'Sun, 02 Mar 2026 10:00:05 GMT', '5'.repeat(300) + 'x'] {
		assert model_retry_after(invalid, '3', 0) == 3000
		assert model_retry_after('', invalid, 0) == 0
	}
	assert model_retry_after(' \t.0000001 ', '', 0) == 1
	assert model_retry_after('0', '40', 0) == 0
	assert model_retry_after('60000.01', '1', 0) == 60001
	assert model_retry_after('', '0'.repeat(4096) + '60.000000001', 0) == 60001
	assert model_retry_after('', '9'.repeat(16384), 0) == 60001
	assert bounded_header_delay(max_i64, 9007199254740991) == 60001
	assert bounded_header_delay(max_i64, max_i64) == 0
}

fn test_worker_retry_hint_cannot_mix_with_protected_signals() ! {
	for status in 399 .. 601 {
		for ms in [-1,0,1,60000,60001,max_int] {
			for mask in 0 .. 8 {
				interrupted := mask & 1 != 0
				limited := mask & 2 != 0
				overflow := mask & 4 != 0
				assert worker_hint_valid(status, interrupted, limited, overflow, ms) ==
					(ms == 0 || (ms > 0 && ms <= 60000 && mask == 0
					&& status in [429,500,502,503,504,520,524,525]))
			}
		}
	}
	for bad in [ModelFailure{status:429, provider_limit:true, retry_after_ms:1},
		ModelFailure{status:503, context_overflow:true, retry_after_ms:1},
		ModelFailure{interrupted:true, retry_after_ms:1}, ModelFailure{status:403, retry_after_ms:3},
		ModelFailure{status:429, retry_after_ms:60001}] {
		if _ := failure_frame('ext.model-local',bad) { assert false }
	}
}
