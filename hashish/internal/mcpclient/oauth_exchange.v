module mcpclient

// Pi sign-in-flow.ts (MIT, docs/vroom/PI-LICENSE). State belongs to
// the native return registry. The verifier never crosses the API.
import crypto.rand as secure
import crypto.sha256
import crypto.subtle
import encoding.base64
import hashish.internal.contracts
import net.urllib
import sync
import time

@[heap]
struct OAuthProof {
mut:
	gate     &sync.Mutex = sync.new_mutex()
	verifier []u8
	closed   bool
}

fn (mut proof OAuthProof) erase() {
	subtle.secure_zero(mut proof.verifier)
	proof.verifier.clear()
}

fn (mut proof OAuthProof) take() ![]u8 {
	proof.gate.lock()
	defer { proof.gate.unlock() }
	if proof.closed || proof.verifier.len == 0 { return error(refused) }
	saved := proof.verifier.clone()
	proof.erase()
	return saved
}

@[noinit]
pub struct OAuthExchange {
	login    FileLogin
	owner    LoginAccess
	expected string
	client   string
	redirect string
	state    string
	require_issuer bool
	proof    &OAuthProof
	connected fn () bool @[required]
pub:
	url     string
	expires i64
}

pub fn (_ OAuthExchange) str() string { return '[private MCP sign-in]' }
fn (_ OAuthProof) str() string { return '[private OAuth proof]' }

pub fn (x OAuthExchange) close() {
	mut proof := x.proof
	proof.gate.lock()
	defer { proof.gate.unlock() }
	proof.closed = true
	proof.erase()
}

fn (x OAuthExchange) running() bool {
	mut proof := x.proof
	proof.gate.lock()
	closed := proof.closed
	proof.gate.unlock()
	return contracts.mcp_oauth_active(true, x.connected(), closed, time.now().unix(), x.expires)
}

fn (x OAuthExchange) live() bool {
	return x.running() && x.login.still_selected(x.owner, x.expected, true)
}

// The public host has already reserved state for this literal redirect.
pub fn (l FileLogin) authorize(expected string, redirect string, state string, connected fn () bool) !OAuthExchange {
	g := l.managed or { return error(refused) }
	if state.len != 64 || !state.bytes().all(it.is_hex_digit()) { return error(refused) }
	owner := l.access(true)!
	expiry := time.now().unix() + 300
	active := fn [l, expected, owner, expiry, connected] () bool {
		return contracts.mcp_oauth_active(l.still_selected(owner, expected, true), connected(), false,
			time.now().unix(), expiry)
	}
	require_issuer := g.discover(l.url, active)!
	client := g.register(l.url, redirect, active)!
	if !active() { return error(refused) }
	mut verifier := secure.bytes(32)!.hex().bytes()
	defer { subtle.secure_zero(mut verifier) }
	challenge := base64.url_encode(sha256.sum(verifier)).trim_right('=')
	mut url := g.provider.authorization + '?response_type=code&client_id=' + urllib.query_escape(client)
		+ '&redirect_uri=' + urllib.query_escape(redirect) + '&resource=' + urllib.query_escape(l.url)
		+ '&state=' + state + '&code_challenge_method=S256&code_challenge=' + challenge
	if g.provider.scope != '' { url += '&scope=' + urllib.query_escape(g.provider.scope) }
	return OAuthExchange{l, owner, expected, client, redirect, state, require_issuer,
		&OAuthProof{verifier: verifier.clone()}, connected, url, expiry}
}

pub fn (x OAuthExchange) complete(code string, state string, issuer string) ! {
	g := x.login.managed or { return error(refused) }
	mut proof := x.proof
	mut verifier := proof.take()!
	defer {
		subtle.secure_zero(mut verifier)
		x.close()
	}
	if !contracts.mcp_oauth_callback(x.live(), state == x.state, oauth_atom(code, 4096),
		issuer != '', issuer == g.provider.issuer, x.require_issuer) { return error(refused) }
	fields := 'grant_type=authorization_code&code=' + urllib.query_escape(code)
		+ '&redirect_uri=' + urllib.query_escape(x.redirect) + '&code_verifier=' + verifier.bytestr()
	tokens := g.redeem(x.login.url, x.client, fields, '', x.live)!
	x.login.select_grant(x.owner, x.expected, tokens, false, true, x.running)!
	x.login.forget_challenge()
}
