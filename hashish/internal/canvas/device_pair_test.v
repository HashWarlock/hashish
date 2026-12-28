module canvas

import hashish.internal.contracts
import hashish.internal.model
import io
import json2
import net.http
import os
import time

const pair_address = '127.0.0.1:12345'
const pair_origin = 'http://' + pair_address
const original_header = 'X-Hashish-Map: original-session\r\n'

struct PairEcho {}

fn (_ PairEcho) handle(request map[string]json2.Any) !json2.Any {
	return request
}

fn pair_identity(action string) !string {
	if action !in ['map.pair.issue', 'map.pair.redeem', 'map.pair.check', 'map.pair.revoke'] {
		return error('unexpected identity check')
	}
	return 'sample.one'
}

fn pair_server() LocalCanvas {
	return LocalCanvas{
		address:    pair_address
		secret:     'original-session'
		pair_check: pair_identity
		handler:    PairEcho{}
	}
}

fn pair_request(s LocalCanvas, route string, header string, body string, origin string) http.Response {
	line := 'POST ${route} HTTP/1.1\r\nHost: ${pair_address}\r\nOrigin: ${origin}\r\n'
	raw := line + header + 'Content-Type: application/json\r\nContent-Length: ${body.len}\r\n\r\n' + body
	mut reader := io.new_buffered_reader(reader: io.new_string_reader(raw))
	defer { reader.free() }
	return s.read_response(mut reader)
}

fn pair_post(s LocalCanvas, route string, auth string) http.Response {
	return pair_request(s, route, auth, '{}', pair_origin)
}

fn pair_field(res http.Response, name string) string {
	assert res.status_code == 200
	assert res.header.values(.cache_control) == ['no-store']
	assert res.header.custom_values('Referrer-Policy') == ['no-referrer']
	assert !res.body.contains('original-session')
	obj := model.parse_json(res.body) or { panic(err) }
	return model.str_field(obj.as_map(), name)
}

fn pair_offer(s LocalCanvas) string {
	url := pair_field(pair_post(s, '/pair/issue', original_header), 'url')
	assert url.starts_with(pair_origin + '/#' + pair_prefix)
	assert url.len == pair_origin.len + 2 + pair_prefix.len + 64
	return 'X-Hashish-Pair: ' + url.all_after('#') + '\r\n'
}

fn pair_child(s LocalCanvas, offer string) string {
	res := pair_post(s, '/pair/redeem', offer)
	key := pair_field(res, 'key')
	assert key.starts_with(tab_prefix) && key.len == tab_prefix.len + 64
	assert !res.body.contains(pair_prefix)
	return 'X-Hashish-Map: ' + key + '\r\n'
}

fn test_pair_authorization_and_secret_handling() {
	s := pair_server()
	unavailable := LocalCanvas{address: pair_address, secret: s.secret, handler: PairEcho{}}
	assert pair_post(unavailable, '/pair/issue', original_header).status_code == 404
	assert pair_post(s, '/pair/issue?x', original_header).status_code == 404
	for header in ['', original_header.repeat(2), original_header + 'X-Hashish-Link: relay\r\n',
		'X-Hashish-Map: wrong\r\n', original_header + 'X-Hashish-Pair: token\r\n'] {
		assert pair_post(s, '/pair/issue', header).status_code == 403
		assert pair_post(s, '/pair/revoke', header).status_code == 403
	}
	for body in ['{"user":"new"}', '{"url":"https://elsewhere.invalid"}', 'null'] {
		assert pair_request(s, '/pair/issue', original_header, body, pair_origin).status_code == 403
	}
	old := pair_offer(s)
	offer := pair_offer(s)
	assert old != offer
	for header in [old, original_header + offer, offer.repeat(2), offer + 'X-Hashish-Link: relay\r\n',
		'X-Hashish-Pair: wrong\r\n'] {
		assert pair_post(s, '/pair/redeem', header).status_code == 403
	}
	assert pair_request(s, '/pair/redeem', offer, '{}', 'https://elsewhere.invalid').status_code == 403
	assert pair_post(s, '/api', original_header + offer).status_code == 403
	assert pair_post(pair_server(), '/pair/redeem', offer).status_code == 403
	child := pair_child(s, offer)
	assert pair_post(s, '/pair/redeem', offer).status_code == 403
	assert pair_post(s, '/api', child).status_code == 200
	assert pair_post(s, '/api', child + child).status_code == 403
	assert pair_post(s, '/api', child + 'X-Hashish-Link: relay\r\n').status_code == 403
	for endpoint in ['/link', '/pair/issue', '/pair/revoke'] {
		assert pair_post(s, endpoint, child).status_code == 403
	}
	assert pair_request(s, '/api', child, '{"note":"vroom-tab.md and vroom-pair.txt"}', pair_origin).status_code == 200
	for header in [original_header, offer, child] {
		secret := header.all_after(': ').trim_space()
		assert !s.pairs.tabs.contains(secret) && s.pairs.pending != secret
		body := '{"note":"vroom-pair.txt vroom-tab.md ${secret}"}'.replace('vroom-', r'vr\u006fom-')
		assert pair_request(s, '/api', child, body, pair_origin).status_code == 403
	}
	pending := pair_offer(s)
	assert pair_post(s, '/pair/revoke', original_header).status_code == 200
	assert pair_post(s, '/pair/redeem', pending).status_code == 403
	assert pair_post(s, '/api', child).status_code == 403
	assert pair_post(s, '/api', original_header).status_code == 200
}

fn test_concurrent_redeem_and_capacity() {
	s := pair_server()
	offer := pair_offer(s)
	mut tasks := []thread http.Response{}
	for _ in 0 .. 8 {
		tasks << spawn pair_post(s, '/pair/redeem', offer)
	}
	results := tasks.wait()
	assert results.filter(it.status_code == 200).len == 1
	assert results.filter(it.status_code == 403).len == 7
	for _ in 1 .. 8 {
		pair_child(s, pair_offer(s))
	}
	assert pair_post(s, '/pair/issue', original_header).status_code == 403
	assert pair_post(s, '/pair/revoke', original_header).status_code == 200
	pair_child(s, pair_offer(s))
}

fn test_pair_fails_closed_after_change_and_on_expiry() ! {
	other := fn (_ string) !string { return 'sample.two' }
	gone := fn (_ string) !string { return error('account unavailable') }
	for check in [PairCheck(other), PairCheck(gone)] {
		mut p := &BrowserPairs{}
		first := p.issue(pair_identity)!
		tab := p.redeem(first, pair_identity)!
		next := p.issue(pair_identity)!
		if _ := p.redeem(next, check) { assert false }
		assert !p.allow(tab, true, pair_identity)
		if _ := p.redeem(next, pair_identity) { assert false }
		k := p.redeem(p.issue(pair_identity)!, pair_identity)!
		assert !p.allow(k, false, pair_identity)
		assert p.allow(k, true, pair_identity)
		assert !p.allow(k, true, check)
		assert !p.allow(k, true, pair_identity)
		expired := p.issue(pair_identity)!
		p.deadline = p.now()
		if _ := p.redeem(expired, pair_identity) { assert false }
		assert p.pending == ''
	}
}

struct PairFixture {
	revision string
	origins  []PairOrigin
	rows     []PairRow
}

struct PairOrigin {
	address  string
	accepted bool
}

struct PairRow {
	scenario  string
	elapsed   i64
	ttl       i64
	accepted  bool
	remaining bool
	retry     bool
	replay    bool
}

fn test_pinned_pi_pairing_sequences() ! {
	fixture := json2.decode[PairFixture]($embed_file('testdata/pi-device-links.json').to_string())!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.origins.len == 4 && fixture.rows.len == 32
	for item in fixture.origins {
		res := pair_request(pair_server(), '/pair/issue', original_header, '{}', item.address)
		assert (res.status_code == 200) == item.accepted
	}
	for row in fixture.rows {
		start := i64(1000)
		end := contracts.pair_deadline(start)
		assert end - start == row.ttl
		now := start + row.elapsed
		// Compare access for the issuing principal. A different person's
		// link is never valid for this Vroom listener.
		pending := row.scenario != 'forgotten'
		matches := row.scenario in ['valid', 'other-removed', 'forgotten']
		consume, accepted := contracts.pair_consume(pending, matches, start, end, now)
		assert accepted == row.accepted
		assert (pending && !consume) == row.remaining
		spent, retry := contracts.pair_consume(pending && !consume, true, start, end, now)
		assert retry == row.retry
		_, replay := contracts.pair_consume(pending && !consume && !spent, true, start, end, now)
		assert replay == row.replay && !replay
	}
}

fn test_pair_timings() {
	if os.getenv('VROOM_PAIR_BENCH') != '1' { return }
	s := pair_server()
	for i in 0 .. 110 {
		timer := time.new_stopwatch()
		offer := pair_offer(s)
		issued := timer.elapsed().nanoseconds()
		child := pair_child(s, offer)
		redeemed := timer.elapsed().nanoseconds()
		assert pair_post(s, '/api', child).status_code == 200
		checked := timer.elapsed().nanoseconds()
		assert pair_post(s, '/pair/revoke', original_header).status_code == 200
		revoked := timer.elapsed().nanoseconds()
		if i >= 10 {
			println('${i - 9},${issued},${redeemed - issued},${checked - redeemed},${revoked - checked}')
		}
	}
}
