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
