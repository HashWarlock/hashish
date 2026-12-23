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
