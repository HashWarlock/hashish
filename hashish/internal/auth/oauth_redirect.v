module auth

// V implementation of Pi's redirect-catcher, callback-route, return-page,
// browser-return and attempt-needs. See docs/vroom/PI-LICENSE.
import crypto.sha256
import encoding.base64
import encoding.utf8
import hashish.internal.contracts
import net.urllib

pub const oauth_callback_path = '/x/pi.auth/callback'

// The admitted origin is obtained from a trusted listener, never from a
// redirect parameter or the Host/Forwarded headers of a callback.
fn caught_origin(origin string) (bool, bool) {
	if origin == '' || origin.ends_with(':80') && origin.starts_with('http://')
		|| origin.ends_with(':443') && origin.starts_with('https://') {
		return false, false
	}
	current, _ := return_target(origin + oauth_callback_path) or { return false, false }
	if current != origin { return false, false }
	return origin.starts_with('http://localhost:') || origin.starts_with('http://127.0.0.1:'), origin.starts_with('https://')
}

@[noinit]
pub struct OAuthRedirect {
	attempt OAuthAttempt
pub:
	uri string
}

pub fn (_ OAuthRedirect) str() string {
	return '[private OAuth redirect]'
}

pub struct RedirectChoice {
pub:
	caught ?OAuthRedirect
}

// Only the trusted running provider flow supplies state. An exact
// provider address or a page without a compatible return is a normal
// fallback. A collision in the registry must not silently start a listener.
pub fn (r OAuthReturns) catch_redirect(origin string, accepts string, path string, state string, flow chan int, lifetime chan int) !RedirectChoice {
	kind := match accepts {
		'loopback' { 1 }
		'any' { 2 }
		else { 0 }
	}
	local, secure := caught_origin(origin)
	if !contracts.sign_in_redirect(kind, origin != '', state != '', local, secure, path == '' || path == oauth_callback_path) {
		return RedirectChoice{}
	}
	if state.len > 256 || !utf8.validate_str(state) || state.bytes().any(it < 32 || it == 127) {
		return error(return_unavailable)
	}
	uri := origin + oauth_callback_path
	attempt := r.expect_until(state, uri, flow, lifetime)!
	return RedirectChoice{ caught: OAuthRedirect{attempt, uri} }
}

pub fn (redirect OAuthRedirect) close() {
	redirect.attempt.close()
}

// Transient, private flow input. Never place the address in page data,
// persistence, telemetry, diagnostics or a second browser redirect.
pub fn (redirect OAuthRedirect) address() !string {
	code, denied := redirect.attempt.take()!
	state := urllib.query_escape(redirect.attempt.state)
	if denied { return redirect.uri + '?state=' + state + '&error=access_denied' }
	mut address := redirect.uri + '?code=' + urllib.query_escape(code.code) + '&state=' + state
	if code.iss != '' { address += '&iss=' + urllib.query_escape(code.iss) }
	return address
}

pub struct OAuthCallback {
pub:
	status  int
	headers map[string]string
	body    string
}

const callback_style = 'body{font:1rem/1.55 system-ui,sans-serif;color:#191815;background:#fff;margin:12vh auto;padding:1.5rem;max-width:29rem}h1{font-size:1.65rem;margin:.75rem 0}p{margin:0}svg{width:8rem;height:2.25rem;fill:currentColor}svg path{fill:#d6a522}@media(prefers-color-scheme: dark){body{background:#141412;color:#f9f8f3}}'

// Nothing derived from a code, issuer or provider failure reaches the
// page. The static answer acknowledges receipt, never authentication.
pub fn (r OAuthReturns) callback(method string, origin string, target string) OAuthCallback {
	path := target.all_before('?')
	outcome := if method == 'GET' && path == oauth_callback_path && target.contains('?')
		&& !target.contains('#') && target.len <= 8192 + oauth_callback_path.len + 1 {
		r.receive(method, origin, path, target.all_after('?'))
	} else {
		'invalid'
	}
	success := outcome == 'received'
	title := if success { 'Almost done' } else { 'Signing in didn’t finish' }
	message := if success {
		'Vroom received the reply. You can close this tab and go back to Vroom to finish signing in.'
	} else {
		'Vroom couldn’t finish signing in. Go back to Vroom and try again.'
	}
	body := '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' +
		'<title>Signing in</title><style>' + callback_style + '</style><main><div class="logo"><svg viewBox="0 0 128 36" role="img" aria-label="Vroom">' +
		'<path d="M2 27L123 23 119 30 11 34 15 31 1 32Z"/><text x="5" y="25" font-size="29" font-weight="900">Vroom</text></svg></div>' +
		'<h1>' + title + '</h1><p>' + message + '</p></main></html>'
	hash := base64.encode(sha256.sum(callback_style.bytes()))
	return OAuthCallback{
		status:  if outcome == 'invalid' { 400 } else { 200 }
		headers: {
			'Cache-Control':           'no-store'
			'Referrer-Policy':         'no-referrer'
			'X-Content-Type-Options':  'nosniff'
			'Content-Type':            'text/html; charset=utf-8'
			'Content-Security-Policy': "default-src 'none'; style-src 'sha256-" + hash + "'; frame-ancestors 'none'; sandbox"
		}
		body:    if method == 'HEAD' { '' } else { body }
	}
}

pub struct SignInNeed {
pub:
	ask         bool
	paste       bool
	unreachable string
	others      []string
	help        bool
}

// Page and return addresses are provider configuration. No URL is
// fetched here. Reveal only an unreachable host, never its query.
pub fn sign_in_need(page string, working bool, waiting bool, prompt string, address string, alternate bool, others []string) !SignInNeed {
	if !working { return SignInNeed{} }
	if others.len > 64 || others.any(it.len == 0 || it.len > 128 || it.bytes().any(it < 32 || it == 127)) {
		return error(return_unavailable)
	}
	mut stranded := ''
	manual := prompt == 'manual_code'
	if manual && waiting && address != '' {
		local, tls := caught_origin(page)
		if !local && !tls { return error(return_unavailable) }
		to, _ := return_target(address) or { return error(return_unavailable) }
		if !contracts.sign_in_reachable(true, true, to == page, local,
			to.starts_with('http://localhost:') || to.starts_with('http://127.0.0.1:')) {
			stranded = to.all_after('://')
		}
	}
	kind := contracts.sign_in_prompt(working, prompt != '', manual, alternate, stranded != '')
	return SignInNeed{kind == 1, kind == 2, stranded, others.clone(), contracts.sign_in_help(working, waiting, alternate, kind == 2, others.len)}
}
