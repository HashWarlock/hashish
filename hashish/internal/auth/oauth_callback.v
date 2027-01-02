module auth

import io
import net.http

// Read one HTTP/1.1 request on a dedicated callback connection. The
// listener sets an absolute deadline and closes the connection after the
// response. Origin comes from the configured listener (including TLS).
// Ignore Forwarded, never redirect, and don't log this request or errors.
pub fn (r OAuthReturns) callback_http(origin string, mut reader io.BufferedReader) http.Response {
	reply := r.read_callback(origin, mut reader) or { r.callback('', '', '') }
	mut header := http.new_header()
	header.add_custom_map(reply.headers) or {
		return http.new_response(
			status: .internal_server_error
		)
	}
	header.add(.connection, 'close')
	return http.new_response(
		status: if reply.status == 200 { .ok } else { .bad_request }
		header: header
		body:   reply.body
	)
}

fn (r OAuthReturns) read_callback(origin string, mut reader io.BufferedReader) !OAuthCallback {
	local, tls := caught_origin(origin)
	if !local && !tls { return error(return_unavailable) }
	// The HTTP parser normalizes some request targets and methods. Require
	// the original line to match, even if the parsed request looks valid.
	line := reader.read_line(max_len: 8300)!
	mut replay := io.new_buffered_reader(
		reader: io.multi_reader([
			io.Reader(io.new_string_reader(line + '\r\n')),
			io.Reader(&reader),
		])
	)
	defer { replay.free() }
	request := http.parse_request_head(mut replay)!
	method := request.method.str()
	valid := line == method + ' ' + request.url + ' HTTP/1.1'
		&& request.header.values(.host) == [origin.all_after('://')]
		&& !request.header.contains(.transfer_encoding)
		&& (!request.header.contains(.content_length) || request.header.values(.content_length) == ['0'])
	return r.callback(method, origin, if valid { request.url } else { '' })
}
