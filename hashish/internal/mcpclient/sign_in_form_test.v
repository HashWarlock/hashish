module mcpclient

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import time

const form_site = 'https://product.example.org'
const form_type = 'application/x-www-form-urlencoded'
const form_peer = 'https://web.example.org/mcp'

fn test_sign_in_replays_pinned_reconnect_effect() ! {
	fixture := model.parse_json($embed_file('@VMODROOT/hashish/internal/mcpclient/testdata/pi-mcp-sign-in.json').to_string())!.as_map()
	assert fixture['revision']!.str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	rows := fixture['transitions']!.as_array()
	assert rows.len == 25
	initial := SignInView{
		editor: true
		hold: 2
		rights: SignInRights{1, true, false, false}
		server: SignInServer{'signIn', form_peer, false, 1}
	}
	for sample in rows {
		row := sample.as_map()
		kind := row['kind']!.str()
		mode := row['mode']!.str()
		expected := row['decision']!.int()
		state := if kind == 'new' { 'signIn' } else { kind }
		url := if mode == 'moved' { form_site } else { form_peer }
		current := SignInView{
			...initial
			server: SignInServer{state, url, false, if kind == 'new' { i64(2) } else { i64(1) }}
			rights: SignInRights{1, true, mode == 'refresh', mode == 'pending'}
			hold: if mode == 'revoked' { 0 } else { 2 }
		}
		assert initial.progress(current) == expected, kind + ' ' + mode
	}
	assert fixture['cases']!.as_array().len == 6
	println('PASS 25 Pi sign-in effect comparisons including a replacement challenge')
}

@[heap]
struct TestForm {
mut:
	access i64 = 1
	machine i64 = 2
	epoch i64 = 3
	kind string = 'signIn'
	url string = form_peer
	challenge i64 = 4
	current string = 'old'
	reads int
	starts int
	cancels int
	replace_during_exchange bool
	exchanges int
	answers int
	declines int
	ready bool
	refreshing bool
	sourced bool
	failed bool
	probe fn () = fn () {}
}

fn (mut f TestForm) panel() SignInPanel {
	actions := SignInActions{
		rights: fn [f] (_ SignInTarget) !SignInRights {
			return SignInRights{f.epoch,true,f.refreshing,false}
		}
		watch: fn [mut f] (_ SignInTarget) !SignInServer {
			f.reads++
			return SignInServer{f.kind, f.url, f.sourced, f.challenge}
		}
		reconnect: fn [mut f] (_ SignInTarget) ! {
			f.kind = 'connecting'
		}
		reply: fn [mut f] (_ SignInTarget, epoch i64, accept bool) ! {
			assert epoch == f.epoch
			f.probe()
			if accept { f.answers++ } else { f.declines++ }
			if f.failed { return error('private reply details') }
		}
	}
	return SignInPanel{
		target: SignInTarget{'owner','billing','request','place','server'}
		name: 'Web <script>'
		origin: form_site
		address: form_peer
		issuer: 'https://web.example.org'
		actions: actions
		account: fn [f] () !LoginAccess {
			return LoginAccess{durable.McpAccountScope{edit:f.access},f.machine}
		}
		status: fn [f] () !FileLoginStatus { return FileLoginStatus{f.current,f.current != 'old'} }
		open: fn [mut f] (expected string, valid fn () bool) !SignInAttempt {
			assert expected == f.current && valid()
			f.starts++
			return SignInAttempt{
				location: 'https://web.example.org/authorize?state=secret'
				ready: fn [f] () bool { return f.ready }
				finish: fn [mut f, valid] () ! {
					assert valid()
					f.exchanges++
					f.current = 'new'
					if f.replace_during_exchange { f.challenge++ }
				}
				cancel: fn [mut f] () { f.cancels++ }
			}
		}
		state: &SignInState{}
	}
}

fn form_get(p SignInPanel) string {
	page := p.serve('owner','GET','','','')
	assert page.status == 200
	assert page.headers['Referrer-Policy'] == 'same-origin'
	assert !page.body.contains('<script>') && !page.body.contains('secret')
	return page.body
}

fn form_submit(p SignInPanel, action string) SignInPage {
	return p.serve('owner','POST',form_site,form_type,'ticket=' + p.state.ticket + '&action=' + action)
}

fn test_sign_in_card_rejects_stale_controls_and_serializes_replies() ! {
	mut f := &TestForm{}
	p := f.panel()
	assert p.serve('visitor','GET','','','').status == 403
	assert f.reads == 0
	assert form_get(p).contains('Web &lt;script&gt;')
	stale := p.state.ticket
	form_get(p)
	assert p.serve('owner','POST',form_site,form_type,'ticket=' + stale + '&action=start').status == 403
	assert form_submit(p,'done').status == 403
	mut data := p.state
	data.expires = time.now().unix()
	assert form_submit(p,'start').status == 403
	assert f.starts == 0
	form_get(p)
	f.epoch++
	assert form_submit(p,'start').status == 403
	form_get(p)
	assert form_submit(p,'start').status == 303
	assert form_submit(p,'start').status == 403
	p.advance()!
	assert f.exchanges == 0
	f.ready = true
	p.advance()!
	assert f.exchanges == 1 && f.cancels == 1 && f.answers == 0
	f.probe = fn [p] () {
		assert p.serve('owner','GET','','','').status == 409
		if _ := p.advance() { assert false }
	}
	f.kind = 'connected'
	f.refreshing = true
	p.advance()!
	assert !form_get(p).contains('<form') && f.answers == 0
	f.refreshing = false
	f.failed = true
	p.advance()!
	p.advance()!
	assert f.answers == 1
	body := form_get(p)
	assert body.contains('Try again') && !body.contains('private reply details')
	f.failed = false
	assert form_submit(p,'done').body.contains('Request answered')
	p.advance()!
	assert f.answers == 2 && f.declines == 0 && !form_get(p).contains('<form')
	println('PASS clean render, revoked ticket, nonblocking watcher and manual retry')
}

fn test_sign_in_discards_inflight_on_change_and_guards_decline() ! {
	for change in ['grant','edit','url','source','revision','challenge','lost','close','cancel','decline'] {
		mut f := &TestForm{}
		p := f.panel()
		form_get(p)
		assert form_submit(p,'start').status == 303
		assert form_get(p).contains('Cancel sign-in')
		match change {
			'grant' { f.machine++ }
			'edit' { f.access = 0 }
			'url' { f.url = form_site }
			'source' { f.sourced = true }
			'revision' { f.current = 'changed' }
			'challenge' { f.challenge++ }
			'lost' { f.epoch = 0 }
			'close' { p.close()! }
			'cancel' { assert form_submit(p,'cancel').status == 200 }
			else { assert form_submit(p,'decline').status == 200 }
		}
		f.ready = true
		p.advance()!
		assert f.starts == 1 && f.cancels == 1 && f.exchanges == 0 && f.answers == 0, change
		assert f.declines == int(change == 'decline')
		p.close()!
	}
	for reason in ['edit','stdio','source','request'] {
		mut f := &TestForm{}
		p := f.panel()
		match reason {
			'edit' { f.access = 0 }
			'stdio' { f.url = '' }
			'source' { f.sourced = true }
			else { f.epoch = 0 }
		}
		body := form_get(p)
		assert !body.contains('value="start"') && f.starts == 0
		if reason == 'request' {
			assert !body.contains('<form') && f.reads == 0
		} else {
			assert body.contains('Decline') && form_submit(p,'decline').status == 200
			assert f.declines == 1
		}
	}
	assert !contracts.mcp_form_post(false,true,true,2,true,true,true)
	println('PASS ten cancellation paths, declaration-only view and independent Decline')
}

fn test_sign_in_rechallenge_during_exchange_prevents_reconnect() ! {
	mut f := &TestForm{replace_during_exchange:true, ready:true}
	p := f.panel()
	form_get(p)
	assert form_submit(p,'start').status == 303
	p.advance()!
	assert f.exchanges == 1 && f.kind == 'signIn'
	f.kind = 'connected'
	p.advance()!
	assert f.answers == 0 && form_get(p).contains('Done')
	assert form_submit(p,'done').status == 200 && f.answers == 1
	println('PASS intervening challenge prevents automatic reconnect or answer')
}
