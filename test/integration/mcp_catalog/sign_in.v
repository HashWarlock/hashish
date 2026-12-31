module main

// A real Chord directory, worker, editor and MCP connection. Only the
// synthetic signed session, failure controls and local pipe are fixtures.
import context
import hashish
import hashish.testing
import json2
import os

struct FormEvent {
	op string
	method string
	origin string
	media string
	body string
}

@[heap]
struct FormFixture {
	worker testing.HeldSessionRequests
	reader testing.HeldRequest
	target hashish.VroomMcpSignInTarget
	peer hashish.VroomMcpPeer
	user &LoginProbe
	login hashish.VroomMcpFileLogin
	workspace hashish.VroomMcpFileWorkspace
mut:
	generation i64 = 1
	status string = 'signIn'
	challenge i64 = 1
	refreshing bool
	pending bool
	sourced bool
	failure string
	replies int
	attempts int
	watches int
	connects int
}

fn (f &FormFixture) rights(t hashish.VroomMcpSignInTarget) !hashish.VroomMcpSignInRights {
	check(t == f.target)!
	open := f.reader.may_sign_in(t.request, t.server, t.workspace, context.background())!
	return hashish.VroomMcpSignInRights{f.generation, open, f.refreshing, f.pending}
}

fn (mut f FormFixture) watch(t hashish.VroomMcpSignInTarget) !hashish.VroomMcpSignInServer {
	check(t == f.target)!
	f.watches++
	return hashish.VroomMcpSignInServer{f.status, f.peer.url, f.sourced, f.challenge}
}

fn (mut f FormFixture) reconnect(t hashish.VroomMcpSignInTarget) ! {
	check(t == f.target)!
	f.connects++
	if f.failure == 'connection' {
		f.failure = ''
		f.status = 'failed'
		return error('private reconnect failure')
	}
	exercise_signed_peer(f.user, f.workspace, f.login, f.peer, 'form')!
	if f.failure == 'delayed' {
		f.failure = ''
		f.status = 'connecting'
		return
	}
	f.status = 'connected'
}

fn (mut f FormFixture) reply(t hashish.VroomMcpSignInTarget, generation i64, accept bool) ! {
	check(t == f.target && generation > 0 && generation == f.generation)!
	f.attempts++
	if f.failure == 'reply' {
		f.failure = ''
		return error('private reply failure')
	}
	ctx := context.background()
	f.reader.reply_sign_in(t.request, t.server, t.workspace, accept, ctx)!
	f.replies++
	result := f.worker.call('read', '{"request":"' + t.request + '"}', ctx)!
	row := json2.decode[map[string]json2.Any](result)!
	check(row['status']!.str() == if accept { 'resolved' } else { 'declined' })!
	check('input' !in row && 'answer' !in row && 'why' !in row)!
}

fn form_fixture(h testing.Host, q &LoginProbe, w hashish.VroomMcpFileWorkspace,
	login hashish.VroomMcpFileLogin, peer hashish.VroomMcpPeer, who string) !&FormFixture {
	ctx := context.background()
	t := h.things_store(ctx)!
	by := '{"kind":"plugin","plugin":"test.request-session"}'
	a := t.call('makeWorkspace', '{"workspace":"pi","kind":"test.area","name":"Release","input":{},"by":' + by + '}', ctx)!
	s := t.call('makeWorkspace', '{"workspace":' + a + ',"kind":"test.session","name":"Room","input":{"shared":true},"by":' + by + '}', ctx)!
	session := json2.decode[string](s)!
	p := t.call('createPerson', '{"name":"Reviewer","madeBy":' + by + '}', ctx)!
	t.call('setRole', '{"workspace":' + a + ',"party":{"kind":"person","person":' + p + '},"role":"editor","source":' + by + ',"by":' + by + '}', ctx)!
	worker := h.hold_session_requests('Bearer ' + h.token('worker', session)!, session, ctx)!
	args := testing.McpSignInAsk{peer.id, 'Check the release.', '1', '2', 'review'}
	result := worker.ask_mcp_sign_in(args, fn [session, peer] (id string, server string, _ context.Context) !testing.McpServerRead {
		check(id == session && peer.id == server)!
		return testing.McpServerRead{workspace:login_room, status:'signIn'}
	}, ctx)!
	receipt := json2.decode[map[string]json2.Any](result)!
	check(receipt.len == 2 && receipt['status']!.str() == 'open')!
	request := receipt['request']!.str()
	header := 'Bearer ' + h.token('person', json2.decode[string](p)!)!
	check(t.request_inbox(header, 'count', '{}', ctx)! == '1')!
	return &FormFixture{
		worker: worker
		reader: h.hold_request(header, request, ctx)!
		target: hashish.VroomMcpSignInTarget{who, 'billing', request, login_room, peer.id}
		peer: peer
		user: q
		workspace: w
		login: login
	}
}

fn form_probe(q &LoginProbe, w hashish.VroomMcpFileWorkspace, login hashish.VroomMcpFileLogin,
	peer hashish.VroomMcpPeer, who string) ! {
	port := os.args[5]
	check(port.int().str() == port && port.int() in 1 .. 65536)!
	origin := 'http://127.0.0.1:' + port
	h := testing.test_server(testing.Options{
		plugins: [testing.people_plugin(testing.PeopleConfig{
			user: 'owner'
			workspaces: [login_room]
			request_forms: {testing.mcp_sign_in_type: testing.mcp_sign_in_form()}
		})!]
	})!
	defer { h.close() or {} }
	mut f := form_fixture(h, q, w, login, peer, who)!
	returns := hashish.vroom_oauth_returns()
	defer { returns.close() }
	signal := chan int{}
	actions := hashish.VroomMcpSignInActions{f.rights, f.watch, f.reconnect, f.reply}
	panel := hashish.vroom_mcp_sign_in_panel(f.target, origin, login, returns, signal, actions)!
	defer {
		signal.close()
		panel.close() or {}
	}
	println('Ready')
	for {
		line := os.get_raw_line().trim_space()
		if line == '' { return }
		e := json2.decode[FormEvent](line)!
		match e.op {
			'page', 'anonymous' {
				actor := if e.op == 'page' { who } else { '' }
				page := panel.serve(actor, e.method, e.origin, e.media, e.body)
				println(json2.encode(page))
				continue
			}
			'callback' {
				outcome := returns.receive(e.method, origin, hashish.vroom_oauth_callback_path, e.body)
				if outcome != 'invalid' { panel.advance()! }
				println(outcome)
				continue
			}
			'connection', 'reply', 'delayed' { f.failure = e.op }
			'refresh' { f.refreshing = true }
			'resume' { f.refreshing = false }
			'pending' { f.pending = true }
			'ready' { f.pending = false }
			'source' { f.sourced = true }
			'change' { f.generation++ }
			'revoke' { f.generation = 0 }
			'replace' { f.challenge++ }
			'connected' { f.status = 'connected' }
			'advance' { panel.advance()! }
			'counts' {
				println(json2.encode([f.connects, f.attempts, f.replies, f.watches]))
				continue
			}
			else { return error('unknown test event') }
		}
		println('ok')
	}
}
