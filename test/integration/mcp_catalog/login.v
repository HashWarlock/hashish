module main

// Simulated OAuth exchange and renewal callbacks. The HTTP, workspace,
// grants, system keystore and process boundaries are real.
import hashish
import os
import time

const login_room = '938cc5aa-f230-429a-9c17-ae95c01f77aa'
const login_machine = '01d88af6-b008-45db-b89f-a55c70ccd86b'
const alternate_box = '5eea197b-c9fd-46b2-bc75-81c82b992d23'

@[heap]
struct LoginProbe {
	url string
	token string
	other string
	refresh string
	mode string
mut:
	issued i64 = 7
	exchanges int
	renewals int
	contend fn () ! = fn () ! {}
}

fn (q &LoginProbe) grant(_ string, product string, room string, machine string, _ string) i64 {
	if product != 'billing' || room != login_room || machine !in [login_machine, alternate_box] { return 0 }
	return q.issued
}

fn (mut q LoginProbe) exchange(url string, machine string) !hashish.VroomMcpFileTokens {
	check(url == q.url && machine == login_machine)!
	q.exchanges++
	if q.mode == 'start' && q.exchanges == 1 { q.issued++ }
	return hashish.VroomMcpFileTokens{access: q.token, refresh: q.refresh, expires: time.now().unix() + 900}
}

fn (mut q LoginProbe) rotate(url string, machine string, refresh string) !hashish.VroomMcpFileTokens {
	check(url == q.url && machine == login_machine && refresh == q.refresh)!
	q.renewals++
	if q.mode == 'refuse' { return hashish.VroomMcpFileTokens{} }
	check(q.mode == 'rotate' && q.renewals == 1)!
	q.contend()!
	return hashish.VroomMcpFileTokens{access: q.other, refresh: q.refresh, expires: time.now().unix() + 900}
}

fn (q &LoginProbe) read(machine bool, project bool) !hashish.VroomMcpFileSnapshot {
	check(machine && !project)!
	return hashish.VroomMcpFileSnapshot{
		machine: '{"mcpServers":{"web":{"url":"' + q.url + '"}}}'
		settings_known: true
	}
}

fn (mut q LoginProbe) exercise(w hashish.VroomMcpFileWorkspace, login hashish.VroomMcpFileLogin, peer hashish.VroomMcpPeer) ! {
	start := login.status()!
	check(start.signed_in)!
	grant := fn (_ string, _ string, _ string, _ string, tool string) i64 {
		return if tool in ['', 'echo'] { time.now().unix() + 60 } else { i64(0) }
	}
	from := fn () i64 { return 1 }
	if _ := hashish.connect_vroom_mcp_workspace(w, [peer], [], from, q.read, grant) { return error('unbound') }
	session := hashish.connect_vroom_mcp_workspace(w, [peer], [login], from, q.read, grant)!
	defer { session.close() }
	// A second catalog receives a 401 with the old token while the
	// first one is renewing. It may neither wait on itself nor renew twice.
	overlap := hashish.connect_vroom_mcp_workspace(w, [peer], [login], from, q.read, grant)!
	defer { overlap.close() }
	q.contend = fn [overlap] () ! {
		if _ := overlap.refresh() { return error('overlapping grant') }
	}
	defer { q.contend = fn () ! {} }
	list := session.refresh()!.as_map()
	check(list['tools']!.as_array().len == 1)!
	old := list['revision']!.str()
	if _ := session.call(old, 'mcp__web__echo', '{"text":"first"}') { return error('replayed') }
	check(q.renewals == 1)!
	if _ := session.call(old, 'mcp__web__echo', '{"text":"stale"}') { return error('old') }
	fresh := login.status()!
	check(fresh.revision != start.revision)!
	if _ := login.sign_out(start.revision) { return error('stale logout') }
	if q.mode == 'refuse' {
		check(!fresh.signed_in)!
		if _ := session.refresh() { return error('refused renewal') }
		return
	}
	check(fresh.signed_in)!
	next := session.refresh()!.as_map()['revision']!.str()
	check(old != next)!
	reply := session.call(next, 'mcp__web__echo', '{"text":"explicit"}')!
	check(hashish.compact(reply).contains('explicit') && q.renewals == 1)!
}

fn login_probe() ! {
	check(os.args.len == 5 && os.args[3].int().str() == os.args[3])!
	mode := os.args[4]
	who := 'sha256:' + os.args[2]
	peer := hashish.VroomMcpPeer{
		id: 'sample'
		name: 'web'
		url: 'http://127.0.0.1:' + os.args[3] + '/mcp'
		allow_loopback: true
	}
	mut q := &LoginProbe{
		url: peer.url
		mode: mode
		token: os.get_raw_line().trim_space()
		other: os.get_raw_line().trim_space()
		refresh: os.get_raw_line().trim_space()
	}
	p := hashish.open_vroom_mcp_file_policy(os.getwd(), who, 'billing', mode == 'start',
		fn (_ string, _ string, _ string) i64 { return 1 })!
	access := fn (_ string, _ string, actor string, _ string, _ string) hashish.VroomMcpWorkspaceAccess {
		return hashish.VroomMcpWorkspaceAccess{role: if actor == 'agent' { 'admin' } else { 'editor' }, generation: 1}
	}
	w := hashish.open_vroom_mcp_workspace(p, 'person', [login_room], access)!
	if mode == 'start' { w.save(w.panel()!.revision, '', '{}')! }
	login := hashish.vroom_mcp_file_login(w, peer, login_machine, q.grant, q.rotate)!
	current := login.status()!
	if mode == 'start' {
		check(!current.signed_in)!
		if _ := login.sign_in(current.revision, q.exchange) { return error('grant') }
		check(!login.status()!.signed_in && q.exchanges == 1)!
		login.sign_in(current.revision, q.exchange)!
		check(login.status()!.signed_in && q.exchanges == 2)!
		if _ := login.sign_in(current.revision, q.exchange) { return error('stale exchange') }
		check(q.exchanges == 2)!
		other := hashish.vroom_mcp_file_login(w, peer, alternate_box, q.grant, q.rotate)!
		check(!other.status()!.signed_in)!
		agents := hashish.open_vroom_mcp_workspace(p, 'agent', [login_room], access)!
		check(hashish.bind_vroom_mcp_file_tools(agents)!.len == 3)!
		link := hashish.vroom_mcp_file_login(agents, peer, login_machine, q.grant, q.rotate)!
		if _ := link.sign_in(link.status()!.revision, q.exchange) { return error('agent adopted') }
		if _ := link.sign_out(link.status()!.revision) { return error('agent erased') }
		q.issued = 0
		if _ := login.status() { return error('lost machine') }
	} else if mode in ['rotate', 'refuse'] {
		q.exercise(w, login, peer)!
	} else if mode == 'logout' {
		check(!current.signed_in)!
		login.sign_in(current.revision, q.exchange)!
		login.sign_out(login.status()!.revision)!
		check(!login.status()!.signed_in)!
	} else {
		check(mode == 'closed' && !current.signed_in)!
	}
	println('Workspace ' + mode)
}
