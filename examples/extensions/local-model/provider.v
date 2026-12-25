module main

import encoding.utf8
import io
import json2
import net
import net.http
import sdk.extension

struct ProviderHead {
mut:
	head       []u8
	ready      bool
	status     int
	expected   int
	error_json bool
}

// net.http delivers the raw HTTP bytes before each decoded body fragment.
// Check the headers before allowing any text to reach the host, even when
// the first event arrives in the same read as the response status.
fn response_headers(head string, streaming bool) !(int, int, bool) {
	lines := head.split('\r\n')
	status := lines[0]
	if status.len < 13 || status[..9] !in ['HTTP/1.1 ', 'HTTP/1.0 '] || status[12] != ` `
		|| status.contains_any('\r\n') || status[9..12].bytes().any(!it.is_digit()) {
		return error('Invalid provider status')
	}
	mut headers := map[string]string{}
	for line in lines[1..] {
		name := line.all_before(':').to_lower()
		if name == '' || !line.contains(':') || name.bytes().any(!it.is_alnum() && it != `-`)
			|| name in headers || line.contains_any('\r\n') {
			return error('Invalid stream headers')
		}
		headers[name] = line.all_after(':').trim(' \t').to_lower()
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
		if !extension.model_limit_candidate(code) || !identity || !utf8_media
			|| media[0] !in ['application/json', 'application/problem+json', 'text/plain'] {
			return extension.model_http_error(code)
		}
		return code, size, media[0] != 'text/plain'
	}
	expected := if streaming { 'text/event-stream' } else { 'application/json' }
	if media[0] != expected || (streaming && !utf8_media) || !identity {
		return error('Unsupported provider headers')
	}
	return code, size, false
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
			s.status, s.expected, s.error_json = response_headers(s.head[..s.head.len - 4].bytestr(), streaming)!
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
			validate_diagnostic(response.body) or { return error('Invalid provider diagnostic') }
		}
		return extension.model_http_response(s.status, response.body)
	}
}

fn validate_diagnostic(body string) ! {
	if !utf8.validate_str(body) { return error('Invalid diagnostic encoding') }
	data := json2.decode[json2.Any](body, strict: true)!
	if member_count(body)! != decoded_members(data, 0)! {
		return error('Ambiguous diagnostic')
	}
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
