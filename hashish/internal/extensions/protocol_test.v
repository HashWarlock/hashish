module extensions

import hashish.internal.model { field }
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
