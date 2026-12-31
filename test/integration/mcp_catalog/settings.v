module main

// Test-only pipe. Test controls do not enter the HTTP handler. The second
// page is another authenticated editor, sharing the product's SQLite row.
import hashish
import json2
import os
import time

struct SettingsInput {
	control string
	method  string
	origin  string
	media   string
	body    string
	other   bool
}

@[heap]
struct SettingsSession {
mut:
	generation i64 = 1
	role       string = 'editor'
	work       bool
	signed     bool
	changed    bool
	seen       string
	reconnects int
}

fn selected(home string, principal string, pin string, create bool, mut host SettingsSession) !hashish.VroomMcpServerSettings {
	target := hashish.VroomMcpSettingsTarget{principal, 'orders', 'edbbfca7-debb-4557-8806-643c3335ad12', 'files'}
	mut choices := []hashish.VroomMcpChoice{}
	for url in ['https://mcp.example.org/first','https://mcp.example.org/second','https://mcp.example.org/third'] {
		choices << hashish.VroomMcpChoice{
			peer: hashish.VroomMcpPeer{id: 'files', name: 'Product files', url: url}
			transport: hashish.VroomMcpTransport{kind: 'http', url: url}
		}
	}
	choices << hashish.VroomMcpChoice{
		peer: hashish.VroomMcpPeer{id: 'files', name: 'Product files', worker: 'ext.mcp-review', worker_digest: pin}
		transport: hashish.VroomMcpTransport{kind: 'stdio', command: 'ext.mcp-review'}
	}
	keys := choices.map(it.key()!)
	policy := hashish.VroomMcpSettingsPolicy{
		rights: fn [mut host, target, create] (t hashish.VroomMcpSettingsTarget) hashish.VroomMcpSettingsRights {
			if target != t { return hashish.VroomMcpSettingsRights{} }
			return hashish.VroomMcpSettingsRights{
				generation: host.generation
				editor: host.role != 'viewer'
				inherited: host.role == 'inherited'
				source: if host.role in ['managed','account'] { 'Radius' } else { '' }
				kept: host.role == 'kept'
				account: host.role == 'account'
				create: create
			}
		}
		approve: fn [target, keys] (t hashish.VroomMcpSettingsTarget, key string) bool {
			return target == t && key in keys
		}
		work: fn [mut host, target, keys] (t hashish.VroomMcpSettingsTarget, key string) bool {
			return target == t && key == keys.last() && host.work
		}
	}
	s := hashish.vroom_mcp_server_settings(home, target, choices, policy)!
	if create { s.provision('files', keys[0])! }
	return s
}

fn settings_panel(s hashish.VroomMcpServerSettings, origin string, mut host SettingsSession) !hashish.VroomMcpSettingsPanel {
	return hashish.vroom_mcp_settings_panel(s, origin, hashish.VroomMcpSettingsActions{
		observe: fn [mut host] (r hashish.VroomMcpSettingsRequest) !hashish.VroomMcpObservation {
			host.seen = r.revision
			mut tools := []hashish.VroomMcpSettingsTool{}
			if host.signed {
				tools << hashish.VroomMcpSettingsTool{'read', 'Read files', 'Read a product file.'}
				tools << hashish.VroomMcpSettingsTool{'write', '', if host.changed { 'Revised description' } else { '<tag> & "text"' }}
			}
			return hashish.VroomMcpObservation{
				failure: if host.role == 'offline' {
					hashish.VroomMcpFailure{kind: 'request', code: 'ECONNREFUSED'}
				} else if host.role == 'opaque' {
					hashish.VroomMcpFailure{kind: 'request', code: 'private-provider-output'}
				} else { hashish.VroomMcpFailure{} }
				status: if host.role in ['offline','opaque'] { 'failed' } else if host.signed { 'connected' } else { 'signIn' }
				signed_in: host.signed
				tools: tools
			}
		}
		perform: fn [mut host] (r hashish.VroomMcpSettingsRequest, action string, current fn () bool) ! {
			if host.generation != r.generation || r.revision != host.seen || !current() { return error('stale') }
			match action {
				'sign-in' { host.signed = true }
				'sign-out' { host.signed = false }
				'reconnect' { host.reconnects++ }
				else { return error('unsupported') }
			}
		}
	})!
}

fn settings_probe() ! {
	if os.args.len != 5 { return error('arguments') }
	origin := os.args[2]
	home := os.getwd()
	mut host := &SettingsSession{}
	mut other := &SettingsSession{}
	principal := 'sha256:' + '1'.repeat(64)
	editor := 'sha256:' + '2'.repeat(64)
	s := selected(home, principal, os.args[3], os.args[4] == 'new', mut host)!
	second := selected(home, editor, os.args[3], false, mut other)!
	first_page := settings_panel(s, origin, mut host)!
	second_page := settings_panel(second, origin, mut other)!
	println('ready')
	for {
		line := os.get_raw_line().trim_space()
		if line == '' { return }
		input := json2.decode[SettingsInput](line)!
		if input.control != '' {
			match input.control {
				'offline', 'opaque', 'editor', 'viewer', 'kept', 'inherited', 'managed', 'account' {
					host.generation++
					host.role = input.control
				}
				'work' { host.work = true }
				'changed' { host.changed = true }
				'local' { settings_local(s, mut host)! }
				'check' { if host.reconnects != 1 { return error('reconnect') } }
				else { return error('control') }
			}
			println('ok')
			continue
		}
		result := if input.other {
			second_page.serve(editor, input.method, input.origin, input.media, input.body)
		} else {
			first_page.serve(principal, input.method, input.origin, input.media, input.body)
		}
		println(json2.encode(result))
	}
}

fn settings_local(s hashish.VroomMcpServerSettings, mut host SettingsSession) ! {
	host.work = true
	lease := s.connect(fn (_ string, _ string, _ string, _ string, name string) i64 {
		return if name in ['', 'echo'] { time.now().unix() + 60 } else { i64(0) }
	})!
	defer { lease.close() }
	list := lease.refresh()!.as_map()
	rev := list['revision']!.str()
	name := 'mcp__local__echo'
	reply := lease.call(rev, name, '{"text":"ok"}')!
	if reply.as_map()['output']!.as_array()[0].as_map()['text']!.str() != 'ok' { return error('echo') }
	host.work = false
	if _ := lease.call(rev, name, '{"text":"stale"}') { return error('lost Work') }
}
