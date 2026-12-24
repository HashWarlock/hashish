module extensions

import hashish.internal.model { ModelFailure, field, parse_json, sha }
import hashish.internal.schema
import json2
import time

const model_candidate = '{
	"productId":"dispatch","master":"master","agents":{"master":[]},
	"extensions":{"ext.model-test":{"protocol":1,"kind":"tool","digest":"DIGEST",
		"input":{"requestId":"string","prompt":"string","context":"object"},
		"output":{"text":"string","model":"string","inputTokens":"integer","outputTokens":"integer"}}},
	"tools":["ext.model-test"],"skills":{},"toolchains":["v-native","extension-v1"],
	"mcps":[],"productManagement":[],"directives":[]
}'

const result_frame = '{"protocol":1,"name":"ext.model-test","output":{"text":"Ready","model":"local","inputTokens":7,"outputTokens":1}}'

fn declare_reason(frame string, reason string) string {
	return frame.replace('"output":{', '"output":{"stopReason":"' + reason + '",')
}

fn approved_model(candidate string) !Manifest {
	data := parse_json(candidate.replace('DIGEST', sha('reviewed test worker')))!.as_map()
	spec := schema.catalog_schema($embed_file('@VMODROOT/schemas/harness.schema.json').to_string())!
	spec.validate(data, 'test')!
	tools := field(data, 'tools').as_array().map(it.str())
	chains := field(data, 'toolchains').as_array().map(it.str())
	return registry(data, tools, chains)![tools[0]]!
}

fn with_window(candidate string, value string) string {
	return candidate.replace('"protocol":1,', '"protocol":1,"contextWindow":' + value + ',')
}

fn test_context_window_is_optional_and_restricted_to_closed_model_interfaces() ! {
	for source in [model_candidate, declare_reason(model_candidate, 'string')] {
		legacy := approved_model(source)!
		assert legacy.model_interface() && legacy.context_window == 0
		for limit in [1, 8192, 10000000] {
			worker := approved_model(with_window(source, limit.str()))!
			assert worker.context_window == limit
			assert worker.digest == legacy.digest && worker.input == legacy.input
			assert worker.output == legacy.output && worker.retry.len == 0
		}
		for bad in ['null', '"8192"', 'true', '0', '-1', '0.25', '10000001', '4294967297', '[]',
			'{}'] {
			if _ := approved_model(with_window(source, bad)) {
				assert false, bad
			}
		}
	}
	extended := declare_reason(model_candidate, 'string')
	for wrong in [
		extended.replace('"stopReason":"string"', '"stopReason":"boolean"'),
		extended.replace('"stopReason"', '"status"'),
		extended.replace('"output":{', '"output":{"usage":"object",'),
		extended.replace('"outputTokens":"integer"', '"outputTokens":"string"'),
		extended.replace('"input":{', '"input":{"contextWindow":"integer",'),
		extended.replace('"context":"object"', '"context":"string"'),
		extended.replace('ext.model-test', 'ext.model-'),
		extended.replace('extension-v1', 'v-unapproved'),
	] {
		if _ := approved_model(wrong) {
			assert false, wrong
		}
	}
	ordinary := extended.replace('ext.model-test', 'ext.lookup')
	assert !approved_model(ordinary)!.model_interface()
	if _ := approved_model(with_window(ordinary, '8192')) {
		assert false
	}
}

fn reject_output(worker Manifest, frame string, stream ModelStream) {
	if _ := worker.finish_response(frame, stream) {
		assert false, frame
	} else {
		assert err.msg() == invalid_response
	}
}

fn test_model_completion_schema_and_usage_are_bound_to_the_reviewed_manifest() ! {
	legacy := approved_model(model_candidate)!
	extended := approved_model(with_window(declare_reason(model_candidate, 'string'), '6'))!
	stop := declare_reason(result_frame, 'stop')
	length := declare_reason(result_frame, 'length')
	for frame in [result_frame, stop, length] {
		worker := if frame == result_frame { legacy } else { extended }
		// The host returns the exact output, even if input exceeds the reviewed window.
		for valid in [frame, frame.replace(':7,', ':0,'), frame.replace(':7,', ':10000000,'),
			frame.replace(':1}}', ':10000000}}'), frame.replace('Ready', 'Ready: 1.8e2'),
			frame.replace('Ready', 'a\\r\\n\\tb'), frame.replace('Ready', '🚦'.repeat(1024))] {
			output := worker.finish_response(valid, ModelStream{})!
			assert output == field(parse_json(valid)!.as_map(), 'output')
		}
		for value in ['true', 'null', '"1"', '1.0', '1e0', '0.25', '-1', '10000001', '4294967297',
			'18446744073709551615', '[]', '{}'] {
			reject_output(worker, frame.replace(':7,', ':' + value + ','), ModelStream{})
			reject_output(worker, frame.replace(':1}}', ':' + value + '}}'), ModelStream{})
		}
		for malformed in [
			frame.replace('"inputTokens":7', '"inputTokens":1,"inputTokens":7'),
			frame.replace('"outputTokens":1', '"outputTokens":0,"output\\u0054okens":1'),
			frame.replace('"model":"local"', '"unknown":"local"'),
			frame.replace('"output":', '"output":{},"output":'),
			frame.replace('"Ready"', 'false'),
			frame.replace('Ready', '  '),
			frame.replace('Ready', ''),
			frame.replace('Ready', '🚦'.repeat(1024) + '!'),
			frame.replace('Ready', 'x\\u007f'),
			frame.replace('Ready', 'x\\u0000'),
			frame.replace('"output":{', '"output":{"contextWindow":1,'),
			frame[..frame.len - 1],
		] {
			reject_output(worker, malformed, ModelStream{})
		}
	}
	reject_output(extended, result_frame, ModelStream{})
	for frame in [stop, length] { reject_output(legacy, frame, ModelStream{}) }
	for value in ['"toolUse"', '"error"', '"STOP"', '""', 'null', '1', 'true', '{}', '[]'] {
		reject_output(extended, stop.replace('"stop"', value), ModelStream{})
	}
	reject_output(extended, stop.replace('"stopReason":', '"stopReason":"length","stop\\u0052eason":'),
		ModelStream{})
}

fn test_length_requires_a_converged_stream_or_an_explicit_empty_completion() ! {
	worker := approved_model(declare_reason(model_candidate, 'string'))!
	length := declare_reason(result_frame, 'length')
	empty := length.replace('Ready', '').replace(':1}}', ':0}}')
	reply := worker.finish_response(empty, ModelStream{})!
	assert field(reply.as_map(), 'text') == json2.Any('')
	reject_output(worker, empty, ModelStream{ count: 1, model: 'local' })
	reject_output(worker, empty.replace('"length"', '"stop"'), ModelStream{})
	reject_output(worker, empty.replace('"text":""', '"text":null'), ModelStream{})
	reject_output(worker, empty.replace('"text":""', '"text":" "'), ModelStream{})
	reject_output(approved_model(model_candidate)!, result_frame.replace('Ready', '').replace(':1}}', ':0}}'),
		ModelStream{})

	seen := chan string{cap: 2}
	mut stream := ModelStream{
		name:    worker.name
		publish: fn [seen] (_ string, value string) ! { seen <- value }
	}
	delta := '\x1e{"protocol":1,"name":"ext.model-test","model":"local","delta":"Rea"}\n'
	assert stream.consume(delta, 0)! == ''
	assert stream.consume('', time.second)! == '' && seen.len == 1
	prefix := <-seen
	assert prefix == 'Rea'
	assert worker.finish_response(length, stream)! == field(parse_json(length)!.as_map(), 'output')
	for bad in ['', empty, length.replace('local', 'other'), length.replace('Ready', 'Different')] {
		reject_output(worker, bad, stream)
	}
	// A broken stream retains its failure semantics even if a length stop
	// would have been accepted in a complete success frame.
	failure := '{"protocol":1,"name":"ext.model-test","failure":{"interrupted":true}}'
	if _ := worker.finish_response(failure, stream) {
		assert false
	} else {
		if err is ModelFailure {
			assert err.interrupted
		} else {
			assert false
		}
	}
	reject_output(worker, failure.replace('"interrupted":true', '"httpStatus":429'), stream)
	mut partial := ModelStream{ name: worker.name }
	assert partial.consume(delta[..delta.len - 1], 0)! == ''
	reject_output(worker, length, partial)
}
