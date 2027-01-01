module canvas

import crypto.rand
import crypto.subtle
import encoding.utf8
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import io
import json2
import net
import net.http
import sync
import time

const body_limit = 64 * 1024
const json_type = 'application/json'
const content_policy = "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self'; connect-src 'self'; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

// Handler owns session verification and product authorization. Its errors
// are user-facing and must be safe to display to the signed-in user.
pub interface Handler {
	handle(request map[string]json2.Any) !json2.Any
}

// Only the map launcher can install a link endpoint. All link input is
// passed as original bytes so the Chord decoder can check key uniqueness.
pub type LinkHandler = fn (origin string, key string, body string) !string

struct LocalCanvas {
	address string
	secret  string
	handler Handler
	links   ?LinkHandler
	assets  chord.RegisteredScripts
	pair_check ?PairCheck
	pairs   &BrowserPairs = &BrowserPairs{}
	gate    &sync.Mutex = sync.new_mutex()
}

// serve starts a new, process-local browser session. The fragment never
// travels in the HTTP request target. Only the person launching the command
// receives the link, which expires when the listener exits.
pub fn serve(handler Handler) ! {
	serve_with_links(handler, none)!
}

pub fn serve_with_links(handler Handler, links ?LinkHandler) ! {
	serve_managed(handler, links, none)!
}

// Only a local launcher can install these callbacks. They never accept
// control messages from the browser or add a management HTTP route.
pub struct Lifecycle {
pub:
	ready fn (int, string) ! @[required]
	poll fn () !bool @[required]
}

pub fn serve_managed(handler Handler, links ?LinkHandler, control ?Lifecycle) ! {
	serve_browser(handler, links, control, none)!
}

pub fn serve_browser(handler Handler, links ?LinkHandler, control ?Lifecycle, check ?PairCheck) ! {
	secret := rand.bytes(32)!.hex()
	mut listener := net.listen_tcp(.ip, '127.0.0.1:0')!
	defer {
		listener.close() or {}
	}
	address := listener.addr()!.str()
	if !address.starts_with('127.0.0.1:') {
		return error('Could not bind the product map to loopback')
	}
	server := LocalCanvas{
		address: address
		secret:  secret
		handler: handler
		links:   links
		pair_check: check
		assets:  embedded_facets()!
	}
	// Browsers open speculative connections. Bound concurrency so idle
	// preconnections cannot consume an unlimited number of threads.
	connections := chan &net.TcpConn{cap: 8}
	mut workers := []thread{}
	defer {
		connections.close()
		workers.wait()
	}
	for _ in 0 .. 4 {
		workers << spawn server.worker(connections)
	}
	if lifecycle := control {
		listener.set_accept_timeout(75 * time.millisecond)
		lifecycle.ready(address.all_after(':').int(), secret)!
		for lifecycle.poll()! {
			mut conn := listener.accept() or {
				if err.code() == net.err_timed_out.code() { continue }
				return err
			}
			// Keep checking for shutdown even when all workers are busy.
			select {
				connections <- conn {}
				else { conn.close() or {} }
			}
		}
		return
	}
	println('http://' + address + '/#' + secret)
	flush_stdout()
	for {
		connections <- listener.accept()!
	}
}

fn (s LocalCanvas) worker(connections chan &net.TcpConn) {
	for {
		mut conn := <-connections or { break }
		s.exchange(mut conn)
		conn.close() or {}
	}
}

fn (s LocalCanvas) exchange(mut conn net.TcpConn) {
	// One request per connection, with a single absolute deadline for
	// both headers and body. Never return HTTP parser diagnostics.
	conn.set_read_deadline(time.now().add(5 * time.second))
	mut reader := io.new_buffered_reader(reader: &conn)
	defer {
		reader.free()
	}
	reply := s.read_response(mut reader)
	// A blocking send can outlive the timeout if a tab stops reading.
	net.set_blocking(conn.handle, false) or { return }
	conn.set_write_deadline(time.now().add(10 * time.second))
	conn.write(reply.bytes()) or {}
}

fn (s LocalCanvas) read_response(mut reader io.BufferedReader) http.Response {
	// net.http maps unknown methods to GET and parses the URL. Preserve the
	// request line so only a literal method and path can pass the allowlist.
	line := reader.read_line(max_len: 256) or { return rejected(.bad_request, 'Invalid HTTP request') }
	mut replay := io.new_buffered_reader(
		reader: io.multi_reader([
			io.Reader(io.new_string_reader(line + '\r\n')),
			io.Reader(&reader),
		])
	)
	defer { replay.free() }
	request := http.parse_request_with_body_limit(mut replay, body_limit) or {
		if err is http.RequestBodyLimitError {
			return rejected(.request_entity_too_large, 'Request too large')
		}
		return rejected(.bad_request, 'Invalid HTTP request')
	}
	if !line.starts_with(request.method.str() + ' ' + request.url + ' ') {
		return rejected(.bad_request, 'Invalid HTTP request')
	}
	return s.dispatch(request)
}

fn (s LocalCanvas) dispatch(request http.Request) http.Response {
	host_ok := request.header.values(.host) == [s.address]
	route := contracts.pair_route(host_ok, request.method.str(), request.url)
	if route != 0 { return s.pair(request, route) }
	match contracts.canvas_route(host_ok, request.method.str(), request.url) {
		1 {
			return response(.ok, 'text/html; charset=utf-8', $embed_file('@VMODROOT/hashish/internal/canvas/index.html').to_string())
		}
		2 {
			apps := $embed_file('@VMODROOT/hashish/internal/canvas/apps.js').to_string()
			sheets := $embed_file('@VMODROOT/hashish/internal/canvas/sheets.js').to_string()
			slots := $embed_file('@VMODROOT/hashish/internal/canvas/slots.js').to_string()
			loader := $embed_file('@VMODROOT/hashish/internal/canvas/facets.js').to_string()
			mut app := $embed_file('@VMODROOT/hashish/internal/canvas/app.js').to_string()
			if _ := s.pair_check { app = app.replace('/*@pairing*/false', 'true') }
			return response(.ok, 'text/javascript; charset=utf-8',
				apps + '\n' + sheets + '\n' + slots + '\n' + loader.replace('/*@approved*/[]', s.assets.manifest()) + '\n' + app)
		}
		3 {
			app_css := $embed_file('@VMODROOT/hashish/internal/canvas/app.css').to_string()
			terminal_css := $embed_file('@VMODROOT/hashish/internal/canvas/terminal.css').to_string()
			return response(.ok, 'text/css; charset=utf-8', app_css + '\n' + terminal_css)
		}
		4, 10 {
			return s.api(request)
		}
		5 {
			return response(.ok, 'text/javascript; charset=utf-8', $embed_file('@VMODROOT/hashish/internal/canvas/freeform.js').to_string())
		}
		6 {
			session := $embed_file('@VMODROOT/hashish/internal/canvas/session.js').to_string()
			mentions := $embed_file('@VMODROOT/hashish/internal/canvas/mentions.js').to_string()
			files := $embed_file('@VMODROOT/hashish/internal/canvas/files.js').to_string()
			transfers := $embed_file('@VMODROOT/hashish/internal/canvas/transfers.js').to_string()
			prompt := $embed_file('@VMODROOT/hashish/internal/canvas/prompt.js').to_string()
			composer := $embed_file('@VMODROOT/hashish/internal/canvas/composer.js').to_string()
			reviews := $embed_file('@VMODROOT/hashish/internal/canvas/reviews.js').to_string()
			viewport := $embed_file('@VMODROOT/hashish/internal/canvas/viewport.js').to_string()
			reader := $embed_file('@VMODROOT/hashish/internal/canvas/reader.js').to_string()
			terminal := $embed_file('@VMODROOT/hashish/internal/canvas/terminal.js').to_string()
			rooms := $embed_file('@VMODROOT/hashish/internal/canvas/vroom.js').to_string()
			return response(.ok, 'text/javascript; charset=utf-8', session + mentions + files + transfers + prompt + composer + reviews + viewport + reader + '\n' + terminal + '\n' + rooms)
		}
		7 {
			engine := $embed_file('@VMODROOT/hashish/internal/canvas/tiling.js').to_string()
			dashboard := $embed_file('@VMODROOT/hashish/internal/canvas/dashboard.js').to_string()
			return response(.ok, 'text/javascript; charset=utf-8', engine + dashboard)
		}
		8 {
			return response(.ok, 'text/css; charset=utf-8', $embed_file('@VMODROOT/hashish/internal/canvas/dashboard.css').to_string())
		}
		9 {
			tabs := $embed_file('@VMODROOT/hashish/internal/canvas/tabs.js').to_string()
			bands := $embed_file('@VMODROOT/hashish/internal/canvas/tab-groups.js').to_string()
			grouped := $embed_file('@VMODROOT/hashish/internal/canvas/dashboard-tabs.js').to_string()
			hosted := $embed_file('@VMODROOT/hashish/internal/canvas/plugin-panes.js').to_string()
			native := $embed_file('@VMODROOT/hashish/internal/canvas/dashboard-native.js').to_string()
			return response(.ok, 'text/javascript; charset=utf-8', tabs + bands + grouped + hosted + native)
		}
		else {
			if asset := s.assets.fetch(host_ok, request.method.str(), request.url) {
				return response(.ok, 'text/javascript; charset=utf-8', asset)
			}
			return rejected(.not_found, 'Unknown map endpoint')
		}
	}
}

fn (s LocalCanvas) api(request http.Request) http.Response {
	origin_ok := request.header.values(.origin) == ['http://' + s.address]
	secrets := request.header.custom_values('X-Hashish-Map')
	primary := secrets.len == 1 && s.secret != ''
		&& subtle.constant_time_compare(secrets[0].bytes(), s.secret.bytes()) == 1
	tab := request.url == '/api' && secrets.len == 1 && secrets[0].starts_with(tab_prefix)
		&& request.header.custom_values('X-Hashish-Link').len == 0
	secret_ok := (primary || tab) && request.header.custom_values('X-Hashish-Pair').len == 0
	types := request.header.values(.content_type)
	json_body := types.len == 1 && types[0].to_lower() in [json_type, 'application/json; charset=utf-8']
	if !contracts.canvas_authorized(origin_ok, secret_ok, json_body, request.data.len) {
		return rejected(.forbidden, 'Map request denied')
	}
	if !utf8.validate_str(request.data) || request.data.contains('\x00') {
		return rejected(.bad_request, 'Invalid JSON')
	}
	if request.url == '/link' {
		links := s.links or { return rejected(.not_found, 'Unknown map endpoint') }
		keys := request.header.custom_values('X-Hashish-Link')
		if keys.len > 1 || (keys.len == 1 && keys[0].len != 64) || request.data.len > 8192 {
			return rejected(.forbidden, 'Vroom link unavailable')
		}
		key := if keys.len == 1 { keys[0] } else { '' }
		// Use the launcher origin, never a value from a frame.
		mut gate := s.gate
		gate.lock()
		defer { gate.unlock() }
		result := links('http://' + s.address, key, request.data) or {
			return rejected(.forbidden, 'Vroom link unavailable')
		}
		return response(.ok, json_type, result)
	}
	// Serialize session checks and mutations even across multiple tabs.
	mut gate := s.gate
	gate.lock()
	defer {
		gate.unlock()
	}
	if !primary {
		check := s.pair_check or { return rejected(.forbidden, pair_denied) }
		mut pairs := s.pairs
		if !pairs.allow(secrets[0], request.url == '/api', check) { return rejected(.forbidden, pair_denied) }
	}
	value := model.parse_json(request.data) or { return rejected(.bad_request, 'Invalid JSON') }
	if value !is map[string]json2.Any {
		return rejected(.bad_request, 'Expected a JSON object')
	}
	if model.str_field(value, 'tool') == 'vroom.upload'
		&& (model.json_member_count(request.data, true) < 0 || !model.unique_json_keys(request.data, value)) {
		return rejected(.forbidden, 'Invalid upload fields')
	}
	if model.str_field(value, 'tool') in ['preferences.read', 'preferences.save']
		&& (model.json_member_count(request.data, true) < 0 || !model.unique_json_keys(request.data, value)) {
		return rejected(.forbidden, 'Invalid personal preference fields')
	}
	if model.str_field(value, 'tool') == 'page.submit'
		&& (model.json_member_count(request.data, true) < 0 || !model.unique_json_keys(request.data, value)) {
		return rejected(.forbidden, 'Invalid page fields')
	}
	if model.str_field(value, 'tool') == 'map.layout'
		&& (model.json_member_count(request.data, true) < 0 || !model.unique_json_keys(request.data, value)) {
		return rejected(.forbidden, 'Invalid map layout fields')
	}
	if model.str_field(value, 'tool') in ['vroom.generate', 'vroom.write', 'vroom.context']
		&& !model.valid_read_consent(request.data, value, model.field(value, 'args').as_map()) {
		return rejected(.forbidden, 'Ambiguous catalog read consent')
	}
	// The loopback key belongs only in the request header. Check decoded
	// strings (including escaped fragments) before dispatch or telemetry.
	encoded := model.encode(value)
	if !contracts.pair_payload(s.secret != '' && encoded.contains(s.secret),
		contains_browser_key(encoded, pair_prefix), contains_browser_key(encoded, tab_prefix)) {
		return rejected(.forbidden, 'Keep private session keys out of map data')
	}
	result := s.handler.handle(value) or {
		if err is model.LayoutConflict { return rejected(.conflict, err.msg()) }
		return rejected(.forbidden, err.msg())
	}
	// No change to the tool request or the durable record. Only the canvas
	// transcript opts into display blocks for its own full room read.
	project := request.url == '/api' && request.header.custom_values('X-Hashish-Transcript') == ['1']
	return response(.ok, json_type, model.encode(transcript_view(value, result, project)))
}

fn rejected(status http.Status, message string) http.Response {
	return response(status, json_type, json2.encode({
		'error': message
	}))
}

fn response(status http.Status, mime string, body string) http.Response {
	headers := http.new_custom_header_from_map({
		'Content-Type':                 mime
		'Content-Security-Policy':      content_policy
		'Cache-Control':                'no-store'
		'Referrer-Policy':              'no-referrer'
		'X-Content-Type-Options':       'nosniff'
		'X-Frame-Options':              'DENY'
		'Cross-Origin-Resource-Policy': 'same-origin'
		'Connection':                   'close'
	}) or { panic('Invalid static map response headers') }
	return http.new_response(status: status, header: headers, body: body)
}
