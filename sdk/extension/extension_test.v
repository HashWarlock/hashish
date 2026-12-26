module extension

import os

struct Request {
	count i64 @[required]
}

struct Result {
	label string
}

fn repeat_label(request Request) !Result {
	if request.count < 0 || request.count > max_bytes {
		return error('Invalid count')
	}
	return Result{ label: 'x'.repeat(int(request.count)) }
}

const request_body = '{"protocol":1,"kind":"tool","name":"ext.repeat","input":{"count":3}}'

fn run(body string) !string {
	return respond[Request, Result](body, .tool, 'ext.repeat', repeat_label)!
}

fn test_typed_handler_and_wire_budget() ! {
	expected := '{"protocol":1,"name":"ext.repeat","output":{"label":"xxx"}}'
	padding := ' '.repeat(max_bytes - request_body.len)
	assert run(request_body + padding)! == expected
	if _ := run(request_body + padding + ' ') {
		assert false, 'Oversized request accepted'
	}
	count := max_bytes - expected.len + 3
	assert run(request_body.replace('3', count.str()))!.len == max_bytes
	if _ := run(request_body.replace('3', (count + 1).str())) {
		assert false, 'Oversized reply accepted'
	}
}

fn test_reject_invalid_envelopes_and_invalid_input() {
	for invalid in [
		'',
		'{"protocol":1}',
		'[]',
		request_body + '\n{}',
		request_body + ' {}',
		request_body + '\xc3',
		request_body.replace(':1,', ':2,'),
		request_body.replace(':1,', ':"1",'),
		request_body.replace('tool', 'connector'),
		request_body.replace('ext.repeat', 'ext.other'),
		request_body.replace('"input"', '"extra":true,"input"'),
		request_body.replace('{"count":3}', '[]'),
		request_body.replace('"count":3', '"unexpected":3'),
		request_body.replace('"count":3', '"extra":0,"count":3'),
		request_body.replace('3', '"3"'),
		request_body.replace('3', '-1'),
	] {
		if _ := run(invalid) {
			assert false, 'Invalid request accepted'
		}
	}
}

fn read_frame(text string) !string {
	path, mut file := os.create_temp_file('')!
	defer {
		file.close()
		os.rm(path) or {}
	}
	file.write_string(text)!
	file.seek(0, .start)!
	return read_request(file)!
}

fn test_framing_requires_one_line_and_eof() ! {
	for eol in ['\n', '\r\n'] {
		assert read_frame(request_body + eol)! == request_body
	}
	for bad in ['', request_body, request_body + '\n\n', request_body + '\n' + request_body,
		'x'.repeat(max_bytes + 2) + '\n'] {
		if _ := read_frame(bad) {
			assert false, 'Invalid framing accepted'
		}
	}
}

fn test_preview_frame_preserves_text_with_no_embedded_record_breaks() ! {
	line := preview_frame('ext.model-local', 'local:1', '📦\nnext')!
	assert line == '\x1e{"protocol":1,"name":"ext.model-local","model":"local:1","delta":"📦\\nnext"}\n'
	for invalid in ['','\xff','bad\x00data','x'.repeat(4097)] {
		if _ := preview_frame('ext.model-local', 'local', invalid) { assert false }
	}
	if _ := preview_frame('ext.other', 'local', 'text') { assert false }
}

fn unavailable(request Request) !Result {
	if request.count == 0 { return model_interrupted() }
	if request.count == 1 { return error_with_code('Diagnostic text from a provider', 503) }
	if request.count == 2 { return ModelFailure{status: 503, interrupted: true} }
	return model_http_error(int(request.count))
}

fn test_only_typed_model_errors_can_return_a_closed_failure_frame() ! {
	name := 'ext.model-local'
	frame := request_body.replace('ext.repeat', name)
	for status in [400, 401, 408, 429, 500, 503, 599] {
		reply := respond[Request, Result](frame.replace('3', status.str()), .tool, name, unavailable)!
		assert reply == '{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":' + status.str() + '}}'
	}
	interrupted := respond[Request, Result](frame.replace('3', '0'), .tool, name, unavailable)!
	assert interrupted == '{"protocol":1,"name":"ext.model-local","failure":{"interrupted":true}}'
	for invalid in ['1', '2', '-1', '200', '307', '399', '600', '700', '"503"', 'null', 'true', '400.5', '501,"bad":1'] {
		if _ := respond[Request, Result](frame.replace('3', invalid), .tool, name, unavailable) {
			assert false, 'A malformed request or generic handler error returned a reply'
		}
	}
	failing := frame.replace('3', '503')
	for malformed in [failing.replace(':1,', ':2,'), failing.replace('tool', 'connector'), failing + '{}',
		failing.replace('"name":', '"name":"ext.other","name":'),
		failing.replace('"count":', '"count":1,"co\\u0075nt":')] {
		if _ := respond[Request, Result](malformed, .tool, name, unavailable) { assert false }
	}
	for kind in [Kind.connector, Kind.exporter] {
		input := frame.replace('tool', kind.str()).replace('3', '503')
		if _ := respond[Request, Result](input, kind, name, unavailable) { assert false }
	}
	for other in ['ext.repeat', 'ext.model-', 'ext.model-/bad', 'ext.model-A', 'ext.model-' + 'a'.repeat(43)] {
		input := request_body.replace('ext.repeat', other).replace('3', '503')
		if _ := respond[Request, Result](input, .tool, other, unavailable) { assert false }
	}
	assert respond[Request, Result](frame, .tool, name, repeat_label)! == '{"protocol":1,"name":"ext.model-local","output":{"label":"xxx"}}'
}

fn test_only_bounded_provider_limits_can_suppress_http_retries() ! {
	name := 'ext.model-local'
	frame := request_body.replace('ext.repeat', name)
	prefix := '{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":'
	for text in ['quota exceeded', 'OuT Of BuDgEt', '📦 BILLING error', 'request_too_largeK quota exceeded',
		'{"code":13080,"nested":{"code" :\t"1308"}}', 'x'.repeat(max_bytes - 7) + 'billing',
		'{"code":1},'.repeat(5400) + '{"CODE"\r\n : 1308}',
		"reached today's quota limit", 'reached your monthly 📦 allowance'] {
		handler := fn [text] (_ Request) !Result {
			return model_http_response(503, text)
		}
		assert respond[Request, Result](frame, .tool, name, handler)! == prefix + '503,"providerLimit":true}}'
	}
	for text in ['', 'x'.repeat(max_bytes), 'rate_limit_exceeded', 'BİLLİNG', 'reached today',
		'Reached your monthly summary\nlimit the retries', "reached today's summary\u2028allowance",
		'{"providerLimit":true,"retry":false}', '"code":', '"code" : "', '"code":13089',
		'"code"'.repeat(10922)] {
		handler := fn [text] (_ Request) !Result {
			return model_http_response(429, text)
		}
		assert respond[Request, Result](frame, .tool, name, handler)! == prefix + '429}}'
	}
	for code in [400, 401, 403, 404, 408, 413, 501, 529, 599] {
		handler := fn [code] (_ Request) !Result {
			return model_http_response(code, 'Try again for HTTP 503. Billing.')
		}
		assert respond[Request, Result](frame, .tool, name, handler)! == prefix + code.str() + '}}'
	}
	for bad in ['\xff', 'a'.repeat(max_bytes + 1)] {
		handler := fn [bad] (_ Request) !Result {
			return model_http_response(429, bad)
		}
		if _ := respond[Request, Result](frame, .tool, name, handler) {
			assert false, 'Invalid body became a retry signal'
		}
	}
	for failure in [ModelFailure{status: 403, provider_limit: true},
		ModelFailure{status: 400, provider_limit: true},
		ModelFailure{status: 413, provider_limit: true},
		ModelFailure{interrupted: true, provider_limit: true}] {
		if _ := failure_frame(name, failure) { assert false }
	}
}

fn test_context_overflow_requires_a_verified_diagnostic_and_never_discloses_it() ! {
	name := 'ext.model-local'
	frame := request_body.replace('ext.repeat', name)
	prefix := '{"protocol":1,"name":"ext.model-local","failure":{"httpStatus":'
	overflow := '{"protocol":1,"name":"ext.model-local","failure":{"contextOverflow":true,"httpStatus":'
	for code in [400, 413, 429, 500, 502, 503, 504, 520, 524, 525] {
		for text in ['PROMPT TOO LONG. private detail', 'request_too_largeK',
			'{"error":{"code":"context_length_exceeded","message":"private"}}',
			'x'.repeat(max_bytes - 15) + 'too many tokens'] {
			handler := fn [text, code] (_ Request) !Result {
				return model_http_response(code, text)
			}
			reply := respond[Request, Result](frame, .tool, name, handler)!
			assert reply == overflow + code.str() + '}}'
		}
		for text in ['', 'Invalid request', 'Too many requests. Too many tokens',
			'{"contextOverflow":true,"httpStatus":413}', 'rate limit: prompt too long'] {
			handler := fn [text, code] (_ Request) !Result {
				return model_http_response(code, text)
			}
			assert respond[Request, Result](frame, .tool, name, handler)! == prefix + code.str() + '}}'
		}
		for text in ['Prompt too long. Billing error', 'quota exceeded: context_length_exceeded',
			'{"code":"insufficient_quota","message":"Too many tokens"}'] {
			handler := fn [text, code] (_ Request) !Result {
				return model_http_response(code, text)
			}
			suffix := if code in [400, 413] { '}}' } else { ',"providerLimit":true}}' }
			assert respond[Request, Result](frame, .tool, name, handler)! == prefix + code.str() + suffix
		}
		for text in ['\xff prompt too long', 'prompt too long' + 'x'.repeat(max_bytes)] {
			handler := fn [text, code] (_ Request) !Result {
				return model_http_response(code, text)
			}
			if _ := respond[Request, Result](frame, .tool, name, handler) { assert false }
		}
	}
	for code in [401, 403, 404, 408, 422, 501, 529, 599] {
		handler := fn [code] (_ Request) !Result {
			return model_http_response(code, 'prompt too long')
		}
		assert respond[Request, Result](frame, .tool, name, handler)! == prefix + code.str() + '}}'
	}
	for failure in [ModelFailure{status: 403, context_overflow: true},
		ModelFailure{status: 503, context_overflow: true, provider_limit: true},
		ModelFailure{interrupted: true, context_overflow: true}] {
		if _ := failure_frame(name, failure) { assert false }
	}
}

fn test_worker_failure_usage_wraps_one_typed_signal_without_changing_retry_policy() ! {
	cause := model_http_response_after(429, 'Busy', 2750)
	report := model_failure_usage(cause, 'provider/mini:1', 0, 10000000)
	if report is ModelFailure {
		assert report.status == 429 && report.retry_after_ms == 2750
		observation := report.usage or { return error('Missing usage') }
		assert observation.input_tokens == 0 && observation.output_tokens == 10000000
		assert observation.model == 'provider/mini:1'
	} else { assert false }
	for invalid in [model_failure_usage(error('HTTP 503'), 'mini', 1, 2),
		model_failure_usage(report, 'mini', 1, 2),
		model_failure_usage(cause, 'two words', 0, 0),
		model_failure_usage(cause, 'mini', -1, 0),
		model_failure_usage(model_interrupted(), 'mini', 0, 10000001)] {
		assert invalid !is ModelFailure
	}
}

fn test_progress_frame_preserves_exact_first_text_zero_and_rejects_impossible_durations() ! {
	for ms in [i64(0), 1, 55000] {
		frame := progress_frame('ext.model-local', 'local', 'a', ms)!
		assert frame == '\x1e{"protocol":1,"name":"ext.model-local","model":"local","delta":"a","firstTextMs":' + ms.str() + '}\n'
	}
	for ms in [i64(-1), 55001] {
		if _ := progress_frame('ext.model-local', 'local', 'a', ms) { assert false }
	}
}
