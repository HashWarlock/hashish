module auth

import crypto.sha256
import crypto.subtle
import encoding.base64
import encoding.html
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import json2
import net.http

const provider_styles = $embed_file('@VMODROOT/hashish/internal/auth/provider_page.css').to_string()
const provider_bridge = $embed_file('@VMODROOT/hashish/internal/auth/provider_page.js').to_string()

fn form_hash(content string) string {
	return "'sha256-" + base64.encode(sha256.sum(content.bytes())) + "'"
}

fn form_response(status http.Status, mime string, body string) http.Response {
	mut header := http.new_header()
	header.add(.cache_control, 'no-store')
	header.add(.content_type, mime + '; charset=utf-8')
	header.add_custom_map({
		'X-Content-Type-Options':       'nosniff'
		'Referrer-Policy':              'no-referrer'
		'Cross-Origin-Resource-Policy': 'same-origin'
		'Content-Security-Policy':      "default-src 'none'; script-src " + form_hash(provider_bridge) + '; style-src ' + form_hash(provider_styles) + "; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
	}) or { return http.new_response(status: .internal_server_error) }
	return http.new_response(status: status, header: header, body: body)
}

fn (page ProviderPage) html() string {
	f := page.state
	return '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">' +
		'<title>Sign in · Vroom</title><style>' + provider_styles + '</style><main><header><span>vroom</span></header><h1>' +
		html.escape(f.config.name) + '</h1><div id="controls" data-key="' + f.key + '"></div></main><script>' + provider_bridge + '</script></html>'
}

fn decode_provider_event(raw string) !ProviderEvent {
	if !utf8.validate_str(raw) || raw.contains('\x00') { return error(no_attempt) }
	value := model.parse_json(raw)!
	if value !is map[string]json2.Any || !model.unique_json_keys(raw, value) {
		return error(no_attempt)
	}
	for field, _ in value.as_map() {
		if field !in ['op', 'turn', 'version', 'item', 'value'] { return error(no_attempt) }
	}
	return json2.decode[ProviderEvent](raw, strict: true)!
}

// Route only after authenticating the connection and selecting the
// page that belongs to this session. Bound the request body at 32 KiB.
// Do not log headers or bodies. No state change is permitted by GET.
pub fn (page ProviderPage) respond(req http.Request) http.Response {
	mut f := page.state
	mut s := f.host.state
	s.gate.lock()
	s.sweep()
	live := f.live(s)
	if !live { f.closed = true }
	s.gate.unlock()
	host := f.config.page.all_after('://')
	keys := req.header.custom_values('X-Vroom-Form')
	key := keys.len == 1 && subtle.constant_time_compare(keys[0].bytes(), f.key.bytes()) == 1
	route := contracts.provider_page_request(live, req.header.values(.host) == [host], req.url == provider_page_path,
		req.method == .get, req.method == .post, req.header.values(.origin) == [f.config.page], key,
		req.header.values(.content_type) == ['application/json'], req.data.len)
	if route == 1 { return form_response(.ok, 'text/html', page.html()) }
	if route != 2 { return form_response(.forbidden, 'text/plain', 'Sign-in unavailable') }
	event := decode_provider_event(req.data) or { return form_response(.bad_request, 'text/plain', 'Invalid action') }
	if event.op == 'leave' {
		page.close()
		return form_response(.ok, 'application/json', '{}')
	}
	frame := page.exchange(event) or { return form_response(.conflict, 'text/plain', 'Sign-in changed') }
	return form_response(.ok, 'application/json', json2.encode(frame))
}
