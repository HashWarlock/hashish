module auth

// V implementation of Pi's per-facet OAuth return receiver.
// See docs/vroom/PI-LICENSE. This does not exchange a code or create an
// authenticated identity. The host still verifies issuer and PKCE.
import crypto.rand as secure
import encoding.utf8
import hashish.internal.contracts
import net.urllib
import sync
import time

const return_unavailable = 'OAuth return unavailable'

pub struct AuthorizationCode {
pub:
	code  string
	state string
	iss   string
}

pub fn (_ AuthorizationCode) str() string {
	return '[private OAuth response]'
}

@[heap]
struct PendingReturn {
	id       i64
	origin   string
	path     string
	expires  i64
	signal   chan int @[required]
	lifetime chan int @[required]
	ready    chan bool = chan bool{cap: 1}
mut:
	result   ?AuthorizationCode
	ended    bool
	denied   bool
	taken    bool
	received bool
}

@[heap]
struct ReturnRegistry {
	gate &sync.Mutex = sync.new_mutex()
mut:
	next    i64
	closed  bool
	pending map[string]&PendingReturn
}

@[noinit]
pub struct OAuthReturns {
	registry &ReturnRegistry
}

pub fn oauth_returns() OAuthReturns {
	return OAuthReturns{&ReturnRegistry{}}
}

pub fn (_ OAuthReturns) str() string {
	return '[private OAuth receiver]'
}

@[noinit]
pub struct OAuthAttempt {
	receiver OAuthReturns
	wait     &PendingReturn
pub:
	state string
}

pub fn (_ OAuthAttempt) str() string {
	return '[private OAuth attempt]'
}

fn (p &PendingReturn) cancelled() bool {
	return p.signal.closed || p.lifetime.closed || (p.expires > 0 && time.now().unix() >= p.expires)
}

// The host registers a literal callback path before sending the user to
// the provider. Off-device origins require TLS. HTTP is limited to a
// loopback address with an explicit port. No redirect from request data.
fn return_target(redirect string) !(string, string) {
	if redirect.len > 2048 || redirect.contains_any('?#\\') ||
		!redirect.bytes().all(it >= 33 && it < 127) {
		return error(return_unavailable)
	}
	authority := redirect.all_after('://').all_before('/')
	host, port := urllib.split_host_port(authority)
	if port != '' && (!port.bytes().all(it.is_digit()) || port.len > 5 ||
		port.int() < 1 || port.int() > 65535 || port.int().str() != port) {
		return error(return_unavailable)
	}
	if authority == '' || authority.ends_with(':') || authority != authority.to_lower_ascii() {
		return error(return_unavailable)
	}
	mut origin := ''
	if redirect.starts_with('https://') {
		origin = oauth_origin(redirect) or { return error(return_unavailable) }
	} else if redirect.starts_with('http://') && port != '' &&
		host in ['localhost', '127.0.0.1', '::1', '[::1]'] && authority in [
		'localhost:' + port, '127.0.0.1:' + port, '[::1]:' + port] {
		origin = 'http://' + authority
	} else {
		return error(return_unavailable)
	}
	path := redirect[origin.len..]
	if !path.starts_with('/') || path.starts_with('//') || path.split('/').any(it in ['.', '..']) {
		return error(return_unavailable)
	}
	return origin, path
}

// The state is opaque, random and never derived from a session or URL.
// Supply a cancellation channel such as a context's done().
pub fn (r OAuthReturns) begin(redirect string, signal chan int) !OAuthAttempt {
	return r.expect(secure.bytes(32)!.hex(), redirect, signal)!
}

fn (r OAuthReturns) expect(state string, redirect string, signal chan int) !OAuthAttempt {
	return r.expect_until(state, redirect, signal, signal)!
}

fn (r OAuthReturns) expect_until(state string, redirect string, signal chan int, lifetime chan int) !OAuthAttempt {
	return r.reserve(state, redirect, signal, lifetime, 0)!
}

// A bounded native browser flow. Expiry applies both to receiving a
// callback and to an already received code awaiting its exchange.
pub fn (r OAuthReturns) begin_browser(redirect string, signal chan int) !OAuthAttempt {
	origin, path := return_target(redirect)!
	if path != oauth_callback_path && (origin.starts_with('https://') || path != '/callback') {
		return error(return_unavailable)
	}
	return r.reserve(secure.bytes(32)!.hex(), redirect, signal, signal, time.now().unix() + 300)!
}

// Poll only terminal state. A callback can arrive before a native
// watcher has attached. No code, state or issuer is returned here.
pub fn (attempt OAuthAttempt) ready() bool {
	mut reg := attempt.receiver.registry
	reg.gate.lock()
	defer { reg.gate.unlock() }
	return reg.closed || attempt.wait.ended || attempt.wait.cancelled()
}

pub fn valid_browser_origin(origin string) bool {
	local, secure_origin := caught_origin(origin)
	return local || secure_origin
}

pub fn (attempt OAuthAttempt) active() bool {
	mut reg := attempt.receiver.registry
	reg.gate.lock()
	defer { reg.gate.unlock() }
	return !reg.closed && !attempt.wait.cancelled() && !attempt.wait.denied
		&& (!attempt.wait.ended || attempt.wait.received)
}

// Validate a pasted address before touching the shared registry. Another
// flow's callback cannot be consumed through this handle.
pub fn (attempt OAuthAttempt) paste(address string) bool {
	if address.len > 10240 || !attempt.active() { return false }
	uri, query := address.split_once('?') or { return false }
	if uri != attempt.wait.origin + attempt.wait.path { return false }
	values := return_query(query) or { return false }
	if values['state'] != attempt.state { return false }
	return attempt.receiver.receive('GET', attempt.wait.origin, attempt.wait.path, query) in ['received', 'denied']
}

fn (r OAuthReturns) reserve(state string, redirect string, signal chan int, lifetime chan int, expires i64) !OAuthAttempt {
	origin, path := return_target(redirect)!
	mut reg := r.registry
	reg.gate.lock()
	defer { reg.gate.unlock() }
	if reg.next == max_i64 { return error(return_unavailable) }
	for key in reg.pending.keys() {
		p := reg.pending[key] or { continue }
		if p.cancelled() { reg.finish(key, p.id, none) }
	}
	mut slot := &PendingReturn{id: reg.next + 1, origin: origin, path: path, signal: signal, lifetime: lifetime, expires: expires}
	match contracts.oauth_register(!reg.closed, slot.cancelled(), state in reg.pending,
		reg.pending.len, state.len > 0 && state.len <= 256) {
		1 {
			slot.ended = true
			slot.ready <- true
		}
		2 { reg.pending[state] = slot }
		else { return error(return_unavailable) }
	}
	reg.next++
	return OAuthAttempt{r, slot, state}
}

// Called with the registry locked. A superseded handle must never
// detach the registered attempt, even if its state has been reused.
fn (mut reg ReturnRegistry) finish(state string, id i64, result ?AuthorizationCode) {
	mut slot := reg.pending[state] or { return }
	if !contracts.oauth_retire(!slot.ended, id, slot.id) { return }
	reg.pending.delete(state)
	slot.result = result
	slot.received = result != none
	slot.ended = true
	slot.ready <- true
}

pub fn (attempt OAuthAttempt) close() {
	mut reg := attempt.receiver.registry
	reg.gate.lock()
	defer { reg.gate.unlock() }
	reg.finish(attempt.state, attempt.wait.id, none)
}

pub fn (r OAuthReturns) close() {
	mut reg := r.registry
	reg.gate.lock()
	defer { reg.gate.unlock() }
	reg.closed = true
	for key in reg.pending.keys() {
		slot := reg.pending[key] or { continue }
		reg.finish(key, slot.id, none)
	}
}

// Only one consumer receives the transient code. A denial, cancellation,
// second read or a closed facet has no value. Poll cancellation without
// retaining a permanent watcher thread for each registered attempt.
pub fn (attempt OAuthAttempt) response() ?AuthorizationCode {
	value, denied := attempt.take() or { return none }
	if denied { return none }
	return value
}

fn (attempt OAuthAttempt) take() !(AuthorizationCode, bool) {
	mut reg := attempt.receiver.registry
	mut slot := attempt.wait
	for {
		reg.gate.lock()
		if !slot.ended && slot.cancelled() { reg.finish(attempt.state, slot.id, none) }
		if slot.ended {
			if slot.expires > 0 && (reg.closed || slot.cancelled()) { slot.result = none }
			outcome := contracts.sign_in_answer(slot.taken, !slot.denied && slot.result == none,
				slot.denied, slot.result != none)
			value := slot.result or { AuthorizationCode{} }
			slot.taken = true
			slot.result = none
			reg.gate.unlock()
			if outcome == 0 { return error(return_unavailable) }
			return value, outcome == 1
		}
		reg.gate.unlock()
		select {
			_ := <-slot.ready {}
			25 * time.millisecond {}
		}
	}
	return error(return_unavailable)
}

fn return_query(text string) ?map[string]string {
	if text.len > 8192 || text.contains('#') { return none }
	mut values := map[string]string{}
	for item in text.split('&') {
		if item == '' { continue }
		key := urllib.query_unescape(item.all_before('=')) or { return none }
		value := if item.contains('=') { urllib.query_unescape(item.all_after('=')) or { return none } } else { '' }
		if key in values || values.len >= 64 || !utf8.validate_str(key) || !utf8.validate_str(value)
			|| key.contains('\x00') || value.contains('\x00') { return none }
		values[key] = value
	}
	return values
}

fn provider_error(values map[string]string) bool {
	if 'error' !in values { return 'error_description' !in values && 'error_uri' !in values }
	if values['error'].trim_space() == '' { return false }
	for name in ['error', 'error_description', 'error_uri'] {
		value := values[name] or { continue }
		if value.len == 0 || !value.bytes().all(it >= 32 && it <= 126 && it != `"` && it != `\\`) {
			return false
		}
		if name == 'error_uri' {
			if value.contains(' ') { return false }
			urllib.parse(value) or { return false }
		}
	}
	return true
}

// Supply the actual method, trusted transport origin and unmodified
// pathname. Query parameters cannot replace any of those. The returned
// status is suitable for the fixed browser page. Never echo the query.
pub fn (r OAuthReturns) receive(method string, origin string, path string, query string) string {
	values := return_query(query) or { return 'invalid' }
	state := values['state']
	code := values['code']
	kind := contracts.oauth_response(method == 'GET', true, state != '',
		'iss' !in values || values['iss'] != '', 'code' in values, code != '',
		'error' in values, provider_error(values))
	if kind == 0 { return 'invalid' }
	mut reg := r.registry
	reg.gate.lock()
	defer { reg.gate.unlock() }
	mut p := reg.pending[state] or { return 'invalid' }
	cancelled := p.cancelled()
	if cancelled { reg.finish(state, p.id, none) }
	match contracts.oauth_claim(kind, !reg.closed && !cancelled, !p.ended, p.origin == origin,
		p.path == path) {
		1 {
			p.denied = true
			reg.finish(state, p.id, none)
			return 'denied'
		}
		2 {
			reg.finish(state, p.id, AuthorizationCode{code, state, values['iss']})
			return 'received'
		}
		else { return 'invalid' }
	}
}
