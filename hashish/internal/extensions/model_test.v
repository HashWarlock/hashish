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

fn test_reviewed_pressure_policy_is_closed_and_fits_the_model() ! {
	source := with_window(model_candidate, '24000')
	assert approved_model(source)!.compaction.reserve == 0
	valid := '{"reserveTokens":4000,"keepRecentTokens":20000,"backgroundTokens":20000}'
	configured := source.replace('"protocol":1,', '"protocol":1,"compaction":' + valid + ',')
	worker := approved_model(configured)!
	assert worker.compaction == CompactionBudget{4000, 20000, 20000}
	assert !worker.allow_auto_compact
	opted := configured.replace('"protocol":1,', '"protocol":1,"allowAutoCompact":true,')
	assert approved_model(opted)!.allow_auto_compact
	for bad in [opted.replace('true,', 'false,'), opted.replace('true,', '1,'),
		opted.replace('"compaction":' + valid + ',', ''),
		opted.replace('"protocol":1,', '"protocol":1,"retry":{"enabled":false},"maxPolls":1,')] {
		if _ := approved_model(bad) { assert false, bad }
	}
	assert approved_model(configured.replace('Tokens":20000}', 'Tokens":0}'))!.compaction.background == 0
	for invalid in [configured.replace('"contextWindow":24000,', ''),
		configured.replace('24000', '23999'), configured.replace(':4000,', ':0,'),
		configured.replace(':4000,', ':24000,'), configured.replace(':4000,', ':0.5,'),
		configured.replace(':4000,', ':"4000",'), configured.replace('20000,', '0,'),
		configured.replace('20000,', '20001,'), configured.replace('20000}', '20001}'),
		configured.replace('20000}', '-1}'), configured.replace('20000}', '1,"unreviewed":true}'),
		configured.replace(',"backgroundTokens":20000', ''), configured.replace(valid, 'null')] {
		if _ := approved_model(invalid) {
			assert false, invalid
		}
	}
}

fn selectable(candidate string, ids string) string {
	return candidate.replace('"input":{', '"modelIds":' + ids + ',"input":{"modelId":"string",')
}

fn test_model_ids_are_a_closed_case_sensitive_registry() ! {
	legacy := approved_model(model_candidate)!
	assert legacy.model_ids.len == 0 && legacy.allows_model('') && !legacy.allows_model('local')
	mut ids := ['local', 'LOCAL', '0', 'Team/x:Y-a.b_c@3', 'a'.repeat(128)]
	for n in ids.len .. 32 { ids << 'worker-' + n.str() }
	for source in [model_candidate, declare_reason(model_candidate, 'string')] {
		for approved in [ids[..1], ids] {
			worker := approved_model(selectable(source, json2.encode(approved)))!
			assert worker.model_interface() && worker.model_ids == approved
			for id in approved { assert worker.allows_model(id) }
			for id in ['', 'Local', 'local ', 'local/other', 'unlisted'] {
				assert !worker.allows_model(id)
			}
		}
	}
	ids << 'extra'
	for invalid in ['null', 'false', '1', '"local"', '{}', '[]', '[""]', '[true]', '[1]',
		'[null]', '[{}]', '[[]]', '["local","local"]', '["local","loc\\u0061l"]',
		'["bad id"]', '[" bad"]', '["_bad"]', '["/bad"]', '["a?b"]', '["a\\n"]', '["a💬"]',
		json2.encode(['a'.repeat(129)]), json2.encode(ids)] {
		if _ := approved_model(selectable(model_candidate, invalid)) { assert false, invalid }
		if _ := approved_model_ids(parse_json(invalid)!) { assert false, invalid }
	}
	valid := selectable(model_candidate, '["local"]')
	for bad in [
		valid.replace('"modelId":"string",', ''),
		valid.replace('"modelIds":["local"],', ''),
		valid.replace('"modelId":"string"', '"modelId":"integer"'),
		valid.replace('"modelId"', '"model"'),
		valid.replace('"context":"object"', '"context":"object","provider":"string"'),
		valid.replace('ext.model-test', 'ext.lookup'),
		valid.replace('"kind":"tool"', '"kind":"connector"'),
	] {
		if _ := approved_model(bad) { assert false, bad }
	}
}

fn reject_model_input(worker Manifest, args map[string]json2.Any) {
	if _ := worker.invoke(args) { assert false } else { assert err.msg() == 'Invalid model request' }
	if _ := worker.generate(args, ignore_preview, ignore_delta) {
		assert false
	} else {
		assert err.msg() == 'Invalid model request'
	}
}

fn with_thinking(candidate string, levels string) string {
	return candidate.replace('"input":{', '"thinkingLevels":' + levels + ',"input":{"thinkingLevel":"string",')
}

fn test_thinking_registry_is_complete_ordered_and_bound_to_each_model() ! {
	choices := selectable(model_candidate, '["small","large"]')
	all := ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max']
	levels := '{"large":' + json2.encode(all) + ',"small":["off"]}'
	declared := with_thinking(choices, levels)
	worker := approved_model(declared)!
	assert worker.model_interface()
	assert worker.thinking_levels['small']! == ['off']
	assert worker.thinking_levels['large']! == all
	assert worker.allows_thinking('small', 'off')
	assert !worker.allows_thinking('small', 'high')
	assert !worker.allows_thinking('missing', 'off')
	assert !worker.allows_thinking('large', '')
	for level in all { assert worker.allows_thinking('large', level) }
	for bad in ['null', 'true', '[]', '{}', '{"small":["off"]}', '{"small":["off"],"other":["high"]}',
		'{"small":["off"],"large":["high"],"third":["low"]}'] {
		if _ := approved_model(with_thinking(choices, bad)) { assert false, bad }
	}
	for bad in ['null', '1', '"off"', '[]', '{}', '[null]', '[1]', '[""]', '["HIGH"]',
		'["other"]', '["off","off"]', '["high","low"]', '["medium","max","xhigh"]'] {
		if _ := approved_model(declared.replace('["off"]', bad)) { assert false, bad }
	}
	for bad in [with_thinking(model_candidate, levels), declared.replace('"thinkingLevel":"string",', ''),
		declared.replace('"thinkingLevel":"string"', '"thinkingLevel":"integer"'),
		declared.replace('"thinkingLevel"', '"runThinkingLevel"'),
		choices.replace('"input":{', '"input":{"thinkingLevel":"string",')] {
		if _ := approved_model(bad) { assert false, bad }
	}
}

fn test_worker_receives_only_the_reviewed_effective_thinking_level() ! {
	choices := selectable(model_candidate, '["small","large"]')
	worker := approved_model(with_thinking(choices, '{"small":["off"],"large":["off","high"]}'))!
	before := approved_model(choices)!
	base := '{"requestId":"id","prompt":"Question","context":{},"modelId":"large"}'
	prefix := base[..base.len - 1] + ',"thinkingLevel":'
	valid := prefix + '"high"}'
	assert worker.input_model(parse_json(valid)!.as_map())! == 'large'
	assert worker.input_model(parse_json(valid.replace('high', 'off').replace('large', 'small'))!.as_map())! == 'small'
	assert before.input_model(parse_json(base)!.as_map())! == 'large'
	reject_model_input(before, parse_json(valid)!.as_map())
	for invalid in [base, valid.replace('large', 'small'), valid.replace('"modelId":"large",', ''),
		valid.replace('thinkingLevel', 'runThinkingLevel'), prefix + '"high","runThinkingLevel":"off"}'] {
		reject_model_input(worker, parse_json(invalid)!.as_map())
	}
	for bad in ['""', '"High"', '"low"', '"high "', 'true', 'null', '1', '{}', '[]'] {
		reject_model_input(worker, parse_json(prefix + bad + '}')!.as_map())
	}
}

fn test_model_argument_checks_precede_direct_or_generation_launch() ! {
	legacy := approved_model(model_candidate)!
	worker := approved_model(selectable(model_candidate, '["local"]'))!
	base := '{"requestId":"sample","prompt":"Ready?","context":{}}'
	prefix := base[..base.len - 1] + ',"modelId":'
	assert legacy.input_model(parse_json(base)!.as_map())! == ''
	reject_model_input(worker, parse_json(base)!.as_map())
	for value in ['""', '"Local"', '"missing"', 'null', 'false', '1', '[]', '{}'] {
		args := parse_json(prefix + value + '}')!.as_map()
		reject_model_input(worker, args)
		reject_model_input(legacy, args)
	}
	approved := prefix + '"local"}'
	assert worker.input_model(parse_json(approved)!.as_map())! == 'local'
	reject_model_input(legacy, parse_json(approved)!.as_map())
	for invalid in [
		approved.replace('"context":{},', ''),
		approved.replace('"prompt":"Ready?"', '"prompt":[]'),
		approved.replace('"requestId":"sample"', '"requestId":true'),
		approved.replace('"context":{}', '"context":{},"provider":"elsewhere"'),
	] {
		reject_model_input(worker, parse_json(invalid)!.as_map())
	}
}

fn test_selected_model_is_checked_before_delta_callbacks_and_final_acceptance() ! {
	worker := approved_model(selectable(model_candidate, '["local","other"]'))!
	events := chan string{cap: 8}
	mut stream := ModelStream{
		name: worker.name
		expected_model: 'local'
		publish: fn [events] (name string, text string) ! { events <- name + '/' + text }
		first_delta: fn [events] () { events <- 'first' }
	}
	delta := '\x1e{"protocol":1,"name":"ext.model-test","model":"local","delta":"Rea"}\n'
	for name in ['other', 'Local', 'unlisted'] {
		if _ := stream.consume(delta.replace('local', name), time.second) { assert false }
		assert events.len == 0 && stream.count == 0 && stream.text == ''
		reject_output(worker, result_frame.replace('local', name), stream)
	}
	reject_output(worker, result_frame, ModelStream{})
	reject_output(worker, result_frame, ModelStream{expected_model: 'other'})
	assert worker.finish_response(result_frame, stream)! == field(parse_json(result_frame)!.as_map(), 'output')
	assert stream.consume(delta, 0)! == ''
	assert stream.consume('', time.second)! == ''
	assert events.len == 2
	first := <-events
	preview := <-events
	assert first == 'first' && preview == 'local/Rea'
	if _ := stream.consume(delta.replace('local', 'other'), 2 * time.second) { assert false }
	assert events.len == 0 && stream.text == 'Rea'
	reject_output(worker, result_frame.replace('local', 'other'), stream)
	assert worker.finish_response(result_frame, stream)! == field(parse_json(result_frame)!.as_map(), 'output')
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

fn test_original_generation_limit_requires_reviewed_finish_metadata() ! {
	with_reason := declare_reason(model_candidate, 'string')
	assert approved_model(with_reason)!.max_output_tokens == 0
	for raw in ['1', '256', '10000000'] {
		property := '"maxOutputTokens":' + raw + ','
		for source in [with_reason, selectable(with_reason, '["local"]')] {
			worker := approved_model(source.replace('"protocol":1,', '"protocol":1,' + property))!
			assert worker.max_output_tokens == raw.int() && worker.model_interface()
			assert worker.context_window == 0
			for key in ['maxOutputTokens', 'recoverableLength', 'contextOverflow'] {
				forged := result_frame.replace('"text":', '"stopReason":"length","' + key + '":true,"text":')
				if _ := worker.response(forged) { assert false, key }
			}
		}
		for invalid in [model_candidate, with_reason.replace('ext.model-test', 'ext.plain')] {
			if _ := approved_model(invalid.replace('"protocol":1,', '"protocol":1,' + property)) {
				assert false, invalid
			}
		}
	}
	for bad in ['null','false','0','-1','1.5','"256"','10000001','4294967297','9223372036854775808'] {
		if _ := approved_model(with_reason.replace('"protocol":1,', '"protocol":1,"maxOutputTokens":' + bad + ',')) {
			assert false, bad
		}
	}
}

fn test_private_job_api_requires_reviewed_polls_and_named_models() ! {
	base := model_candidate.replace('"protocol":1,', '"protocol":1,"retry":{"enabled":false,"maxRetries":0,"baseDelayMs":2000,"maxAgentDelayMs":60000},"maxPolls":2,"deferredApi":"faux",')
	source := selectable(base, '["local"]')
	assert approved_model(source)!.deferred_api == 'faux'
	assert approved_model(source.replace('"deferredApi":"faux",', ''))!.deferred_api == ''
	for invalid in [base, source.replace('"maxPolls":2,', ''), source.replace('"retry":{"enabled":false,"maxRetries":0,"baseDelayMs":2000,"maxAgentDelayMs":60000},', ''),
		source.replace('"faux"', '42'), source.replace('"faux"', 'null'), source.replace('faux', ''),
		source.replace('faux', 'space here'), source.replace('faux', '../other')] {
		if _ := approved_model(invalid) { assert false, invalid }
	}
}

fn test_reviewed_compaction_profiles_are_exhaustively_checked() ! {
	source := selectable(with_window(model_candidate, '1000'), '["chat","Team/Chat"]')
	policy := '{"reserveTokens":100,"keepRecentTokens":250,"backgroundTokens":35,
		"modelOverrides":{"chat":{"reserveTokens":250,"enabled":true}},
		"profiles":{"small":{"reserveTokens":500,"backgroundTokens":0,
			"modelOverrides":{"Team/Chat":{"reserveTokens":125}}},
			"manual":{"enabled":false,"modelOverrides":{"Team/Chat":{"enabled":true}}}}}'
	configured := source.replace('"protocol":1,', '"protocol":1,"compaction":' + policy + ',')
	worker := approved_model(configured)!
	assert worker.budget('', 'chat')!.reserve == 250
	assert worker.budget('', 'Team/Chat')!.reserve == 100
	assert worker.budget('small', 'chat')!.reserve == 250
	assert worker.budget('small', 'chat')!.background == 0
	assert worker.budget('small', 'Team/Chat')!.reserve == 125
	assert worker.budget('small', 'Team/Chat')!.keep == 250
	assert !worker.budget('manual', 'chat')!.enabled
	assert worker.budget('manual', 'Team/Chat')!.enabled
	if _ := worker.budget('missing', 'chat') { assert false }
	if _ := worker.budget('small', 'team/chat') { assert false }
	for invalid in [configured.replace('125}', '751}'), configured.replace('500,', '1.5,'),
		configured.replace('125}', '-1}'), configured.replace('500,', '0,'),
		configured.replace('500,', '"" ,'), configured.replace('125}', 'true}'),
		configured.replace('"Team/Chat":{', '"other":{'), configured.replace('"small":', '"Small":'),
		configured.replace('"enabled":false', '"enabled":null'), configured.replace('"enabled":true', '"unknown":true'),
		configured.replace('"reserveTokens":125', '"profiles":{"x":{"reserveTokens":125}}'),
		configured.replace('"reserveTokens":125', '"modelOverrides":{}'),
		configured.replace('500,', '900,').replace('"Team/Chat":{"reserveTokens":125}', '"chat":{"reserveTokens":125}')] {
		if _ := approved_model(invalid) { assert false, invalid }
	}
}
