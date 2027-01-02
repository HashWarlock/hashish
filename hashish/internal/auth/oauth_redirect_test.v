module auth

import hashish.internal.model
import io
import net.http

fn callback_request(returns OAuthReturns, origin string, raw string) http.Response {
	mut input := io.new_buffered_reader(reader: io.new_string_reader(raw))
	defer { input.free() }
	return returns.callback_http(origin, mut input)
}

fn test_literal_callback_endpoint_method_and_host_are_required() ! {
	returns := oauth_returns()
	defer { returns.close() }
	origin := 'http://localhost:3456'
	flow := chan int{}
	choice := returns.catch_redirect(origin, 'loopback', '', 'synthetic', flow, chan int{})!
	redirect := choice.caught or { return error('missing') }
	if _ := returns.catch_redirect(origin, 'loopback', '', 'synthetic', flow, chan int{}) {
		assert false
	}
	head := 'GET ' + oauth_callback_path + '?state=synthetic&code=private'
	host := '\r\nHost: localhost:3456\r\n'
	valid := head + ' HTTP/1.1' + host + '\r\n'
	for raw in [
		valid.replace('GET ', 'HEAD '),
		valid.replace('GET ', 'MAGIC '),
		valid.replace('GET ', 'POST '),
		valid.replace('GET /', 'GET //'),
		valid.replace('GET /', 'GET /x/../'),
		valid.replace('GET /', 'GET ' + origin + '/'),
		valid.replace('GET /', 'GET /%2e/'),
		valid.replace('?', '/?'),
		valid.replace('state=', 'state=bad&state='),
		valid.replace('state=', '%73tate=synthetic&state='),
		valid.replace('&code', '&error=denied&code'),
		valid.replace('3456', '3457'),
		valid.replace(host, '\r\nX-Forwarded-Host: localhost:3456\r\n'),
		valid.replace(host, host + 'Host: localhost:3456\r\n'),
		valid.replace(host, host + 'Content-Length: 10\r\n'),
		valid.replace(host, host + 'Transfer-Encoding: chunked\r\n'),
		valid.replace('private', 'x'.repeat(8193)),
	] {
		answer := callback_request(returns, origin, raw)
		assert answer.status_code == 400, raw[..30]
		assert !answer.body.contains('private') && !answer.body.contains('synthetic')
		assert answer.header.values(.cache_control) == ['no-store']
		if raw.starts_with('HEAD ') {
			assert answer.body == ''
		}
	}
	ok := callback_request(returns, origin, valid)
	assert ok.status_code == 200
	assert ok.header.values(.connection) == ['close']
	assert !ok.body.contains('private') && !ok.body.contains('synthetic')
	assert redirect.address()! == redirect.uri + '?code=private&state=synthetic'
	if _ := redirect.address() {
		assert false
	}
	assert callback_request(returns, origin, valid).status_code == 400
}

fn test_redirect_denial_cancellation_and_static_receipt() ! {
	returns := oauth_returns()
	defer { returns.close() }
	origin := 'https://example.test'
	for bad in ['http://127.0.0.1:80', 'http://127.0.0.1:0', 'http://[::1]:8000', 'http://localhost',
		'https://user@example.test', 'https://example.test:443', 'https://example.test/',
		'https://example.test?state=1', 'https://example.test#bad', 'http://example.test:4567',
		''] {
		choice := returns.catch_redirect(bad, 'any', '', 'state', chan int{}, chan int{})!
		assert choice.caught == none
	}
	for kind in ['flow', 'lifetime', 'close', 'denial'] {
		flow := chan int{}
		end := chan int{}
		choice := returns.catch_redirect(origin, 'any', '', 'one+two', flow, end)!
		got := choice.caught or { return error('not caught') }
		if kind == 'flow' { flow.close() }
		if kind == 'lifetime' { end.close() }
		if kind == 'close' { got.close() }
		target := oauth_callback_path + '?state=one%2Btwo&error=rejected&error_description=Private'
		answer := returns.callback('GET', origin, target)
		assert !answer.body.contains('Private') && !answer.body.contains('rejected')
		if kind == 'denial' {
			assert answer.status == 200
			assert got.address()! == got.uri + '?state=one%2Btwo&error=access_denied'
		} else {
			assert answer.status == 400
		}
		if _ := got.address() {
			assert false
		}
	}
}

fn test_on_device_paste_default_and_alternate_prompts() ! {
	local := sign_in_need('http://localhost:8788', true, true, 'manual_code', 'http://127.0.0.1:1234/return', false, [])!
	assert local.paste && !local.ask && local.help && local.unreachable == ''
	remote := sign_in_need('https://pi.example.test', true, true, 'manual_code', 'http://127.0.0.1:1234/return', false, ['device'])!
	assert remote.unreachable == '127.0.0.1:1234' && remote.ask && remote.help
	assert !sign_in_need('https://pi.example.test', true, true, 'manual_code', '', true, ['device'])!.help
	if _ := sign_in_need('https://pi.example.test', true, true, 'manual_code', 'file:///invalid', false, []) {
		assert false
	}
}

@[heap]
struct TestRadius {
mut:
	mode    string
	version i64 = 1
	calls   int
}

fn (mut probe TestRadius) service() RadiusService {
	return RadiusService{
		gateway:   'https://gateway.test'
		authority: 'https://login.test'
		request:   fn [mut probe] (req OAuthRequest) !OAuthResponse {
			assert req.bearer == ''
			if req.url == 'https://gateway.test/v1/oauth' {
				assert req.form == ''
				if probe.mode == 'unapproved' {
					return oauth_decode_response(0, 0, '{"authorizationEndpoint":"https://login.test.evil.test/oauth"}\n200')!
				}
				return oauth_decode_response(0, 0, '{"authorizationEndpoint":"https://login.test/oauth"}\n200')!
			}
			assert req.url == 'https://gateway.test/v1/oauth/token'
			assert req.form.contains('&code=synthetic%2Bcode&code_verifier=')
			assert req.form.all_after('&code_verifier=').len == 64
			probe.calls++
			if probe.mode == 'midway' { probe.version++ }
			if probe.mode == 'offline' { return error('private network message') }
			return oauth_decode_response(0, 0, '{"access_token":"fixture","refresh_token":"token","expires_in":3600,"scope":"gateway offline_access"}\n200')!
		}
	}
}

fn test_radius_origin_and_exchange_are_gated_and_one_use() ! {
	returns := oauth_returns()
	defer { returns.close() }
	page := 'http://127.0.0.1:15555'
	for mode in ['unapproved', 'stop', 'deny', 'issuer', 'revoked', 'midway', 'offline', 'ok'] {
		mut probe := &TestRadius{ mode: mode }
		host := sign_ins('checkout', model.sha('ann'), fn [probe] (_ string, flow string, method string, item string, target string) i64 {
			if flow == radius_flow && method == 'oauth' && item == 'item' && target == 'https://gateway.test' {
				return probe.version
			}
			return 0
		})!
		defer { host.close() }
		if _ := host.radius(returns, page, 'item', 'http://localhost:8788', 'https://login.test') {
			assert false
		}
		if _ := host.radius(returns, page, 'item', 'https://gateway.test', 'https://user@login.test') {
			assert false
		}
		if _ := host.radius(returns, 'https://page.test', 'item', 'https://gateway.test', 'https://login.test') {
			assert false
		}
		if _ := host.begin_radius(returns, page, 'other', probe.service()) {
			assert false
		}
		flow := host.begin_radius(returns, page, 'item', probe.service()) or {
			assert mode == 'unapproved'
			assert host.state.entries.len == 0
			continue
		}
		assert !flow.str().contains('state=')
		assert flow.url.starts_with('https://login.test/oauth?')
		state := flow.url.all_after('&state=')
		assert state.len == 64
		if mode == 'stop' { host.cancel(flow.attempt) }
		query := if mode == 'deny' {
			'&error=access_denied'
		} else if mode == 'issuer' {
			'&code=fixture&iss=https://other.test'
		} else {
			'&code=synthetic%2Bcode&iss=https://gateway.test'
		}
		answer := returns.callback('GET', page, oauth_callback_path + '?state=' + state + query)
		assert answer.status == if mode == 'stop' { 400 } else { 200 }
		if mode == 'revoked' { probe.version++ }
		if _ := flow.complete() {
			assert mode == 'ok'
			if _ := flow.complete() {
				assert false
			}
			d := SignInDestination{model.sha('ann'), flow.attempt, radius_flow, 'item', 'https://gateway.test', 'thing'}
			claim, raw := host.take(d)!
			obj := model.parse_json(raw.bytestr())!.as_map()
			assert obj['gateway']!.str() == 'https://gateway.test'
			assert obj['scope']!.str() == 'gateway offline_access'
			host.cancel(claim.id)
		} else {
			assert mode != 'ok'
			assert !err.msg().contains('private')
		}
		assert probe.calls == if mode in ['midway', 'offline', 'ok'] { 1 } else { 0 }
		assert host.state.entries.len == 0
	}
}

fn test_radius_rejects_invalid_grants_and_duplicate_fields() ! {
	if _ := oauth_decode_response(0, 0, '{"access_token":"a","access_token":"b"}\n200') {
		assert false
	}
	for bad in [
		'{"access_token":"a","refresh_token":"b","expires_in":60}',
		'{"access_token":"a","refresh_token":"b","expires_in":1.5}',
		'{"access_token":"a","refresh_token":"b","token_type":"Basic","expires_in":3600}',
		'{"access_token":"a","refresh_token":"b","expires_in":3600,"scope":1}',
		'{"access_token":"a","expires_in":3600}',
		'{"access_token":"a b","refresh_token":"b","expires_in":3600}',
	] {
		reply := oauth_decode_response(0, 0, bad + '\n200')!
		if _ := radius_tokens('https://gateway.test', reply) {
			assert false
		}
	}
}
