module extension

import json2
import os

struct StreamDiagnostic {
	message string @[required]
	retry   bool   @[required]
}

struct DiagnosticFixture {
	revision    string             @[required]
	expressions int                @[required]
	cases       []StreamDiagnostic @[required]
}

fn test_stream_diagnostic_oracle_and_redaction() ! {
	raw := os.read_file(os.join_path(@VMODROOT, 'sdk', 'extension', 'testdata', 'pi-stream-errors.json'))!
	fixture := json2.decode[DiagnosticFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.expressions == 71 && fixture.cases.len == 223
	mut transient := 0
	for row in fixture.cases {
		failure := model_stream_error(row.message)
		if failure is ModelFailure {
			assert row.retry, row.message
			assert failure_frame('ext.model-local', failure)! == '{"protocol":1,"name":"ext.model-local","failure":{"interrupted":true}}'
			transient++
		} else {
			assert !row.retry, row.message
			assert failure.msg() in ['Model stream failed', 'Invalid model stream error']
		}
	}
	assert transient == 95
}

fn test_stream_error_boundaries_and_overflow_priority() {
	for message in ['timeout ' + 'x'.repeat(max_bytes - 8), 'request to a failed, reason:',
		'networkéerror', 'request to a\u0085b failed, reason:', 'network🌐error network-error'] {
		assert model_stream_error(message) is ModelFailure
	}
	for message in ['timeout ' + 'x'.repeat(max_bytes - 7), 'billing, provider returned an error',
		'overloaded: context window exceeded', 'timeout and prompt too long', '4290_5000',
		'request to x\ufeffy failed, reason:', 'EPIPE_'.repeat(10000),
		'request to '.repeat(5000), 'provider.'.repeat(7000), 'x'.repeat(65530) + 'timeOU',
		[u8(0xff)].bytestr() + 'timeout'] {
		assert model_stream_error(message) !is ModelFailure
	}
}

fn test_exactly_one_failure_can_cross_the_worker_pipe() {
	mut accepted := 0
	for status in -1 .. 601 {
		for mask in 0 .. 8 {
			failure := ModelFailure{
				status: status
				interrupted: mask & 1 != 0
				provider_limit: mask & 2 != 0
				context_overflow: mask & 4 != 0
			}
			retry := status in [429, 500, 502, 503, 504, 520, 524, 525]
			expected := (mask == 0 && status >= 400 && status <= 599) || (mask == 1 && status == 0)
				|| (mask == 2 && retry) || (mask == 4 && (status in [400, 413] || retry))
			if _ := failure_frame('ext.model-local', failure) {
				assert expected
				accepted++
			} else {
				assert !expected
			}
		}
	}
	assert accepted == 219
}
