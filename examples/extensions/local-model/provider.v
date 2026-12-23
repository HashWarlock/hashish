module main

import io
import net
import sdk.extension

struct ProviderHead {
mut:
	head     []u8
	ready    bool
	expected int
}

// net.http delivers the raw HTTP bytes before each decoded body fragment.
// Check the headers before allowing any text to reach the host, even when
// the first event arrives in the same read as the response status.
fn response_headers(head string, streaming bool) !int {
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
	if 'content-length' in headers {
		length := headers['content-length']
		if length == '' || length.bytes().any(!it.is_digit()) { return error('Invalid response length') }
	}
	// Stop as soon as a complete, well-formed error head is available.
	// Its body, media type, reason phrase and headers never enter the SDK.
	code := status[9..12].int()
	if code != 200 { return extension.model_http_error(code) }
	media := headers['content-type']!.split(';').map(it.trim(' \t'))
	expected := if streaming { 'text/event-stream' } else { 'application/json' }
	if media[0] != expected || (streaming && (media.len > 2
		|| (media.len == 2 && media[1] !in ['charset=utf-8', 'charset="utf-8"'])))
		|| ('content-encoding' in headers && headers['content-encoding'] != 'identity') {
		return error('Unsupported provider headers')
	}
	if 'content-length' !in headers { return -1 }
	length := headers['content-length']
	if length.len > 5 || length.int() > body_limit {
		return error('Invalid stream length')
	}
	return length.int()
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
			s.expected = response_headers(s.head[..s.head.len - 4].bytestr(), streaming)!
			s.ready = true
			return
		}
	}
}

// The HTTP client unwraps errors raised by progress callbacks. Preserve
// their type instead of treating a validation rejection as a disconnection.
fn provider_transport_error(cause IError) IError {
	if cause is io.Eof || cause.code() in [net.err_connect_failed.code(),
		net.err_connect_timed_out.code(), net.err_connection_refused.code(), net.err_timed_out_code]
		|| (cause.code() != 0 && cause.msg().starts_with('net: socket error: '))
		|| cause.msg().starts_with('http.request: response body ended early: received ') {
		return extension.model_interrupted()
	}
	return cause
}
