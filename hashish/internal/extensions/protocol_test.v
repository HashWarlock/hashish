module extensions

import hashish.internal.contracts
import hashish.internal.model { ModelFailure, field, parse_json, str_field }
import sdk.extension
import json2
import time

fn test_bad_replies_fail_before_results_reach_the_graph() ! {
	worker := Manifest{ name: 'ext.review', output: {
		'approved': json2.Any('boolean')
	} }
	frame := '{"protocol":1,"name":"ext.review","output":{"approved":false}}'
	result := worker.response(frame)!
	assert field(result.as_map(), 'approved') == json2.Any(false)
	for reply in [
		'not json',
		'null',
		'[]',
		frame + frame,
		frame + '\x00',
		frame + '\xff',
		frame.replace('ext.review', 'ext.other'),
		frame.replace('"protocol":1', '"protocol":"1"'),
		frame.replace('"protocol":1', '"protocol":2'),
		frame.replace('"protocol":1', '"protocol":1,"unexpected":true'),
		frame.replace('{"approved":false}', '[]'),
		frame.replace('{"approved":false}', 'null'),
		frame.replace('"approved":false', ''),
		frame.replace('false', '0'),
		frame.replace('false', '"false"'),
		frame.replace('false', 'false,"secret":"hidden"'),
	] {
		if _ := worker.response(reply) {
			assert false, reply
		} else {
			assert err.msg() == invalid_response
		}
	}
}

fn test_stream_reports_only_the_first_validated_delta_even_without_a_preview() ! {
	deltas := chan int{cap: 4}
	seen := chan int{cap: 4}
	mut stream := ModelStream{
		name: 'ext.model-local'
		first_delta: fn [deltas] () { deltas <- 1 }
		publish: fn [seen] (_ string, _ string) ! { seen <- 1 }
	}
	first := '\x1e{"protocol":1,"name":"ext.model-local","model":"local","delta":"Hi"}\n'
	if _ := stream.consume(first.replace('Hi',''),0) { assert false }
	assert deltas.len == 0
	assert stream.consume(first + first + '{}', time.millisecond)! == '{}'
	assert deltas.len == 1 && seen.len == 0
}

fn test_model_stream_handles_fragmented_unicode_and_throttles_publication() ! {
	seen := chan string{cap: 5}
	mut stream := ModelStream{
		name: 'ext.model-local'
		publish: fn [seen] (name string, text string) ! {
			seen <- name + ':' + text
		}
	}
	first := '\x1e{"protocol":1,"name":"ext.model-local","model":"local","delta":"🚦"}\n'
	for i in 0 .. first.len {
		assert stream.consume(first[i..i+1], 0)! == ''
	}
	second := first.replace('🚦', ' go')
	assert stream.consume(second, 90 * time.millisecond)! == ''
	assert stream.consume('', 99 * time.millisecond)! == '' && seen.len == 0
	assert stream.consume('', 100 * time.millisecond)! == '' && seen.len == 1
	initial := <-seen
	assert initial == 'local:🚦 go'
	assert stream.consume(second + second, 180 * time.millisecond)! == ''
	assert stream.consume('', 280 * time.millisecond)! == '' && seen.len == 1
	later := <-seen
	assert later == 'local:🚦 go go go'
	assert stream.consume(second + '{\n', 310 * time.millisecond)! == '{\n'
	assert stream.consume('  "protocol":1,', time.second)! == '  "protocol":1,'
	assert seen.len == 0
	stream.check_final({'text': json2.Any('🚦 go go go go!'), 'model': json2.Any('local')})!
	for bad in [{'text': json2.Any('🚦 go'), 'model': json2.Any('local')},
		{'text': json2.Any('🚦 go go go go!'), 'model': json2.Any('other')}] {
		if _ := stream.check_final(bad) { assert false }
	}
	// Non-model tools get the original bytes, including any invalid prefix.
	mut ordinary := ModelStream{}
	assert ordinary.consume(first, 0)! == first
}

fn test_model_stream_rejects_invalid_mixed_or_oversized_frames_and_denied_publication() ! {
	raw := '\x1e{"protocol":1,"name":"ext.model-local","model":"local","delta":"word"}\n'
	for bad in [raw.replace('"protocol":1','"protocol":"1"'),
		raw.replace('"word"','"first","delta":"word"'),
		raw.replace('"word"','"first","d\\u0065lta":"word"'),
		raw.replace('"word"','1'),raw.replace('"word"','""'),raw.replace('word','\xff'),
		raw.replace('word','\\u0000'),raw.replace('word','x'.repeat(4097)),
		raw.replace('ext.model-local','ext.model-other'),raw.replace('word"', 'word","role":"system"'),
		raw + raw.replace('"local"','"remote"'),raw.repeat(301),'\x1e[]\n','\x1e\n'] {
		mut stream := ModelStream{name:'ext.model-local'}
		if _ := stream.consume(bad, 0) { assert false, 'unexpectedly accepted a malformed frame' }
	}
	mut truncated := ModelStream{name:'ext.model-local'}
	truncated.consume(raw[..raw.len - 1], 0)!
	if _ := truncated.check_final({}) { assert false }
	mut denied := ModelStream{
		name: 'ext.model-local'
		publish: fn (_ string, _ string) ! { return error('revoked') }
	}
	denied.consume(raw, 0)!
	if _ := denied.consume('', time.second) {
		assert false
	} else {
		assert err.msg() == 'revoked'
	}
}

fn retry_worker() Manifest {
	return Manifest{
		name: 'ext.model-local'
		kind: 'tool'
		input: {
			'requestId': json2.Any('string')
			'prompt':    json2.Any('string')
			'context':   json2.Any('object')
		}
		output: {
			'text':         json2.Any('string')
			'model':        json2.Any('string')
			'inputTokens':  json2.Any('integer')
			'outputTokens': json2.Any('integer')
		}
	}
}

fn expect_model_failure(worker Manifest, stream ModelStream, detail string, status int) {
	raw := '{"protocol":1,"name":"ext.model-local","failure":{' + detail + '}}'
	if _ := worker.finish_response(raw, stream) {
		assert false, 'A provider error became a successful output'
	} else {
		assert err.msg() == 'Model provider failed', '${detail} after ${stream.count} deltas'
		if err is ModelFailure {
			assert err.interrupted == (status == 0)
			assert err.http_status == status
			assert !err.provider_limit && !err.context_overflow
		} else {
			assert false, 'Missing typed model failure'
		}
	}
}

fn test_model_failures_are_typed_and_never_returned_as_output() ! {
	worker := retry_worker()
	// Both retryable and permanent HTTP errors reach the host classifier.
	for status in 400 .. 600 {
		expect_model_failure(worker, ModelStream{}, '"httpStatus":' + status.str(), status)
	}
	expect_model_failure(worker, ModelStream{}, '\n  "httpStatus" : 503\t', 503)
	expect_model_failure(worker, ModelStream{}, '"interrupted":true', 0)
	stream := ModelStream{count: 1, model: 'local', text: 'Ready'}
	expect_model_failure(worker, stream, '"interrupted":true', 0)
	late := '{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":503}}'
	for invalid in [stream, ModelStream{fragment: '\x1e{'}] {
		if _ := worker.finish_response(late, invalid) {
			assert false
		} else {
			assert err !is ModelFailure
			assert err.msg() == invalid_response
		}
	}
	normal := '{"protocol":1,"name":"ext.model-local","output":{"text":"Ready: 503","model":"local","inputTokens":7,"outputTokens":1}}'
	assert field(worker.finish_response(normal, stream)!.as_map(), 'text') == json2.Any('Ready: 503')
}

fn expect_invalid_model_response(worker Manifest, raw string) {
	if _ := worker.response(raw) {
		assert false, 'Unexpected model response'
	} else {
		assert err !is ModelFailure, 'Malformed frame became a provider failure: ' + raw
		assert err.msg() == invalid_response
	}
}

fn test_ambiguous_or_unapproved_failures_never_trigger_provider_retry() {
	worker := retry_worker()
	frame := '{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":503}}'
	for bad in ['null', 'false', '"interrupted"', '[]', '{}', '{"interrupted":false}',
		'{"interrupted":1}', '{"interrupted":"true"}', '{"interrupted":null}',
		'{"interrupted":false,"interrupted":true}', '{"interrupted":true,"httpStatus":503}',
		'{"status":503}', '{"httpStatus":503,"message":"private diagnostics"}',
		'{"httpStatus":429,"retryAfter":0}', '{"httpStatus":401,"httpStatus":503}',
		'{"httpStatus":401,"http\\u0053tatus":503}'] {
		expect_invalid_model_response(worker, frame.replace('{"httpStatus":503}', bad))
	}
	for bad in ['null', 'true', '399', '600', '503.1', '503.0', '503.00000000000000001',
		'5.03e2', '1e100', '-503', '"503"', '[503]', '{}', '4294967799'] {
		expect_invalid_model_response(worker, frame.replace('503', bad))
	}
	for bad in [frame + frame, frame + '\xff', frame.replace('local', 'other'),
		frame.replace('"protocol":1', '"protocol":"1"'), frame.replace('"protocol":1', '"protocol":2'),
		frame.replace('"name":', '"name":"ext.other","name":'),
		frame.replace('"failure":', '"failure":{},"f\\u0061ilure":'),
		frame.replace('"failure":', '"retry":true,"failure":'),
		frame.replace('"failure":', '"output":{},"failure":')] {
		expect_invalid_model_response(worker, bad)
	}
	// A matching name alone does not make a worker a model.
	expect_invalid_model_response(Manifest{ ...worker, input: {} }, frame)
	expect_invalid_model_response(Manifest{ ...worker, kind: 'connector' }, frame)
	expect_invalid_model_response(Manifest{ ...worker, name: 'ext.local' },
		frame.replace('ext.model-local', 'ext.local'))
}

struct ProviderTestInput {
	prompt string @[required]
}

struct ProviderTestOutput {
	text string
}

// Exercise the actual SDK pipe envelope and the host decoder together.
// Only synthetic worker-side strings come from the Pi fixture.
fn test_provider_limits_from_pinned_durable_classification() ! {
	worker := retry_worker()
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-retry.json').to_string()
	fixture := parse_json(raw)!.as_map()
	mut rows := field(fixture, 'limits').as_array().clone()
	assert rows.len == 33
	rows << field(fixture, 'overflow').as_array()
	assert rows.len == 100
	request := '{"protocol":1,"kind":"tool","name":"ext.model-local","input":{"prompt":"hello"}}'
	mut suppressed := 0
	mut overflows := 0
	for index, row in rows {
		item := row.as_map()
		code := field(item, 'status').int()
		body := str_field(item, 'body')
		limited := field(item, 'limited').bool()
		assert body != '' && contracts.retry_http(code, false)
		handle := fn [code, body] (_ ProviderTestInput) !ProviderTestOutput {
			return extension.model_http_response(code, body)
		}
		frame := extension.respond[ProviderTestInput, ProviderTestOutput](request, .tool, worker.name, handle)!
		if _ := worker.finish_response(frame, ModelStream{}) {
			assert false, 'Provider error became output'
		} else {
			assert err.msg() == 'Model provider failed'
			if err is ModelFailure {
				assert err.http_status == code && !err.interrupted
				assert err.provider_limit == limited, body
				assert err.context_overflow == (index >= 33 && limited), body
				assert contracts.retry_http(code, err.provider_limit) == !limited
				if err.provider_limit { suppressed++ }
				if err.context_overflow { overflows++ }
			} else {
				assert false, 'Lost typed failure'
			}
		}
	}
	assert suppressed == 60 && overflows == 42
	for code in 400 .. 600 {
		assert extension.model_limit_candidate(code) == (code in [400, 413] || contracts.retry_http(code, false))
		assert !contracts.retry_http(code, true)
	}
}

fn test_context_overflow_is_a_closed_pre_stream_failure_that_never_allows_http_retry() {
	worker := retry_worker()
	prefix := '{"protocol":1,"name":"ext.model-local","failure":{'
	for code in 400 .. 600 {
		frame := prefix + '"contextOverflow":true,"httpStatus":' + code.str() + '}}'
		if code !in [400, 413] && !contracts.retry_http(code, false) {
			expect_invalid_model_response(worker, frame)
			continue
		}
		if _ := worker.finish_response(frame, ModelStream{}) {
			assert false, 'An overflow became a successful result'
		} else {
			assert err.msg() == 'Model provider failed'
			if err is ModelFailure {
				assert err.http_status == code && !err.interrupted
				assert err.context_overflow && err.provider_limit
				assert !contracts.retry_http(code, err.provider_limit)
			} else {
				assert false, 'Missing typed context overflow'
			}
		}
		for stream in [ModelStream{count: 1, model: 'local', text: 'Draft'}, ModelStream{fragment: '\x1e{'}] {
			if _ := worker.finish_response(frame, stream) {
				assert false
			} else {
				assert err !is ModelFailure && err.msg() == invalid_response
			}
		}
		expect_invalid_model_response(Manifest{...worker, kind: 'connector'}, frame)
	}
	for fields in ['"contextOverflow":true', '"contextOverflow":true,"interrupted":true',
		'"httpStatus":503,"contextOverflow":false', '"httpStatus":429,"contextOverflow":1',
		'"httpStatus":400,"contextOverflow":"true"', '"httpStatus":413,"contextOverflow":null',
		'"httpStatus":400.0,"contextOverflow":true', '"httpStatus":"413","contextOverflow":true',
		'"httpStatus":503,"contextOverflow":true,"message":"private diagnostic"',
		'"httpStatus":503,"contextOverflow":true,"providerLimit":true',
		'"httpStatus":400,"contextOverflow":true,"interrupted":false',
		'"httpStatus":400,"contextOverflow":false,"contextOverfl\\u006fw":true',
		'"httpStatus":403,"httpStatus":429,"contextOverflow":true',
		'"httpStatus":400,"providerLimit":true', '"httpStatus":413,"providerLimit":true'] {
		expect_invalid_model_response(worker, prefix + fields + '}}')
	}
}

fn test_provider_limit_is_an_exact_pre_stream_http_failure() {
	worker := retry_worker()
	prefix := '{"protocol":1,"name":"ext.model-local","failure":{'
	for fields in ['"providerLimit":true', '"providerLimit":true,"interrupted":true',
		'"httpStatus":403,"providerLimit":true', '"httpStatus":503,"providerLimit":false',
		'"httpStatus":503,"providerLimit":1', '"httpStatus":503,"providerLimit":"true"',
		'"httpStatus":503,"providerLimit":null', '"httpStatus":503.0,"providerLimit":true',
		'"httpStatus":503,"providerLimit":true,"message":"private"',
		'"httpStatus":503,"providerLimit":true,"providerL\\u0069mit":false',
		'"httpStatus":401,"httpStatus":503,"providerLimit":true',
		'"httpStatus":429,"providerLimit":true,"interrupted":false'] {
		expect_invalid_model_response(worker, prefix + fields + '}}')
	}
	frame := prefix + '"providerLimit":true,"httpStatus":429}}'
	if _ := worker.finish_response(frame, ModelStream{count: 1, model: 'local', text: 'Draft'}) {
		assert false
	} else {
		assert err !is ModelFailure && err.msg() == invalid_response
	}
	expect_invalid_model_response(Manifest{...worker, kind: 'connector'}, frame)
}

fn test_only_a_transient_model_status_can_deliver_a_bounded_delay() ! {
	worker := retry_worker()
	prefix := '{"protocol":1,"name":"ext.model-local","failure":{'
	for status in 400 .. 600 {
		frame := prefix + '"httpStatus":' + status.str() + ',"retryAfterMs":60000}}'
		if !contracts.retry_http(status, false) {
			expect_invalid_model_response(worker, frame)
			continue
		}
		if _ := worker.response(frame) {
			assert false
		} else {
			assert err is ModelFailure
			if err is ModelFailure {
				assert err.http_status == status && err.retry_after_ms == 60000
				assert !err.interrupted && !err.provider_limit && !err.context_overflow
			}
		}
	}
	for bad in ['0','-1','null','true','"1"','[]','{}','1.5','60001','4294967297','1e99',
		'1200.0','12e2','1,"retryAfterMs":2','1,"retryAfter\\u004ds":2',
		'1,"providerLimit":true','1,"contextOverflow":true','1,"interrupted":true'] {
		expect_invalid_model_response(worker, prefix + '"httpStatus":429,"retryAfterMs":' + bad + '}}')
	}
	expect_invalid_model_response(worker, prefix + '"interrupted":true,"retryAfterMs":1}}')
}

fn test_failed_usage_requires_exact_counters_and_matching_model() ! {
	base := retry_worker()
	mut inputs := base.input.clone()
	inputs['modelId'] = 'string'
	worker := Manifest{...base, input: inputs, model_ids: ['mini', 'other']}
	usage := '{"model":"mini","inputTokens":0,"outputTokens":10000000}'
	frame := '{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":429,"retryAfterMs":2500,"usage":' + usage + '}}'
	if _ := worker.finish_response(frame, ModelStream{expected_model: 'mini'}) {
		assert false
	} else {
		if err is ModelFailure {
			assert err.http_status == 429 && err.retry_after_ms == 2500
			observation := err.usage or { return error('Missing failed usage') }
			assert observation.model == 'mini'
			assert observation.input_tokens == 0 && observation.output_tokens == 10000000
		} else { assert false, err.msg() }
	}
	partial := frame.replace('"httpStatus":429,"retryAfterMs":2500', '"interrupted":true')
	prefix := ModelStream{expected_model: 'mini', count: 1, model: 'mini', text: 'Start'}
	if _ := worker.finish_response(partial, prefix) { assert false } else { assert err is ModelFailure }
	for wrong in [ModelStream{expected_model: 'other'}, ModelStream{expected_model: 'mini', count: 1, model: 'other', text: 'Start'}] {
		if _ := worker.finish_response(partial, wrong) { assert false } else { assert err !is ModelFailure }
	}
	if _ := worker.finish_response(frame, prefix) { assert false } else { assert err !is ModelFailure }
	for bad in ['null', '{}', '[]', usage.replace('mini', 'two words'),
		usage.replace('10000000', '10000001'), usage.replace('10000000','-1'),
		usage.replace('10000000','1e3'), usage.replace('10000000','1.0'),
		usage.replace('10000000','"1"'), usage.replace('10000000','true'),
		usage.replace('"inputTokens":0,', ''), usage.replace(':0,', ':0,"inputTok\\u0065ns":2,'),
		usage.replace(':0,', ':0,"provider":"other",')] {
		expect_invalid_model_response(worker, frame.replace(usage, bad))
	}
	expect_invalid_model_response(worker, frame.replace('"usage":', '"us\\u0061ge":{},"usage":'))
}

fn test_first_text_time_is_bounded_exact_and_allowed_only_once() ! {
	name := 'ext.model-local'
	prefix := '\x1e{"protocol":1,"name":"ext.model-local","model":"m","delta":"a"'
	plain := prefix + '}\n'
	timed := prefix + ',"firstTextMs":'
	for bad in ['-1', '55001', 'false', '"5"', '5.0', '5e0', 'null', '1,"firstTextMs":1',
		'0,"first\\u0054extMs":0', '0,"extra":true'] {
		mut stream := ModelStream{name: name}
		if _ := stream.consume(timed + bad + '}\n', 60 * time.second) { assert false, bad }
		assert stream.count == 0 && stream.provider_ms == -1
	}
	for n in [0, 5, 55000] {
		delta := timed + n.str() + '}\n'
		mut stream := ModelStream{name: name}
		if n > 0 {
			if _ := stream.consume(delta, (n - 1) * time.millisecond) { assert false }
		}
		stream.consume(delta + plain, n * time.millisecond)!
		assert stream.count == 2 && stream.provider_ms == n
		if _ := stream.consume(delta, time.minute) { assert false }
		assert stream.count == 2 && stream.provider_ms == n
		mut legacy := ModelStream{name: name}
		legacy.consume(plain, 0)!
		if _ := legacy.consume(delta, time.minute) { assert false }
		assert legacy.provider_ms == -1 && legacy.count == 1
	}
}
