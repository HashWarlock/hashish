module mcpclient

import hashish.internal.contracts
import hashish.internal.keystore
import json2
import net.http
import time

// Accept an exact, canonical ASCII destination. No userinfo, query,
// fragments, encoded separators, implicit ports for cleartext or proxies.
fn endpoint(url string, tls bool, loopback bool) bool {
	if (!tls && !loopback) || url.len > 2048 { return false }
	authority, path := url.all_after('://').split_once('/') or { return false }
	if authority.len == 0 || path.len == 0 || path.split('/').any(it == '' || it == '.' || it == '..')
		|| !path.bytes().all(it.is_alnum() || it in [45, 46, 47, 95, 126]) {
		return false
	}
	host := authority.all_before(':')
	if host.len == 0 || host.len > 253 || host != host.to_lower() { return false }
	if authority.contains(':') {
		port := authority.all_after(':')
		if port.len !in 1 .. 6 || !port.bytes().all(it.is_digit()) || port.starts_with('0')
			|| port.int() !in 1 .. 65536 {
			return false
		}
	}
	for label in host.split('.') {
		if label.len !in 1 .. 64 || label.starts_with('-') || label.ends_with('-')
			|| !label.bytes().all(it.is_alnum() || it == 45) {
			return false
		}
	}
	return tls || (host == '127.0.0.1' && authority.contains(':'))
}

fn http_session(value string) bool {
	return value.len in 1 .. 257 && value.bytes().all(it >= 33 && it <= 126 && it != 44)
}

fn media_kind(values []string) int {
	if values.len != 1 { return 0 }
	return match values[0].all_before(';').trim_space().to_lower() {
		'application/json' { 1 }
		'text/event-stream' { 2 }
		else { 0 }
	}
}

// One bounded server-sent message terminated by a blank line. Accept
// comments and multiline data, but never silently consume another event.
fn event_reply(body string) !string {
	text := body.replace('\r\n', '\n')
	if text.contains('\r') || !text.ends_with('\n\n') { return error(refused) }
	mut lines := []string{}
	mut ended := false
	mut event := false
	for row in text.split('\n') {
		if row.starts_with(':') { continue }
		if row == '' {
			if lines.len > 0 { ended = true }
			continue
		}
		if ended { return error(refused) }
		key, value := row.split_once(':') or { return error(refused) }
		part := if value.starts_with(' ') { value[1..] } else { value }
		match key {
			'event' {
				if event || part != 'message' { return error(refused) }
				event = true
			}
			'data' { lines << part }
			'id' {
				if part.contains_u8(0) { return error(refused) }
			}
			else { return error(refused) }
		}
	}
	if !ended { return error(refused) }
	return lines.join('\n')
}

fn (ch &Channel) request(wire string, token string) !http.Request {
	mut headers := http.new_header(key: .content_type, value: 'application/json')
	headers.add(.accept, 'application/json, text/event-stream')
	headers.add(.authorization, 'Bearer ' + token)
	if ch.protocol != '' { headers.add_custom('MCP-Protocol-Version', ch.protocol)! }
	if ch.session != '' { headers.add_custom('Mcp-Session-Id', ch.session)! }
	timeout := ch.peer.timeout_ms
	deadline := time.new_stopwatch()
	return http.Request{
		method:                       .post
		url:                          ch.peer.url
		header:                       headers
		data:                         wire
		validate:                     true
		allow_redirect:               false
		max_retries:                  0
		disable_connection_reuse:     true
		write_timeout:                i64(ch.peer.timeout_ms) * time.millisecond
		read_timeout:                 i64(ch.peer.timeout_ms) * time.millisecond
		on_progress:                  fn [deadline, timeout] (_ &http.Request, _ []u8, received u64) ! {
			if received > 327680 || deadline.elapsed().milliseconds() >= timeout {
				return error(refused)
			}
		}
		stop_receiving_limit:         327681
		stop_copying_limit:           262145
		max_total_decompressed_bytes: 262144
	}
}

fn (ch &Channel) bearer(before bool) !(string, string) {
	if login := ch.login { return login.bearer(before)! }
	if ch.credential != '' { return keystore.load_mcp(ch.credential)! }
	return keystore.load_mcp(ch.claim.binding[7..])!
}

// A replacement credential requires an explicit reconnect. Never
// replay a request on authentication failure or session expiry.
fn (mut ch Channel) post(wire string, tool string, first bool, id string) !string {
	token, generation := ch.bearer(true)!
	request := ch.request(wire, token)!
	if !ch.admitted(tool, token != '', ch.generation == generation, first) { return error(refused) }
	response := request.do() or { return error(refused) }
	current, stamp := ch.bearer(false)!
	if !ch.admitted(tool, current == token, stamp == generation, false) { return error(refused) }
	if response.status_code == 401 {
		if login := ch.login {
			login.challenged(response.header.values(.www_authenticate), token)
			login.unauthorized(stamp) or {}
		}
		return error(refused)
	}
	sessions := response.header.custom_values('Mcp-Session-Id')
	value := if sessions.len == 1 { sessions[0] } else { '' }
	valid := contracts.mcp_session_header(sessions.len, first, http_session(value), value == ch.session)
	media := media_kind(response.header.values(.content_type))
	state := contracts.mcp_http_reply(response.status_code, media, response.body.len, id == '', valid)
	if state == 0 { return error(refused) }
	if first {
		ch.generation = generation
		ch.session = value
	}
	if state == 1 { return '' }
	reply := if state == 3 { event_reply(response.body)! } else { response.body }
	return ch.accept(reply, id, first, token)!
}

fn reflects_private_data(value json2.Any, token string, session string) bool {
	match value {
		string { return value.contains(token) || (session != '' && value.contains(session)) }
		[]json2.Any {
			for item in value {
				if reflects_private_data(item, token, session) { return true }
			}
		}
		map[string]json2.Any {
			for key, item in value {
				if key.contains(token) || (session != '' && key.contains(session))
					|| reflects_private_data(item, token, session) {
					return true
				}
			}
		}
		else {}
	}
	return false
}
