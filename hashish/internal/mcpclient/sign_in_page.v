module mcpclient

import crypto.rand as secure
import encoding.html
import hashish.internal.contracts
import time

pub struct SignInPage {
pub:
	status  int
	headers map[string]string
	body    string
}

pub fn (_ SignInPage) str() string { return '[private sign-in page]' }

fn (p SignInPanel) response(status int, body string, location string) SignInPage {
	// Chromium sends Origin: null on regular form posts from a page
	// marked no-referrer. Keep the origin only for same-site form posts.
	policy := if status == 200 { 'same-origin' } else { 'no-referrer' }
	mut headers := {
		'Content-Type': 'text/html; charset=utf-8'
		'Cache-Control': 'private, no-store'
		'Referrer-Policy': policy
		'X-Content-Type-Options': 'nosniff'
		'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'; form-action 'self' " + p.issuer
	}
	if location != '' { headers['Location'] = location }
	return SignInPage{status, headers, body}
}

fn (view SignInView) primary(waiting bool) string {
	if !view.editor || view.hold != 2 { return '' }
	if waiting { return 'cancel' }
	match view.server.status {
		'signIn' { return if view.server.challenge > 0 { 'start' } else { '' } }
		'connected' { return 'done' }
		'failed' { return if view.selected.signed_in { 'retry' } else { '' } }
		else { return '' }
	}
}

const sign_in_style = '<style>
*{box-sizing:border-box}body{margin:0;background:#f7f6f2;color:#191915;font:1rem/1.5 system-ui,sans-serif}
main{max-width:34rem;margin:clamp(1rem,12vh,9rem) auto;padding:clamp(1rem,5vw,2.4rem)}
article{background:white;border:1px solid #deddd7;border-radius:1rem;padding:clamp(1.2rem,5vw,2rem)}
header{font-size:.83rem;letter-spacing:.04em;color:#56554d;margin-bottom:1.5rem}
strong{color:#171713;font-size:1.2rem;font-weight:900;letter-spacing:-.05em;border-bottom:4px solid #d3a523;margin-right:1rem}
h1{font-size:1.6rem;line-height:1.25;letter-spacing:-.025em;margin:0;overflow-wrap:anywhere}
p{color:#55554e;margin:.8rem 0}form{display:flex;flex-wrap:wrap;gap:.65rem;margin-top:1.8rem}
button{padding:.7rem 1.1rem;min-height:46px;border-radius:.6rem;border:0;background:#e2b631;color:#191915;font:inherit;font-weight:650;cursor:pointer}
button[value=decline]{background:#f3f2ec}button:focus-visible{outline:3px solid #51430b;outline-offset:3px}
[role=alert]{color:#932f10}</style>'

fn (p SignInPanel) render(view SignInView) !SignInPage {
	mut s := p.state
	s.ticket = ''
	s.offered = view
	if flow := s.flow {
		if !flow.view.same_challenge(view) || flow.view.selected != view.selected { s.detach() }
	}
	if kept := s.kept {
		if kept.progress(view) == 0 { s.kept = none }
	}
	if view.hold == 0 { s.detach() }
	title := if s.settled != '' { s.settled } else if view.hold == 0 {
		'Request unavailable'
	} else if !view.editor { 'Sign in to an MCP server' } else { 'Sign in to ' + p.name }
	waiting := s.flow != none
	status := if view.hold == 0 { '' } else if view.hold == 1 {
		'Checking access…'
	} else if !view.editor { 'You can’t sign in to this server here.' } else if waiting {
		'Waiting for sign-in.'
	} else {
		match view.server.status {
			'signIn' { 'Connect this server to continue.' }
			'connected' { 'Connected' }
			'connecting' { 'Connecting…' }
			'failed' { 'Connection failed.' }
			else { 'Checking connection…' }
		}
	}
	mut contents := '<h1>' + html.escape(title) + '</h1>'
	if status != '' { contents += '<p role="status">' + status + '</p>' }
	if view.hold == 2 {
		if s.message != '' { contents += '<p role="alert">' + html.escape(s.message) + '</p>' }
		primary := view.primary(waiting)
		s.ticket = secure.bytes(32)!.hex()
		s.expires = time.now().unix() + 300
		contents += '<form method="post"><input type="hidden" name="ticket" value="' + s.ticket + '">'
		if primary != '' {
			label := match primary {
				'start' { 'Sign in' }
				'cancel' { 'Cancel sign-in' }
				'retry' { 'Reconnect' }
				else { 'Done' }
			}
			contents += '<button name="action" value="' + primary + '">' + label + '</button>'
		}
		contents += '<button name="action" value="decline">Decline</button></form>'
	}
	body := '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
		+ '<title>Sign-in request · Vroom</title>' + sign_in_style
		+ '</head><body><main><article><header><strong>vroom</strong>Sign-in request</header>'
		+ contents + '</article></main></body></html>'
	return p.response(200, body, '')
}

// Mount under a private route. The principal is obtained from the
// authenticated session, never from a form field. Reject duplicate
// Origin or Content-Type headers before calling. Only the literal
// serialization produced by our own form is accepted.
pub fn (p SignInPanel) serve(principal string, method string, origin string, media string, body string) SignInPage {
	reject := p.response(403, 'Request unavailable', '')
	if principal != p.target.principal || principal == '' { return reject }
	mut s := p.state
	if !s.gate.try_lock() { return p.response(409, 'Request busy', '') }
	defer { s.gate.unlock() }
	if method == 'GET' && body == '' { return p.render(p.snapshot()) or { reject } }
	if method != 'POST' || media != 'application/x-www-form-urlencoded' || body.len > 96
		|| origin != p.origin || s.ticket == '' { return reject }
	action := body.all_after('&action=')
	once := time.now().unix() < s.expires && body == 'ticket=' + s.ticket + '&action=' + action
		&& action != '' && (action == 'decline' || action == s.offered.primary(s.flow != none))
	if !once { return reject }
	s.ticket = ''
	view := p.snapshot()
	if !contracts.mcp_form_post(principal == p.target.principal, origin == p.origin, once,
		view.hold, s.offered == view, action == 'decline', view.editor) {
		s.detach()
		return reject
	}
	s.message = ''
	match action {
		'start' {
			location := p.start(view) or {
				s.message = 'Sign-in failed. Try again.'
				return p.render(p.snapshot()) or { reject }
			}
			return p.response(303, '', location)
		}
		'decline', 'done' { p.settle(view, action == 'done') }
		'cancel' { s.detach() }
		'retry' {
			s.detach()
			p.reconnect()
		}
		else { return reject }
	}
	return p.render(p.snapshot()) or { reject }
}
