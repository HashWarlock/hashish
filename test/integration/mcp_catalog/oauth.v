module main

// Private test pipes only. No browser, provider or user credentials.
// Both listeners belong to the synthetic test parent.
import hashish
import os
import time

const mcp_return = 'https://vroom.example.org/x/pi.auth/callback'
const mcp_local_return = 'http://127.0.0.1:8127/callback'

fn exercise_signed_peer(q &LoginProbe, w hashish.VroomMcpFileWorkspace,
	login hashish.VroomMcpFileLogin, peer hashish.VroomMcpPeer, mode string) ! {
	grant := fn (_ string, _ string, _ string, _ string, tool string) i64 {
		return if tool in ['', 'echo'] { time.now().unix() + 120 } else { i64(0) }
	}
	session := hashish.connect_vroom_mcp_workspace(w, [peer], [login],
		fn () i64 { return 1 }, q.read, grant)!
	defer { session.close() }
	before := login.status()!
	check(before.signed_in)!
	if mode in ['rotate', 'refuse', 'outage'] {
		// Never redispatch the failed discovery, even with a new bearer.
		if _ := session.refresh() { return error('unrequested replay') }
		now := login.status()!
		if mode == 'outage' {
			check(before == now)!
			return
		}
		check(now.revision != before.revision && now.signed_in == (mode == 'rotate'))!
		if mode == 'refuse' { return }
	}
	list := session.refresh()!.as_map()
	check(list['tools']!.as_array().len == 1)!
	result := session.call(list['revision']!.str(), 'mcp__web__echo', '{"text":"checked"}')!
	check(hashish.compact(result).contains('checked'))!
}

fn oauth_probe() ! {
	check(os.args.len == 6 && os.args[3].int().str() == os.args[3])!
	mode := os.args[4]
	origin := 'http://127.0.0.1:' + os.args[3]
	metadata := if os.args[5] == 'custom' { '/meta/mcp' } else { '/.well-known/oauth-protected-resource/mcp' }
	who := 'sha256:' + os.args[2]
	peer := hashish.VroomMcpPeer{
		id: 'review'
		name: 'web'
		url: origin + '/mcp'
		allow_loopback: true
	}
	mut q := &LoginProbe{ url: peer.url, mode: mode }
	p := hashish.open_vroom_mcp_file_policy(os.getwd(), who, 'billing', mode in ['setup', 'form'],
		fn (_ string, _ string, _ string) i64 { return 1 })!
	access := fn [mode] (_ string, _ string, _ string, _ string, _ string) hashish.VroomMcpWorkspaceAccess {
		role := if mode == 'viewer' { 'viewer' } else { 'editor' }
		return hashish.VroomMcpWorkspaceAccess{role: role, generation: 1}
	}
	w := hashish.open_vroom_mcp_workspace(p, 'person', [login_room], access)!
	if mode in ['setup', 'form'] {
		w.save(w.panel()!.revision, '', '{}')!
		if mode == 'setup' { return }
	}
	provider := hashish.VroomMcpOAuthProvider{
		metadata: origin + metadata
		issuer: origin
		authorization: origin + '/authorize'
		registration: origin + '/register'
		token: origin + '/token'
	}
	host := hashish.vroom_mcp_oauth_host(w)!
	expected := hashish.vroom_mcp_oauth_approval(who, 'billing', peer, provider)!
	held := fn [q, expected] (principal string, product string, room string, machine string, approval string) i64 {
		if approval != expected { return 0 }
		return q.grant(principal, product, room, machine, approval)
	}
	login := hashish.vroom_mcp_oauth_login(host, peer, login_machine, provider, held)!
	if mode == 'form' {
		form_probe(q, w, login, peer, who)!
		return
	}
	if _ := hashish.vroom_mcp_oauth_login(host, peer, login_machine,
		hashish.VroomMcpOAuthProvider{...provider, scope: 'more'}, held) { return error('approval reused') }
	before := login.status()!
	if mode == 'empty' {
		check(!before.signed_in)!
		return
	}
	if mode == 'logout' {
		check(before.signed_in)!
		login.sign_out(before.revision)!
		check(!login.status()!.signed_in)!
		return
	}
	if mode in ['rotate', 'refuse', 'outage', 'resume'] {
		exercise_signed_peer(q, w, login, peer, mode)!
		return
	}
	if _ := login.sign_in(before.revision, q.exchange) { return error('unbound adapter') }
	check(q.exchanges == 0)!
	returns := hashish.vroom_oauth_returns()
	defer { returns.close() }
	signal := chan int{}
	redirect := if mode == 'loopback' { mcp_local_return } else { mcp_return }
	if mode in ['viewer', 'declined', 'blocked'] {
		if _ := hashish.start_vroom_mcp_oauth(login, before.revision, returns, redirect, signal) {
			return error('unexpected registration')
		}
		check(before == login.status()!)!
		return
	}
	sign_in := hashish.start_vroom_mcp_oauth(login, before.revision, returns, redirect, signal)!
	defer { sign_in.cancel() }
	check(sign_in.str() == '[private MCP sign-in]')!
	println('Open ' + sign_in.url)
	callback := os.get_raw_line().trim_space()
	check(callback.starts_with(redirect + '?'))!
	query := callback.all_after('?')
	if mode == 'cancel' {
		sign_in.cancel()
		check(!sign_in.paste(callback))!
	} else {
		check(!sign_in.paste(redirect + '/other?' + query))!
		check(!sign_in.paste(callback + '&state=other'))!
		if mode == 'browser' {
			check(returns.receive('GET','https://vroom.example.org',hashish.vroom_oauth_callback_path,query) == 'received')!
		} else {
			check(sign_in.paste(callback))!
		}
		check(!sign_in.paste(callback))!
		if mode == 'withdraw' { q.issued++ }
		if mode == 'abort' { signal.close() }
		if mode == 'supersede' { login.sign_out(before.revision)! }
	}
	if mode in ['cancel','withdraw','abort','supersede','issuer','denied','exchange-failed'] {
		if _ := sign_in.finish() { return error('stale or refused') }
		check(!login.status()!.signed_in)!
		return
	}
	sign_in.finish()!
	if _ := sign_in.finish() { return error('spent callback') }
	check(login.status()!.signed_in)!
	other := hashish.vroom_mcp_oauth_login(host, peer, alternate_box, provider, q.grant)!
	check(!other.status()!.signed_in)!
	different := hashish.vroom_mcp_oauth_login(host, peer, login_machine,
		hashish.VroomMcpOAuthProvider{...provider, scope: 'more'}, q.grant)!
	check(!different.status()!.signed_in)!
	exercise_signed_peer(q, w, login, peer, mode)!
}
