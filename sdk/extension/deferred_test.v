module extension

import json2
import sdk.extension.job

const wait_name = 'ext.model-wait'
const wait_id = 'd7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6'
const wait_start = '{"protocol":1,"kind":"tool","name":"ext.model-wait","input":{"requestId":"d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6","prompt":"Review.","context":{"evidence":[{"id":1}]}}}'
const wait_poll = '{"protocol":1,"kind":"tool","name":"ext.model-wait","poll":{"requestId":"d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6"}}'
const wait_cancel = '{"protocol":1,"kind":"tool","name":"ext.model-wait","cancel":{"requestId":"d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6"}}'
const wait_prefix = '{"protocol":1,"name":"ext.model-wait",'

struct WaitInput {
	request_id string               @[json: 'requestId'; required]
	prompt     string               @[required]
	context    map[string]json2.Any @[required]
}

struct WaitOutput {
	text          string
	model         string
	input_tokens  i64    @[json: 'inputTokens']
	output_tokens i64    @[json: 'outputTokens']
	reason        string @[json: 'stopReason'; omitempty]
}

fn wait_begin(input WaitInput) !WaitOutput {
	assert input.request_id == wait_id && input.prompt == 'Review.'
	assert input.context['evidence']!.as_array()[0].as_map()['id']!.int() == 1
	return model_deferred(none)
}

fn wait_resume(id string) !WaitOutput {
	assert id == wait_id
	return WaitOutput{'Done.', 'demo.wait', 3, 1, ''}
}

fn test_start_and_poll_have_distinct_arguments_and_one_result() ! {
	start := respond_deferred[WaitInput, WaitOutput](wait_start, wait_name, wait_begin, wait_resume)!
	assert start == wait_prefix + '"deferred":{}}'
	for control in ['"initialToolCount":1', '"includeSavedTools":true'] {
		frame := wait_start.replace('"evidence":', control + ',"evidence":')
		if _ := respond_deferred[WaitInput, WaitOutput](frame, wait_name, wait_begin, wait_resume) {
			assert false
		}
	}
	poll := respond_deferred[WaitInput, WaitOutput](wait_poll, wait_name, wait_begin, wait_resume)!
	assert poll == wait_prefix + '"output":{"text":"Done.","model":"demo.wait","inputTokens":3,"outputTokens":1}}'
	immediate := fn (_ WaitInput) !WaitOutput { return WaitOutput{'', 'demo.wait', 1, 0, 'length'} }
	assert respond_deferred[WaitInput, WaitOutput](wait_start, wait_name, immediate, wait_resume)! ==
		wait_prefix + '"output":{"text":"","model":"demo.wait","inputTokens":1,"outputTokens":0,"stopReason":"length"}}'
	// Ordinary workers never emit a deferred frame or accept a poll.
	for frame in [wait_start, wait_poll] {
		if _ := respond[WaitInput, WaitOutput](frame, .tool, wait_name, wait_begin) { assert false }
	}
}

fn test_model_poll_delay_preserves_zero_and_validates_inclusive_bounds() ! {
	for delay in [-1, 0, 1, 5000, 600000, 600001] {
		again := fn [delay] (_ string) !WaitOutput { return model_deferred(delay) }
		if delay < 0 || delay > 600000 {
			if _ := respond_deferred[WaitInput, WaitOutput](wait_poll, wait_name, wait_begin, again) {
				assert false, 'Invalid poll delay'
			}
			continue
		}
		reply := respond_deferred[WaitInput, WaitOutput](wait_poll, wait_name, wait_begin, again)!
		assert reply == wait_prefix + '"deferred":{"pollAfterMs":' + delay.str() + '}}'
	}
	plain := fn (_ string) !WaitOutput { return error('untrusted diagnostic') }
	if _ := respond_deferred[WaitInput, WaitOutput](wait_poll, wait_name, wait_begin, plain) { assert false }
	retry := fn (_ string) !WaitOutput { return model_http_error(503) }
	assert respond_deferred[WaitInput, WaitOutput](wait_poll, wait_name, wait_begin, retry)! ==
		wait_prefix + '"failure":{"httpStatus":503}}'
}

struct CancelLog {
mut:
	ids []string
}

fn test_cancel_requires_opt_in_and_successful_callback() ! {
	if _ := respond_deferred[WaitInput, WaitOutput](wait_cancel, wait_name, wait_begin, wait_resume) {
		assert false, 'Cancellation accepted without a handler'
	}
	mut log := &CancelLog{}
	cancel := fn [mut log] (id string) ! { log.ids << id }
	for frame in [wait_start, wait_poll] {
		expected := respond_deferred[WaitInput, WaitOutput](frame, wait_name, wait_begin, wait_resume)!
		assert respond_deferred_with_cancel[WaitInput, WaitOutput](frame, wait_name, wait_begin,
			wait_resume, cancel)! == expected
	}
	assert log.ids.len == 0
	for _ in 0 .. 2 {
		reply := respond_deferred_with_cancel[WaitInput, WaitOutput](wait_cancel, wait_name,
			wait_begin, wait_resume, cancel)!
		assert reply == wait_prefix + '"cancelled":true}'
	}
	assert log.ids == [wait_id, wait_id]
	for cause in [error('private diagnostic'), model_deferred(0), model_interrupted(), model_http_error(503)] {
		failed := fn [cause] (_ string) ! { return cause }
		if _ := respond_deferred_with_cancel[WaitInput, WaitOutput](wait_cancel, wait_name,
			wait_begin, wait_resume, failed) {
			assert false, 'Failed cancellation emitted a reply'
		}
	}
}

fn reject_before_dispatch(body string, name string) {
	begin := fn (_ WaitInput) !WaitOutput { panic('Dispatched invalid start') }
	poll := fn (_ string) !WaitOutput { panic('Dispatched invalid poll') }
	cancel := fn (_ string) ! { panic('Dispatched invalid cancel') }
	if _ := respond_deferred_with_cancel[WaitInput, WaitOutput](body, name, begin, poll, cancel) {
		assert false, 'Unexpected reply for malformed model request'
	}
}

fn test_deferred_checks_name_uuid_protocol_and_framing_before_dispatch() ! {
	cancel := fn (id string) ! { assert id == wait_id }
	for frame in [wait_start, wait_poll, wait_cancel] {
		padding := ' '.repeat(max_bytes - frame.len)
		respond_deferred_with_cancel[WaitInput, WaitOutput](frame + padding, wait_name,
			wait_begin, wait_resume, cancel)!
		for invalid in [
			frame + padding + ' ',
			frame + ' {}',
			frame + '\n',
			frame + '\r',
			frame + '\xff',
			frame.replace(':1,', ':1.0,'),
			frame.replace(':1,', ':1e0,'),
			frame.replace(':1,', ':1.00000000000000001,'),
			frame.replace(':1,', ':2,'),
			frame.replace(':1,', ':"1",'),
			frame.replace('"protocol":', '"protocol":1,"protoc\\u006fl":'),
			frame.replace('"kind":', '"kind":"tool","kind":'),
			frame.replace('"tool"', '"connector"'),
			frame.replace('"name":', '"extra":true,"name":'),
			frame.replace(wait_name, 'ext.model-other'),
			frame.replace('"requestId":', '"requestId":"other","request\\u0049d":'),
			frame.replace('"requestId"', '"other"'),
			frame.replace('"' + wait_id + '"', 'true'),
			frame.replace('"' + wait_id + '"', 'null'),
			frame.replace('"' + wait_id + '"', '{}'),
		] {
			reject_before_dispatch(invalid, wait_name)
		}
		for id in ['', 'id', wait_id.to_upper(), wait_id.replace('-', ''), wait_id.replace('-', '_'),
			wait_id.replace('d7f7', 'd7fg'), wait_id[..35], wait_id + '0', wait_id + '\\n',
			wait_id.replace('d7f7', 'd7/7'), wait_id.replace('d7f7', 'd7\\u00007')] {
			reject_before_dispatch(frame.replace(wait_id, id), wait_name)
		}
		for name in ['ext.tool', 'ext.model-', 'ext.model-Wait', 'ext.model-a/b', 'ext.model-' + 'a'.repeat(43)] {
			reject_before_dispatch(frame.replace(wait_name, name), name)
		}
	}
}

fn test_deferred_rejects_mixed_packets_and_extra_control_data() {
	for control in [wait_poll, wait_cancel] {
		for field in ['"context":{}', '"prompt":"Review."', '"handle":"secret"', '"pollAfterMs":0',
			'"cancelled":true', '"poll":{}', '"cancel":{}', '"command":"unused"', '"path":"unused"'] {
			reject_before_dispatch(control.replace('"requestId":', field + ',"requestId":'), wait_name)
		}
		for packet in ['[]', 'null', '{}', 'true', '0', '"' + wait_id + '"'] {
			reject_before_dispatch(control.replace('{"requestId":"' + wait_id + '"}', packet), wait_name)
		}
	}
	for invalid in [
		'{}',
		'[]',
		wait_poll.replace('"poll":', '"input":{},"poll":'),
		wait_start.replace('"input":', '"poll":{},"input":'),
		wait_poll.replace('"poll":', '"poll":{},"poll":'),
		wait_start.replace('"input":', '"input":{},"input":'),
		wait_poll.replace('"poll":', '"resume":'),
		wait_cancel.replace('"cancel":', '"input":{},"cancel":'),
		wait_cancel.replace('"cancel":', '"poll":{},"cancel":'),
		wait_cancel.replace('"cancel":', '"cancel":{},"can\\u0063el":'),
		wait_cancel.replace('"cancel":', '"cancelled":true,"cancel":'),
		wait_start.replace('"context":', '"endpoint":"x","context":'),
		wait_start.replace('"context":', '"extra":'),
		wait_start.replace('{"evidence":[{"id":1}]}', 'null'),
		wait_start.replace('{"evidence":[{"id":1}]}', '[]'),
		wait_start.replace('"id":1', '"id":0,"\\u0069d":1'),
		wait_start.replace('"Review."', 'false'),
		wait_start.replace('"Review."', 'null'),
		wait_start.replace('Review.', '   '),
		wait_start.replace('Review.', '\\u0000'),
		wait_start.replace('Review.', 'x'.repeat(4097)),
	] {
		reject_before_dispatch(invalid, wait_name)
	}
}

struct MissingContext {
	request_id string @[json: 'requestId'; required]
	prompt     string @[required]
}

struct WrongPromptType {
	request_id string               @[json: 'requestId'; required]
	prompt     bool                 @[required]
	context    map[string]json2.Any @[required]
}

fn test_deferred_rejects_mismatched_typed_start_arguments() {
	short := fn (_ MissingContext) !WaitOutput { panic('Missing context') }
	wrong := fn (_ WrongPromptType) !WaitOutput { panic('Wrong prompt type') }
	if _ := respond_deferred[MissingContext, WaitOutput](wait_start, wait_name, short, wait_resume) {
		assert false
	}
	if _ := respond_deferred[WrongPromptType, WaitOutput](wait_start, wait_name, wrong, wait_resume) {
		assert false
	}
}

struct UnapprovedOutput {
	text          string
	model         string
	input_tokens  i64 @[json: 'inputTokens']
	output_tokens i64 @[json: 'outputTokens']
	handle        string
}

fn test_deferred_rejects_wrong_output_schema_and_invalid_results() {
	start := fn (_ WaitInput) !UnapprovedOutput { return UnapprovedOutput{'Done', 'demo', 1, 1, 'id'} }
	poll := fn (_ string) !UnapprovedOutput { return UnapprovedOutput{'Done', 'demo', 1, 1, 'id'} }
	for frame in [wait_start, wait_poll] {
		if _ := respond_deferred[WaitInput, UnapprovedOutput](frame, wait_name, start, poll) { assert false }
	}
	for result in [
		WaitOutput{'', 'demo', 1, 0, 'stop'},
		WaitOutput{'', 'demo', 1, 2, 'length'},
		WaitOutput{'x'.repeat(4097), 'demo', 1, 1, 'stop'},
		WaitOutput{'Done', '', 1, 2, 'stop'},
		WaitOutput{'Done', '/bad', 1, 2, 'stop'},
		WaitOutput{'Done', 'bad model', 1, 2, 'stop'},
		WaitOutput{'Done', 'demo', -1, 2, 'stop'},
		WaitOutput{'Done', 'demo', 1, 10000001, 'stop'},
		WaitOutput{'Done', 'demo', 1, 2, 'tool_calls'},
	] {
		bad := fn [result] (_ string) !WaitOutput { return result }
		if _ := respond_deferred[WaitInput, WaitOutput](wait_poll, wait_name, wait_begin, bad) {
			assert false, 'Malformed completion emitted'
		}
	}
}

struct WaitSelectedInput {
	request_id string               @[json: 'requestId'; required]
	prompt     string               @[required]
	context    map[string]json2.Any @[required]
	model_id   string               @[json: 'modelId'; required]
}

struct WaitThinkingInput {
	request_id     string               @[json: 'requestId'; required]
	prompt         string               @[required]
	context        map[string]json2.Any @[required]
	model_id       string               @[json: 'modelId'; required]
	thinking_level string               @[json: 'thinkingLevel'; required]
}

fn test_deferred_thinking_is_a_typed_start_only_field() ! {
	selected := wait_start.replace('"prompt":', '"modelId":"demo.wait","prompt":')
	body := selected.replace('"prompt":', '"thinkingLevel":"high","prompt":')
	cancel := fn (id string) ! { assert id == wait_id }
	for level in ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'] {
		start := fn [level] (input WaitThinkingInput) !WaitOutput {
			assert input.model_id == 'demo.wait' && input.thinking_level == level
			return model_deferred(none)
		}
		assert respond_deferred[WaitThinkingInput, WaitOutput](body.replace('high', level),
			wait_name, start, wait_resume)! == wait_prefix + '"deferred":{}}'
	}
	unexpected := fn (_ WaitThinkingInput) !WaitOutput { panic('Unexpected start') }
	short := fn (_ WaitSelectedInput) !WaitOutput { panic('Unexpected four-field start') }
	if _ := respond_deferred[WaitSelectedInput, WaitOutput](body, wait_name, short, wait_resume) { assert false }
	assert respond_deferred[WaitThinkingInput, WaitOutput](wait_poll, wait_name, unexpected, wait_resume)!.contains('"model":"demo.wait"')
	assert respond_deferred_with_cancel[WaitThinkingInput, WaitOutput](wait_cancel, wait_name, unexpected,
		wait_resume, cancel)! == wait_prefix + '"cancelled":true}'
	for invalid in [wait_start, selected, body.replace('"modelId":"demo.wait",', ''),
		body.replace('thinkingLevel', 'runThinkingLevel'),
		body.replace('"high"', '"low","thinking\\u004cevel":"high"'),
		body.replace('"high"', '"low","runThinkingLevel":"high"'),
		wait_poll.replace('"requestId":', '"thinkingLevel":"high","requestId":'),
		wait_cancel.replace('"requestId":', '"thinkingLevel":"high","requestId":')] {
		if _ := respond_deferred_with_cancel[WaitThinkingInput, WaitOutput](invalid, wait_name,
			unexpected, wait_resume, cancel) { assert false }
	}
	for invalid in ['null', 'true', '42', '[]', '{}', '""', '"unknown"', '"High"', '"high "'] {
		if _ := respond_deferred[WaitThinkingInput, WaitOutput](body.replace('"high"', invalid),
			wait_name, unexpected, wait_resume) { assert false, invalid }
	}
}

fn test_deferred_model_selector_is_opt_in_and_applies_only_to_start() ! {
	begin := fn (input WaitSelectedInput) !WaitOutput {
		assert input.request_id == wait_id && input.model_id == 'team/review:v2'
		return model_deferred(none)
	}
	body := wait_start.replace('"prompt":', '"modelId":"team/review:v2","prompt":')
	assert respond_deferred[WaitSelectedInput, WaitOutput](body, wait_name, begin, wait_resume)! ==
		wait_prefix + '"deferred":{}}'
	assert respond_deferred[WaitSelectedInput, WaitOutput](wait_poll, wait_name, begin, wait_resume)!.contains('"model":"demo.wait"')
	reject_before_dispatch(body, wait_name)
	for invalid in [wait_start, body.replace('"modelId"', '"model"'), body.replace('team/review:v2', ''),
		body.replace('team/review:v2', 'space id'), body.replace('team/review:v2', 'x'.repeat(129)),
		body.replace('"team/review:v2"', '5'), wait_poll.replace('"requestId":', '"modelId":"team/review:v2","requestId":')] {
		if _ := respond_deferred[WaitSelectedInput, WaitOutput](invalid, wait_name, begin, wait_resume) {
			assert false, 'Unexpected model selection'
		}
	}
}

fn test_private_job_controls_preserve_raw_conversion_data_and_do_not_mix_modes() ! {
	token := job.Handle{
		id: 'batch-one/row:2'
		model_id: 'demo.wait'
		api: 'faux'
		data: '{"raw":1.5000,"large":9007199254740997,"v":[true,null]}'
		expires_at: 4102444800000
	}
	launch := fn [token] (_ WaitInput) !WaitOutput { return model_deferred_job(token, 0) }
	resume := fn [token] (id string, received job.Handle) !WaitOutput {
		assert id == wait_id
		assert received == token
		return wait_resume(id)!
	}
	cancel := fn [token] (id string, received job.Handle) ! {
		assert id == wait_id
		assert received == token
	}
	raw := respond_deferred_job[WaitInput, WaitOutput](wait_start, wait_name, launch, resume, cancel)!
	expected := json2.encode(token.fields()!)
	assert raw.contains('"handle":' + expected)
	poll := wait_poll.replace('}}', ',"handle":' + expected + '}}')
	ok := respond_deferred_job[WaitInput, WaitOutput](poll, wait_name, launch, resume, cancel)!
	assert ok.contains('"text":"Done."')
	stop := poll.replace('"poll":', '"cancel":')
	assert respond_deferred_job[WaitInput, WaitOutput](stop, wait_name, launch, resume, cancel)!.contains('"cancelled":true')
	for bad in [wait_poll, wait_cancel, poll.replace('"handle":', '"handle":{},"handle":'),
		poll.replace('4102444800000', '4102444800000.0'), poll.replace('4102444800000', '4e12'),
		stop.replace('"requestId":', '"control":'), poll.replace('"id":', '"wrong":')] {
		if _ := respond_deferred_job[WaitInput, WaitOutput](bad, wait_name, launch, resume, cancel) { assert false }
	}
	if _ := respond_deferred_job[WaitInput, WaitOutput](wait_start, wait_name, wait_begin, resume, cancel) { assert false }
	if _ := respond_deferred[WaitInput, WaitOutput](wait_start, wait_name, launch, wait_resume) { assert false }
	if _ := respond_deferred[WaitInput, WaitOutput](poll, wait_name, wait_begin, wait_resume) { assert false }
}

struct CachedWaitInput {
	request_id string @[json: 'requestId'; required]
	prompt string @[required]
	context map[string]json2.Any @[required]
	model_id string @[json: 'modelId'; required]
	options PromptCache @[json: 'promptCache'; required]
}

fn cache_begin(input CachedWaitInput) !WaitOutput {
	assert input.model_id == 'demo.wait'
	assert input.options.retention == 'long' && input.options.warm
	return model_deferred(none)
}

fn test_deferred_cache_options_only_on_typed_start() ! {
	fixed := wait_start.replace('"prompt":', '"modelId":"demo.wait","promptCache":{"retention":"long","warm":true},"prompt":')
	assert respond_deferred[CachedWaitInput,WaitOutput](fixed,wait_name,cache_begin,wait_resume)! == wait_prefix + '"deferred":{}}'
	for bad in [fixed.replace('"long"','"none"'),fixed.replace('"long"','"permanent"'),
		fixed.replace('true','"true"'),fixed.replace('true','true,"seconds":1'),
		fixed.replace('"modelId":"demo.wait",',''), fixed.replace(',"warm":true','')] {
		if _ := respond_deferred[CachedWaitInput,WaitOutput](bad,wait_name,cache_begin,wait_resume) { assert false }
	}
	if _ := respond_deferred[WaitInput,WaitOutput](fixed,wait_name,wait_begin,wait_resume) { assert false }
	assert respond_deferred[CachedWaitInput,WaitOutput](wait_poll,wait_name,cache_begin,wait_resume)! ==
		wait_prefix + '"output":{"text":"Done.","model":"demo.wait","inputTokens":3,"outputTokens":1}}'
}
