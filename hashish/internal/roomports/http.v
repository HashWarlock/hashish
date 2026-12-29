module roomports

import encoding.utf8
import hashish.internal.contracts
import net
import net.http
import time

// This mounts on a host's authenticated listener. The response deliberately
// has its own headers and an inert content type, even for HTML dev servers.
pub fn (d Directory) handle(actor string, method string, path string) http.Response {
	headers := http.new_custom_header_from_map({
		'Content-Type':                 'text/plain; charset=utf-8'
		'Content-Security-Policy':      "default-src 'none'; sandbox; frame-ancestors 'none'"
		'X-Content-Type-Options':       'nosniff'
		'Cache-Control':                'no-store'
		'Referrer-Policy':              'no-referrer'
		'Cross-Origin-Resource-Policy': 'same-origin'
		'Connection':                   'close'
	}) or { panic('Invalid static forward headers') }
	body := d.get(actor, method, path, read_preview) or {
		return http.new_response(status: .not_found, header: headers, body: unavailable)
	}
	return http.new_response(status: .ok, header: headers, body: body)
}

fn (d Directory) get(actor string, method string, path string, read fn (int) !string) !string {
	if method != 'GET' { return error(unavailable) }
	for entry in d.snapshot(actor)! {
		if entry.row.route != path || !d.admitted(actor, entry, method == 'GET', true) { continue }
		body := read(entry.row.port) or { return error(unavailable) }
		if d.admitted(actor, entry, method == 'GET', body.len <= 262144 && utf8.validate_str(body)) {
			return body
		}
	}
	return error(unavailable)
}

// Only GET / on the approved loopback service. There is no destination,
// method, forwarded header, credential, redirect or path from the browser.
fn read_preview(port int) !string {
	timer := time.new_stopwatch()
	address := '127.0.0.1:${port}'
	mut socket := net.dial_tcp(address)!
	defer { socket.close() or {} }
	deadline := time.now().add(3 * time.second)
	socket.set_read_deadline(deadline)
	socket.set_write_deadline(deadline)
	request := 'GET / HTTP/1.1\r\nHost: ${address}\r\nAccept: text/plain\r\nConnection: close\r\n\r\n'
	if socket.write_string(request)! != request.len { return error(unavailable) }
	mut data := []u8{cap: 4096}
	mut buf := []u8{len: 4096}
	mut header := 0
	mut size := 0
	for timer.elapsed() < 3 * time.second {
		read := socket.read(mut buf)!
		if read <= 0 { break }
		data << buf[..read]
		if header == 0 {
			raw := data.bytestr()
			index := raw.index('\r\n\r\n') or {
				if data.len > 8192 { break }
				continue
			}
			header = index + 4
			size = length(raw[..index])!
		}
		if !contracts.port_response(header, size, timer.elapsed().milliseconds())
			|| data.len > header + size {
			break
		}
		if data.len == header + size { return data[header..].bytestr() }
	}
	return error(unavailable)
}

fn length(raw string) !int {
	lines := raw.split('\r\n')
	if lines.len == 0 || (!lines[0].starts_with('HTTP/1.1 200 ')
		&& !lines[0].starts_with('HTTP/1.0 200 ')) {
		return error(unavailable)
	}
	mut n := -1
	for line in lines[1..] {
		if !line.contains(':') || line.bytes().any(it < 32 || it == 127) {
			return error(unavailable)
		}
		key := line.all_before(':').to_lower_ascii()
		if key == '' || key.contains(' ') || key in ['transfer-encoding', 'content-encoding', 'location'] {
			return error(unavailable)
		}
		if key != 'content-length' { continue }
		value := line.all_after(':').trim_space()
		if n != -1 || value.len !in 1 .. 7 || !value.bytes().all(it.is_digit()) {
			return error(unavailable)
		}
		n = value.int()
	}
	if n == -1 { return error(unavailable) }
	return n
}
