module canvas

import hashish.internal.model { parse_json, str_field }
import io
import json2
import net.http

const test_address = '127.0.0.1:12345'
const test_key = 'session-test-key'
const post_headers = 'POST /api HTTP/1.1\r\nHost: ' + test_address + '\r\nOrigin: http://' + test_address + '\r\nContent-Type: application/json\r\nX-Hashish-Map: ' + test_key + '\r\n'

struct Echo {}

fn (_ Echo) handle(request map[string]json2.Any) !json2.Any {
	if 'deny' in request {
		return error('Session expired')
	}
	return request
}

fn send(raw string) http.Response {
	server := LocalCanvas{ address: test_address, secret: test_key, handler: Echo{}, assets: embedded_facets() or { panic(err) } }
	mut reader := io.new_buffered_reader(reader: io.new_string_reader(raw))
	defer {
		reader.free()
	}
	reply := server.read_response(mut reader)
	assert reply.header.values(.cache_control) == ['no-store']
	assert reply.header.custom_values('Referrer-Policy') == ['no-referrer']
	assert reply.header.custom_values('Cross-Origin-Resource-Policy') == ['same-origin']
	assert reply.header.custom_values('X-Content-Type-Options') == ['nosniff']
	assert !reply.header.contains_custom('Access-Control-Allow-Origin')
	return reply
}

fn send_body(headers string, body string) http.Response {
	return send(headers + 'Content-Length: ' + body.len.str() + '\r\n\r\n' + body)
}

fn test_only_embedded_assets_are_served() {
	for path, mime in {
		'/':                    'text/html'
		'/app.js':              'text/javascript'
		'/vroom.js':            'text/javascript'
		'/freeform.js':         'text/javascript'
		'/app.css':             'text/css'
		'/dashboard.js':        'text/javascript'
		'/dashboard.css':       'text/css'
		'/dashboard-native.js': 'text/javascript'
	} {
		reply := send('GET ' + path + ' HTTP/1.1\r\nHost: ' + test_address + '\r\n\r\n')
		assert reply.status_code == 200
		assert reply.header.values(.content_type) == [mime + '; charset=utf-8']
		assert !reply.body.contains(test_key)
		policy := reply.header.get_custom('Content-Security-Policy') or { '' }
		for directive in ["default-src 'none'", "script-src 'self'", "style-src 'self'",
			"connect-src 'self'", "frame-ancestors 'none'"] {
			assert policy.contains(directive)
		}
		assert policy.contains("script-src 'self' 'wasm-unsafe-eval';")
		assert !policy.replace("'wasm-unsafe-eval'", '').contains('unsafe-')
		if path == '/app.css' {
			assert reply.body.contains($embed_file('@VMODROOT/hashish/internal/canvas/terminal.css').to_string())
		}
		if path == '/vroom.js' {
			assert reply.body.contains($embed_file('@VMODROOT/hashish/internal/canvas/terminal.js').to_string())
			assert reply.body.contains($embed_file('@VMODROOT/hashish/internal/canvas/mentions.js').to_string())
			assert reply.body.contains($embed_file('@VMODROOT/hashish/internal/canvas/files.js').to_string())
			assert reply.body.contains($embed_file('@VMODROOT/hashish/internal/canvas/transfers.js').to_string())
			assert reply.body.contains($embed_file('@VMODROOT/hashish/internal/canvas/prompt.js').to_string())
			assert reply.body.contains($embed_file('@VMODROOT/hashish/internal/canvas/composer.js').to_string())
			assert reply.body.contains($embed_file('@VMODROOT/hashish/internal/canvas/viewport.js').to_string())
			assert reply.body.contains($embed_file('@VMODROOT/hashish/internal/canvas/reader.js').to_string())
			assert reply.body.contains('class ReviewDrafts extends Map')
			assert reply.body.contains('class LifecycleFiles')
		}
		if path == '/dashboard-native.js' {
			assert reply.body.contains($embed_file('@VMODROOT/hashish/internal/canvas/plugin-panes.js').to_string())
		}
		if path == '/dashboard.js' {
			assert reply.body.contains('new WebAssembly.Module(bytes)')
			assert reply.body.contains('paneEngine.pane_layout(')
		}
	}
	for path in ['/../server.v', '/plugin-panes.js', '/terminal.js', '/terminal.css', '/mentions.js', '/files.js', '/transfers.js', '/index.html',
		'/api', '/app.js?key=value', '/vroom.js?product=other', '/dashboard.js?user=other',
		'/dashboard.css?theme=paper', '/dashboard-native.js/', '/dashboard.read'] {
		assert send('GET ' + path + ' HTTP/1.1\r\nHost: ' + test_address + '\r\n\r\n').status_code == 404
	}
	for path in ['/dashboard.js', '/dashboard.css', '/dashboard-native.js'] {
		assert send('POST ' + path + ' HTTP/1.1\r\nHost: ' + test_address + '\r\nContent-Length: 0\r\n\r\n').status_code == 404
		assert send('GET ' + path + ' HTTP/1.1\r\nHost: example.com\r\n\r\n').status_code == 404
	}
	assert send('GET / HTTP/1.1\r\nHost: localhost:12345\r\n\r\n').status_code == 404
	assert send('UNKNOWN / HTTP/1.1\r\nHost: ' + test_address + '\r\n\r\n').status_code == 400
	assert send('get / HTTP/1.1\r\nHost: ' + test_address + '\r\n\r\n').status_code == 400
	println('PASS embedded terminal adapter and stylesheet, no direct asset route, script CSP grants WebAssembly only')
}

fn test_only_authenticated_same_origin_json_reaches_the_handler() {
	body := '{"comment":"preview"}'
	reply := send_body(post_headers, body)
	assert reply.status_code == 200
	assert reply.header.values(.content_type) == ['application/json']
	assert reply.body == body
	for headers in [
		post_headers.replace('Host: ' + test_address, 'Host: example.com'),
		post_headers.replace('http://' + test_address, 'https://example.com'),
		post_headers.replace('Origin: http://' + test_address + '\r\n', ''),
		post_headers.replace('application/json', 'text/plain'),
		post_headers.replace(test_key, 'wrong-secret-key'),
		post_headers.replace('X-Hashish-Map: ' + test_key + '\r\n', ''),
		post_headers + 'x-hashish-map: ' + test_key + '\r\n',
		post_headers + 'origin: http://' + test_address + '\r\n',
		post_headers + 'HOST: ' + test_address + '\r\n',
		post_headers + 'Content-Type: application/json\r\n',
		post_headers.replace('/api', '/api?key=' + test_key),
		post_headers.replace('POST', 'OPTIONS'),
		post_headers.replace('POST', 'GET'),
	] {
		denied := send_body(headers, body)
		assert denied.status_code in [403, 404]
		assert denied.body.starts_with('{"error":')
		assert !denied.body.contains('preview')
		assert !denied.body.contains(test_key)
	}
	expired := send_body(post_headers, '{"deny":true}')
	assert expired.status_code == 403
	assert expired.body == '{"error":"Session expired"}'
}

fn test_map_session_key_cannot_be_copied_into_data() {
	for body in ['{"message":"prefix ' + test_key + ' suffix"}',
		r'{"request":{"action":"compact","message":"\u0073ession-test-key"}}',
		'{"' + test_key + '":"value"}'] {
		denied := send_body(post_headers, body)
		assert denied.status_code == 403
		assert !denied.body.contains(test_key)
		assert !denied.body.contains('message')
	}
	assert send_body(post_headers, '{"message":"session planning"}').status_code == 200
}

fn test_layout_rejects_ambiguous_revision_and_coordinate_before_dispatch() {
	start := '{"tool":"map.layout","args":{"action":"move","id":"a","x":0,"y":1,'
	for tail in ['"revision":0,"revision":1', '"revision":0,"revi\\u0073ion":1',
		'"revision":1.00000000000000001', '"revision":1e0', '"revision":0,"x":5'] {
		assert send_body(post_headers, start + tail + '}}').status_code == 403
	}
	assert send_body(post_headers, start + '"revision":0}}').status_code == 200
	assert send_body(post_headers, start.replace('"y":1','"y":1.0') + '"revision":2}}').status_code == 403
}

fn test_upload_rejects_duplicate_keys_and_ambiguous_revisions_before_dispatch() {
	start := '{"tool":"vroom.upload","product":"dispatch","args":{"path":"plan/a.md",'
	for tail in ['"revision":1,"revision":2', '"revision":1.00000000000001', '"revision":1e0',
		'"revision":1,"pa\\u0074h":"plan/b.md"', '"revision":1,"content":"a","content":"b"'] {
		assert send_body(post_headers, start + tail + '}}').status_code == 403
	}
	assert send_body(post_headers, start + '"revision":1,"content":"1.5e3: items"}}').status_code == 200
}

fn test_generation_consent_rejects_ambiguous_json_only_for_read_requests() {
	start := '{"tool":"vroom.generate","product":"dispatch","args":{'
	args := '"allowToolCalls":true,"toolCallLimit":2,"prompt":"Find 1.5e3: items"'
	assert send_body(post_headers, start + args + '}}').status_code == 200
	for fields in [
		args.replace(':2,', ':2.0000000000000001,'),
		args.replace(':2,', ':2e0,'),
		args.replace(':2,', ':2.5,'),
		'"allowToolCalls":false,"allowToolCalls":true',
		r'"tool\u0043allLimit":3,' + args,
		'"files":[{"id":1,"id":2}],' + args,
	] {
		reply := send_body(post_headers, start + fields + '}}')
		assert reply.status_code == 403
		assert !reply.body.contains('Find')
	}
	assert send_body(post_headers, start + '"revision":1.0}}').status_code == 200
	assert send_body(post_headers, start.replace('vroom.generate', 'custom') +
		'"allowToolCalls":true,"score":0.5}}').status_code == 200
}

fn test_automatic_summary_requires_unambiguous_consent_before_dispatch() {
	start := '{"tool":"vroom.generate","product":"dispatch","args":{'
	for args in [
		'"autoCompact":{"share":false,"share":true}',
		'"autoCompact":{"overflowTaskId":"a","overflowTaskId":"b","share":true}',
		r'"autoCompact":{"share":true,"sh\u0061re":false}',
		r'"auto\u0043ompact":null,"autoCompact":{"share":true}',
		'"autoCompact":{"share":true,"hash":"h","hash":"k"}',
		'"prompt":"first","prompt":"second","autoCompact":{"share":true}',
		'"revision":3.0000000000000001,"autoCompact":{"share":true}',
		'"revision":3e0,"autoCompact":{"share":true}',
	] {
		assert send_body(post_headers, start + args + '}}').status_code == 403
	}
	assert send_body(post_headers, start + '"revision":3,"autoCompact":{"share":true}}}').status_code == 200
}

fn test_overflow_review_rejects_duplicate_task_and_rounded_revision() {
	start := '{"tool":"vroom.context","product":"dispatch","args":{'
	assert send_body(post_headers, start + '"overflowTaskId":"a","overflowTaskId":"b"}}').status_code == 403
	assert send_body(post_headers, start + '"overflowTaskId":"a","revision":2e0}}').status_code == 403
	assert send_body(post_headers, start + '"overflowTaskId":"a","revision":2}}').status_code == 200
}

fn test_body_and_framing_limits_and_private_errors() {
	for bad in ['null', '[]', '{"private":', '{"private":"\xff"}', '{}\x00'] {
		reply := send_body(post_headers, bad)
		assert reply.status_code == 400
		assert !reply.body.contains('private')
	}
	assert send_body(post_headers, '{}' + ' '.repeat(65534)).status_code == 200
	assert send(post_headers + 'Content-Length: 65537\r\n\r\n').status_code == 413
	assert send(post_headers + 'Transfer-Encoding: chunked\r\n\r\n10001\r\n').status_code == 413
	assert send(post_headers + 'Content-Length: 4\r\n\r\n{}').status_code == 400
	assert send_body(post_headers + 'Transfer-Encoding: chunked\r\n', '{}').status_code == 400
}

struct TestLinks {
mut:
	calls int
}

fn test_link_transport_uses_identical_origin_secret_and_method_checks() ! {
	mut observed := &TestLinks{}
	links := fn [mut observed] (origin string, key string, text string) !string {
		observed.calls++
		assert origin == 'http://' + test_address
		assert key == '' || key == 'a'.repeat(64)
		if text == '{}' { return '{"ok":true}' }
		return error('private content')
	}
	server := LocalCanvas{address: test_address, secret: test_key, handler: Echo{}, links: links}
	headers := post_headers.replace('/api', '/link')
	token := 'X-Hashish-Link: ' + 'a'.repeat(64) + '\r\n'
	for i, header in [
		headers, headers + token, headers, headers + token + token, headers + 'X-Hashish-Link: short\r\n',
		headers.replace(test_key, 'other'), headers + 'Origin: http://' + test_address + '\r\n',
		headers.replace('Origin: http:', 'Origin: https:'), headers.replace('POST', 'GET'),
		headers.replace('Host: 127', 'Host: 128'), headers.replace('/link', '/link/'),
		headers.replace('application/json', 'text/plain'), headers,
	] {
		body := if i == 2 { '{"secret":1}' } else if i == 12 { ' '.repeat(8193) } else { '{}' }
		raw := header + 'Content-Length: ' + body.len.str() + '\r\n\r\n' + body
		mut reader := io.new_buffered_reader(reader: io.new_string_reader(raw))
		result := server.read_response(mut reader)
		reader.free()
		assert result.status_code == if i < 2 { 200 } else if i in [8, 9, 10] { 404 } else { 403 }
		assert !result.body.contains('private') && !result.body.contains(test_key)
		assert result.header.values(.cache_control) == ['no-store']
	}
	assert observed.calls == 3
	assert send_body(headers, '{}').status_code == 404
}

fn test_personal_preference_tokens_are_unambiguous_before_dispatch() {
	start := '{"tool":"preferences.save","args":{"key":"pi.transcript.detail","version":1,'
	for tail in ['"revision":0,"revision":1,"value":1', '"revision":1e0,"value":3',
		'"revision":1.00000000000000001,"value":1', '"revision":1,"value":3.00000000000000001',
		'"revision":0,"value":4,"va\\u006cue":1', '"revision":0,"version":2,"value":3'] {
		assert send_body(post_headers, start + tail + '}}').status_code == 403
	}
	assert send_body(post_headers, start + '"revision":0,"value":4}}').status_code == 200
}

fn test_facet_path_exactly_matches_the_pinned_browser_manifest() ! {
	assets := embedded_facets()!
	book := parse_json(assets.manifest())!.as_array()
	assert book.len == 2
	rooms := book[1].as_map()
	room_url := str_field(rooms, 'url')
	assert str_field(rooms, 'name') == room_plugin
	assert room_url == '/facets/' + room_plugin + '/' + str_field(rooms, 'digest')[7..] + '.js'
	room := send('GET ' + room_url + ' HTTP/1.1\r\nHost: ' + test_address + '\r\n\r\n')
	assert room.status_code == 200 && room.body.contains("slot.action('rooms')")
	assert room.body.starts_with('chordFacet("vroom.rooms","' + str_field(rooms, 'digest') + '",')
	entry := book[0].as_map()
	url := str_field(entry, 'url')
	digest := str_field(entry, 'digest')
	assert str_field(entry, 'name') == component_plugin
	assert str_field(entry, 'integrity').starts_with('sha256-')
	assert url == '/facets/' + component_plugin + '/' + digest[7..] + '.js'
	app := send('GET /app.js HTTP/1.1\r\nHost: ' + test_address + '\r\n\r\n')
	assert app.body.contains(assets.manifest())
	assert app.body.contains('globalThis.VroomSheets =')
	assert !app.body.contains('/*@approved*/')
	reply := send('GET ' + url + ' HTTP/1.1\r\nHost: ' + test_address + '\r\n\r\n')
	assert reply.status_code == 200
	assert reply.body.starts_with('chordFacet("vroom.components","' + digest + '",')
	assert reply.header.values(.content_type) == ['text/javascript; charset=utf-8']
	assert !reply.body.contains(test_key)
	for path in [room_url.replace(room_plugin, component_plugin), '/rooms.js', '/slots.js', '/facets/', '/components.js', '/facets.js', url + '/', url + '?revision=1',
		url.replace(component_plugin, 'other.web'), url.replace(digest[7..], 'a'.repeat(64)),
		url.replace('vroom.', 'vroom%2E'), url.replace(component_plugin, '..')] {
		assert send('GET ' + path + ' HTTP/1.1\r\nHost: ' + test_address + '\r\n\r\n').status_code == 404
	}
	assert send('GET ' + url + ' HTTP/1.1\r\nHost: example.org\r\n\r\n').status_code == 404
	assert send('POST ' + url + ' HTTP/1.1\r\nHost: ' + test_address + '\r\nContent-Length: 0\r\n\r\n').status_code == 404
}
