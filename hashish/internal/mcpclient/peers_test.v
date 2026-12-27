module mcpclient

import hashish.internal.contracts
import hashish.internal.model { sha }
import hashish.internal.durable
import json2

fn test_peer_registration_and_account_scope_are_exact() ! {
	who := sha('reviewer')
	server := Peer{ id: 'release', name: 'Release', url: 'https://api.example.org/mcp' }
	key := binding(who, 'billing', server)!
	assert key != binding(sha('other'), 'billing', server)!
	assert key != binding(who, 'other', server)!
	assert key != binding(who, 'billing', Peer{ ...server, id: 'other' })!
	assert key != binding(who, 'billing', Peer{ ...server, url: 'https://api.example.org/other' })!
	for url in ['', 'http://api.example.org/mcp', 'https://a:b@example.org/mcp', 'file:///tmp/peer',
		'https://example.org', 'https://example.org/a/../b', 'https://example.org/mcp?token=test',
		'https://example.org/%2f', 'https://example.org/mcp#anchor', 'https://example.org//mcp',
		'https://example.org:65536/mcp', 'http://127.0.0.1:8080@example.org/mcp',
		'http://127.0.0.1:80.example.org/mcp', 'http://127.0.0.1:080/x', 'http://127.0.0.2:8080/mcp',
		'https://example.org/mcp\r\nTest: x', 'https://example.org/a\\b', 'https://localhost:0/mcp'] {
		if _ := binding(who, 'billing', Peer{ ...server, url: url, allow_loopback: true }) {
			assert false, url
		}
	}
	local := Peer{ ...server, url: 'http://127.0.0.1:8080/mcp' }
	if _ := binding(who, 'billing', local) {
		assert false
	}
	assert binding(who, 'billing', Peer{ ...local, allow_loopback: true })! != key
	worker := Peer{ id: 'status', name: 'Status', worker: 'ext.status', worker_digest: sha('image') }
	assert worker.kind()! == 2
	for bad in [Peer{ ...worker, url: server.url }, Peer{ ...worker, worker_digest: '' },
		Peer{ ...worker, worker: 'ext../x' }, Peer{ ...worker, allow_loopback: true },
		Peer{ ...worker, timeout_ms: 0 }, Peer{ ...worker, timeout_ms: 30001 },
		Peer{ ...server, worker_digest: sha('stale') }] {
		if _ := bad.kind() {
			assert false
		}
	}
	if _ := binding('guest', 'billing', worker) {
		assert false
	}
	if _ := binding(who, 'billing/rooms', worker) {
		assert false
	}
}

fn test_peer_http_session_headers_and_sse() ! {
	base := Peer{ id: 'test', name: 'Test', url: 'https://api.example.org/mcp' }
	mut ch := &Channel{
		peer:  base
		kind:  1
		claim: Claim{ expiry: fn (_ string, _ string, _ string, _ string, _ string) i64 { return 0 } }
	}
	first := ch.request('{}', 'synthetic')!
	assert first.validate && !first.allow_redirect && first.disable_connection_reuse && first.max_retries == 0
	assert first.header.custom_values('MCP-Protocol-Version').len == 0
	assert first.header.custom_values('Mcp-Session-Id').len == 0
	assert first.header.values(.authorization) == ['Bearer synthetic']
	ch.protocol = '2025-06-18'
	ch.session = 'sample-id'
	request := ch.request('{}', 'new')!
	assert request.header.custom_values('MCP-Protocol-Version') == ['2025-06-18']
	assert request.header.custom_values('mcp-session-id') == ['sample-id']
	assert request.header.values(.authorization) == ['Bearer new']
	assert media_kind(['Application/JSON; charset=utf-8']) == 1
	assert media_kind(['text/event-stream']) == 2
	assert media_kind(['text/plain']) == 0
	assert media_kind(['application/json', 'application/json']) == 0
	assert !http_session('') && !http_session('a,b') && !http_session('a\nb')
	assert !http_session('x'.repeat(257)) && http_session('x'.repeat(256))
	assert event_reply(': ping\r\nid: a\r\nevent: message\r\ndata: {\r\ndata: }\r\n\r\n')! == '{\n}'
	for bad in ['data: {}', 'data: {}\n', 'data: {}\n\ndata: {}\n\n', 'event: other\ndata: {}\n\n',
		'id: 1\n\n', 'event: message\nevent: message\ndata: {}\n\n', 'retry: 1\ndata: {}\n\n'] {
		if _ := event_reply(bad) {
			assert false
		}
	}
}

struct Counters {
mut:
	sends   int
	dropped int
}

fn test_transport_release_is_once_even_for_reentrant_close() ! {
	mut log := &Counters{}
	mut box := chan durable.McpCatalog{cap: 1}
	server := durable.McpServer{
		id:       'local'
		name:     'Local'
		exchange: fn [box, mut log] (_ string) !string {
			log.sends++
			catalog := <-box
			catalog.close()
			catalog.close()
			if log.dropped > 0 { return error('Released during exchange') }
			log.sends++
			return '{}'
		}
		release:  fn [mut log] () { log.dropped++ }
	}
	catalog := durable.open_mcp_catalog(sha('owner'), [server], fn (_ string, _ string, _ string) bool {
		return true
	})!
	box <- catalog
	if _ := catalog.refresh() {
		assert false
	}
	catalog.close()
	assert log.sends == 2 && log.dropped == 1
}

fn test_peer_expiry_and_message_bounds() {
	assert contracts.mcp_live_grant(100, 101, 101, true)
	assert contracts.mcp_live_grant(100, 101, 0, false)
	assert !contracts.mcp_live_grant(100, 100, 999, true)
	assert !contracts.mcp_live_grant(100, 101, 100, true)
	assert !contracts.mcp_live_grant(0, 101, 101, true)
	assert contracts.mcp_line_state(49, 50, 262146, 65536, true, true, true) == 2
	assert contracts.mcp_line_state(50, 50, 262146, 65536, true, true, true) == 0
	assert contracts.mcp_line_state(49, 50, 262147, 0, true, true, true) == 0
	assert contracts.mcp_line_state(0, 50, 512, 65537, true, false, true) == 0
	for status in [301, 302, 307, 308, 400, 401, 403, 404, 429, 500, 503] {
		assert contracts.mcp_http_reply(status, 1, 1, false, true) == 0
	}
	assert !contracts.mcp_session_header(1, false, true, false)
	assert !contracts.mcp_session_header(2, true, true, true)
	assert !contracts.mcp_bound_peer(1, true, false, true, false, false)
	assert !contracts.mcp_bound_peer(2, true, true, true, true, true)
}

fn test_revoked_and_expired_peers_never_open_a_transport() ! {
	client := open(sha('owner'), 'billing', [
		Peer{ id: 'client', name: 'Example', url: 'https://unreachable.invalid/mcp' },
		Peer{ id: 'report', name: 'Approved', worker: 'ext.not-installed', worker_digest: sha('none') },
	], fn (_ string, _ string, server string, _ string, _ string) i64 {
		return if server == 'report' { i64(1) } else { i64(0) }
	})!
	defer { client.close() }
	first := client.refresh()!
	assert first.as_map()['tools']!.as_array().len == 0
}

fn peer_line_ok(wire string, cut int) bool {
	mut line := Line{}
	for part in [wire[..cut], wire[cut..]] {
		if part.len == 0 { continue }
		line.feed(part, 0, 0, 100, true) or { return false }
	}
	reply := line.message() or { return false }
	durable.mcp_response(reply, 'review') or { return false }
	return true
}

fn test_pinned_transport_headers_and_all_stdio_splits() ! {
	suite := json2.decode[json2.Any]($embed_file('@VMODROOT/hashish/internal/mcpclient/testdata/pi-mcp-peers.json').to_string(),
		strict: true
	)!.as_map()
	assert suite['revision']!.str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut ch := &Channel{
		peer:  Peer{ url: 'https://example.org/mcp' }
		kind:  1
		claim: Claim{ expiry: fn (_ string, _ string, _ string, _ string, _ string) i64 { return 0 } }
	}
	for name in ['first', 'next'] {
		if name == 'next' {
			ch.protocol = '2025-06-18'
			ch.session = 'sample-id'
		}
		request := ch.request('{}', if name == 'first' { 'synthetic' } else { 'new' })!
		headers := suite[name]!.as_map()
		assert request.header.keys().len == headers.len
		for key, value in headers {
			assert request.header.custom_values(key) == [value.str()]
		}
	}
	for row in suite['media']!.as_array() {
		entry := row.as_map()
		assert media_kind([entry['raw']!.str()]) == entry['kind']!.int()
	}
	for row in suite['lines']!.as_array() {
		entry := row.as_map()
		wire := entry['wire']!.str()
		assert entry['cuts']!.int() == wire.len + 1
		for cut in 0 .. wire.len + 1 {
			assert peer_line_ok(wire, cut) == entry['valid']!.bool()
		}
	}
}

fn test_reflected_credentials_cannot_enter_the_tool_catalog() ! {
	for wire in [r'{"text":"part \u0062earer value"}', r'{"a":[{"session-id":"raw"}]}',
		r'{"id":"session-\u0069d"}'] {
		value := json2.decode[json2.Any](wire, strict: true)!
		assert reflects_private_data(value, 'bearer', 'session-id')
	}
	assert !reflects_private_data(json2.Any('Visible text'), 'bearer', '')
}
