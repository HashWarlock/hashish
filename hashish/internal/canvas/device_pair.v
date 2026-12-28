module canvas

import crypto.rand
import crypto.subtle
import hashish.internal.contracts
import hashish.internal.model
import json2
import net.http
import time

// The engine supplies a fresh authenticated portfolio check. Neither user
// identity nor the browser's destination origin is taken from a request.
pub type PairCheck = fn (action string) !string

const pair_prefix = 'vroom-pair.'
const tab_prefix = 'vroom-tab.'
const pair_denied = 'Browser link unavailable. Open a new link from the original browser.'

// Shared by the four listener workers under LocalCanvas.gate. Only digests
// of child credentials survive a request, and none survive listener exit.
@[heap]
struct BrowserPairs {
	clock time.StopWatch = time.new_stopwatch()
mut:
	user     string
	pending  string
	started  i64
	deadline i64
	tabs     []string
}

// Only reject a full credential. Prose about the URL format and file
// names that contain one of the prefixes are safe to post.
fn contains_browser_key(payload string, prefix string) bool {
	mut start := 0
	for start + prefix.len + 64 <= payload.len {
		pos := payload.index_after(prefix, start) or { return false }
		start = pos + prefix.len
		if start + 64 > payload.len { return false }
		if payload[start..start + 64].bytes().all(it.is_hex_digit()) { return true }
	}
	return false
}

fn (mut p BrowserPairs) clear() {
	p.pending = ''
	p.tabs.clear()
	p.user = ''
}

fn (p &BrowserPairs) now() i64 {
	return p.clock.elapsed().milliseconds()
}

fn (p &BrowserPairs) recognized(key string) bool {
	if key.len != tab_prefix.len + 64 || !key.starts_with(tab_prefix) { return false }
	digest := model.sha(key)
	mut found := 0
	for tab in p.tabs {
		found |= subtle.constant_time_compare(digest.bytes(), tab.bytes())
	}
	return found == 1
}

fn (mut p BrowserPairs) allow(key string, api bool, check PairCheck) bool {
	recognized := p.recognized(key)
	if !api || !recognized { return false }
	user := check('map.pair.check') or { '' }
	if !contracts.pair_access(api, recognized, p.tabs.len > 0, user != '' && user == p.user) {
		p.clear()
		return false
	}
	return true
}

fn (mut p BrowserPairs) issue(check PairCheck) !string {
	user := check('map.pair.issue') or {
		p.clear()
		return error(pair_denied)
	}
	if user == '' || (p.user != '' && user != p.user) {
		p.clear()
		return error(pair_denied)
	}
	if !contracts.pair_capacity(p.tabs.len, true) { return error(pair_denied) }
	token := pair_prefix + rand.bytes(32)!.hex()
	now := p.now()
	end := contracts.pair_deadline(now)
	if end == 0 { return error(pair_denied) }
	p.user = user
	p.started = now
	p.deadline = end
	p.pending = model.sha(token)
	return token
}

fn (mut p BrowserPairs) redeem(token string, check PairCheck) !string {
	if token.len != pair_prefix.len + 64 || !token.starts_with(pair_prefix) { return error(pair_denied) }
	matches := subtle.constant_time_compare(model.sha(token).bytes(), p.pending.bytes()) == 1
	now := p.now()
	consume, fresh := contracts.pair_consume(p.pending != '', matches, p.started, p.deadline, now)
	if consume { p.pending = '' }
	if !fresh { return error(pair_denied) }
	user := check('map.pair.redeem') or { '' }
	key := tab_prefix + rand.bytes(32)!.hex()
	capacity := contracts.pair_capacity(p.tabs.len, user != '')
	if !contracts.pair_install(fresh, user == p.user, capacity, !p.recognized(key), now, p.now(),
		p.deadline) {
		if user != p.user { p.clear() }
		return error(pair_denied)
	}
	p.tabs << model.sha(key)
	return key
}

fn (s LocalCanvas) pair(request http.Request, route int) http.Response {
	check := s.pair_check or { return rejected(.not_found, 'Unknown map endpoint') }
	keys := request.header.custom_values('X-Hashish-Map')
	tokens := request.header.custom_values('X-Hashish-Pair')
	links := request.header.custom_values('X-Hashish-Link')
	primary := keys.len == 1 && s.secret != ''
		&& subtle.constant_time_compare(keys[0].bytes(), s.secret.bytes()) == 1
	valid := request.data == '{}' && request.header.values(.content_type) == [json_type]
	origin := 'http://' + s.address
	if !contracts.pair_authorized(route, request.header.values(.origin) == [origin], valid,
		primary, keys.len, tokens.len, links.len) {
		return rejected(.forbidden, pair_denied)
	}
	mut gate := s.gate
	gate.lock()
	defer { gate.unlock() }
	mut pairs := s.pairs
	if route == 1 {
		token := pairs.issue(check) or { return rejected(.forbidden, pair_denied) }
		return response(.ok, json_type, json2.encode({'url': origin + '/#' + token}))
	}
	if route == 2 {
		key := pairs.redeem(tokens[0], check) or { return rejected(.forbidden, pair_denied) }
		return response(.ok, json_type, json2.encode({'key': key}))
	}
	// The original browser can always close its own child sessions, even
	// when its provider is offline or its access has already been revoked.
	pairs.clear()
	check('map.pair.revoke') or {}
	return response(.ok, json_type, '{"disconnected":true}')
}
