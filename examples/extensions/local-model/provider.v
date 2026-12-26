module main

import encoding.utf8
import io
import json2
import net
import net.http
import sdk.extension
import time

struct ProviderHead {
	selected string = model
mut:
	head       []u8
	ready      bool
	status     int
	expected   int
	error_json bool
	retry_ms   int
	status_only bool
}

// net.http delivers the raw HTTP bytes before each decoded body fragment.
// Check the headers before allowing any text to reach the host, even when
// the first event arrives in the same read as the response status.
fn response_headers(head string, streaming bool) !(int, int, bool, int, bool) {
	lines := head.split('\r\n')
	status := lines[0]
	if status.len < 13 || status[..9] !in ['HTTP/1.1 ', 'HTTP/1.0 '] || status[12] != ` `
		|| status.contains_any('\r\n') || status[9..12].bytes().any(!it.is_digit()) {
		return error('Invalid provider status')
	}
	mut headers := map[string]string{}
	mut after := ''
	for line in lines[1..] {
		name := line.all_before(':').to_lower()
		if name == '' || !line.contains(':') || name.bytes().any(!it.is_alnum() && it != `-`)
			|| name in headers || line.contains_any('\r\n') {
			return error('Invalid stream headers')
		}
		value := line.all_after(':').trim(' \t')
		if name == 'retry-after' { after = value }
		headers[name] = value.to_lower_ascii()
	}
	if 'transfer-encoding' in headers && ('content-length' in headers
		|| headers['transfer-encoding'] != 'chunked') {
		return error('Ambiguous provider response')
	}
	mut size := -1
	if 'content-length' in headers {
		length := headers['content-length']
		if length == '' || length.len > 5 || length.bytes().any(!it.is_digit())
			|| length.int() > body_limit {
			return error('Invalid response length')
		}
		size = length.int()
	}
	code := status[9..12].int()
	media := (headers['content-type'] or { '' }).split(';').map(it.trim(' \t'))
	identity := 'content-encoding' !in headers || headers['content-encoding'] == 'identity'
	utf8_media := media.len == 1 || (media.len == 2 && media[1] in ['charset=utf-8', 'charset="utf-8"'])
	if code != 200 {
		// Only a candidate status can require its body. Other errors, including
		// redirects, remain on the status-only path and never reach a preview.
		if !extension.model_limit_candidate(code) { return extension.model_http_error(code) }
		wait_ms := extension.model_retry_after(headers['retry-after-ms'] or { '' }, after,
			time.now().unix_milli())
		status_only := !identity || !utf8_media
			|| media[0] !in ['application/json', 'application/problem+json', 'text/plain']
		if status_only && wait_ms == 0 { return extension.model_http_error(code) }
		return code, size, !status_only && media[0] != 'text/plain', wait_ms, status_only
	}
	expected := if streaming { 'text/event-stream' } else { 'application/json' }
	if media[0] != expected || (streaming && !utf8_media) || !identity {
		return error('Unsupported provider headers')
	}
	return code, size, false, 0, false
}

fn (mut s ProviderHead) accept(raw []u8, received u64, streaming bool) ! {
	if received > wire_limit {
		return error('Local stream exceeded its limits')
	}
	if s.ready { return }
	for b in raw {
		if s.head.len >= 16 * 1024 || (b < 32 && b !in [`\t`, `\n`, `\r`]) || b >= 127 {
			return error('Invalid stream header')
		}
		s.head << b
		if s.head.len >= 4 && b == `\n` && s.head[s.head.len - 4..] == '\r\n\r\n'.bytes() {
			s.status, s.expected, s.error_json, s.retry_ms, s.status_only =
				response_headers(s.head[..s.head.len - 4].bytestr(), streaming)!
			s.ready = true
			return
		}
	}
}

// net.http verifies content-length or the final chunk before returning.
// Never classify a partial body or turn a broken HTTP error into a second
// kind of failure that could independently authorize a retry.
fn (s &ProviderHead) exchange(request http.Request) !http.Response {
	response := request.do() or { return s.transport_error(err) }
	s.validate(response)!
	return response
}

fn (s ProviderHead) validate(response http.Response) ! {
	if !s.ready || response.status_code != s.status || response.body.len > body_limit
		|| (s.expected >= 0 && response.body.len != s.expected) {
		return error('Invalid provider response')
	}
	if s.status != 200 {
		// A broken or ambiguous JSON document cannot establish an overflow.
		// Check its structure here, then classify only the original body.
		if s.error_json && response.body != '' {
			data := validate_diagnostic(response.body) or { return error('Invalid provider diagnostic') }
			if data is map[string]json2.Any && 'usage' in data {
				return s.reported_failure(data)
			}
		}
		body := if s.status_only { '' } else { response.body }
		return extension.model_http_response_after(s.status, body, s.retry_ms)
	}
}

// An explicit receipt has a closed shape. Classify only the diagnostic
// so labels and counters cannot trigger or suppress a retry.
fn (s ProviderHead) reported_failure(data map[string]json2.Any) IError {
	invalid := error('Invalid provider usage')
	if data.len != 3 || (data['model'] or { return invalid }) != json2.Any(s.selected) {
		return invalid
	}
	detail := data['error'] or { return invalid }
	message := stream_diagnostic({'error': detail}) or { return invalid }
	usage := (data['usage'] or { return invalid }).as_map()
	if usage.len !in [2, 3] { return invalid }
	input := count(usage['prompt_tokens'] or { return invalid }) or { return invalid }
	output := count(usage['completion_tokens'] or { return invalid }) or { return invalid }
	if usage.len == 3 {
		total := usage['total_tokens'] or { return invalid }
		if json2.encode(total) != (input + output).str() { return invalid }
	}
	cause := extension.model_http_response_after(s.status, message, s.retry_ms)
	return extension.model_failure_usage(cause, s.selected, input, output)
}

fn validate_diagnostic(body string) !json2.Any {
	if !utf8.validate_str(body) { return error('Invalid diagnostic encoding') }
	data := json2.decode[json2.Any](body, strict: true)!
	if member_count(body)! != decoded_members(data, 0)! {
		return error('Ambiguous diagnostic')
	}
	return data
}

// The HTTP client unwraps errors raised by progress callbacks. Preserve
// their type instead of treating a validation rejection as a disconnection.
fn (s ProviderHead) transport_error(cause IError) IError {
	if s.ready && s.status != 200 { return error('Incomplete provider error') }
	if cause is io.Eof || cause.code() in [net.err_connect_failed.code(),
		net.err_connect_timed_out.code(), net.err_connection_refused.code(), net.err_timed_out_code]
		|| (cause.code() != 0 && cause.msg().starts_with('net: socket error: '))
		|| cause.msg().starts_with('http.request: response body ended early: received ') {
		return extension.model_interrupted()
	}
	return cause
}
