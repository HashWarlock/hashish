module main

// Disposable product, two test-owned loopback peers and an isolated
// native keyring. Each probe has its own process. No submitted program,
// secret, URL, or host policy is exposed through a browser or diagnostic.
import hashish
import hashish.internal.durable
import os
import time

const route_room = 'dfa90db4-0fad-43a4-9f7a-d6ba482c42ef'

fn route_version() i64 {
	return (os.read_file('generation') or { return 0 }).trim_space().i64()
}

fn route_guard(home string, who string, keys []string, choices []hashish.VroomMcpChoice, mode string) !hashish.VroomMcpServerSettings {
	kept := os.args[1] == '--kept'
	target := hashish.VroomMcpSettingsTarget{who, 'orders', route_room, 'files'}
	return hashish.vroom_mcp_server_settings(home, target, choices, hashish.VroomMcpSettingsPolicy{
		rights: fn [target, mode, kept] (t hashish.VroomMcpSettingsTarget) hashish.VroomMcpSettingsRights {
			return hashish.VroomMcpSettingsRights{
				generation: if t != target { i64(0) } else if kept { i64(1) } else { route_version() }
				create: true
				editor: true
				kept: kept || mode == 'stale'
			}
		}
		approve: fn [target, keys] (t hashish.VroomMcpSettingsTarget, key string) bool {
			return t == target && key in keys && route_version() > 0 && route_version() != 2
		}
		work: fn (_ hashish.VroomMcpSettingsTarget, _ string) bool { return false }
		delegate: fn [target] (t hashish.VroomMcpSettingsTarget, action string) bool {
			return t == target && action in ['recover', 'keeper', 'retire']
		}
		file: fn [kept] (_ hashish.VroomMcpSettingsTarget) i64 { return if kept { route_version() } else { i64(2) } }
	})!
}

fn route_checkpoint() ! {
	println('durable')
	flush_stdout()
	if os.get_raw_line().trim_space() != 'continue' { return error('Lost caller') }
}

fn route_probe() ! {
	if os.args.len != 5 { return error('Arguments') }
	mode := os.args[4]
	home := os.getwd()
	mut choices := []hashish.VroomMcpChoice{}
	for port in os.args[2..4] {
		if port.int() !in 1 .. 65536 || port.int().str() != port { return error('Port') }
		url := 'http://127.0.0.1:' + port + '/mcp'
		choices << hashish.VroomMcpChoice{
			peer: hashish.VroomMcpPeer{id: 'files', name: 'Files', url: url, timeout_ms: 30000, allow_loopback: true}
			transport: hashish.VroomMcpTransport{kind: 'http', url: url}
		}
	}
	keys := choices.map(it.key()!)
	principal := 'sha256:' + if mode == 'other' { 'c'.repeat(64) } else { 'b'.repeat(64) }
	s := route_guard(home, principal, keys, choices, mode)!
	store := durable.McpSettingsStore{home, 'orders', route_room, 'files'}
	if os.args[1] == '--kept' && mode.starts_with('file-') {
		kept_probe(s, mode[5..])!
		return
	}
	match mode {
		'prepare' {
			s.prepare('files', keys[0])!
			route_checkpoint()!
		}
		'pending' {
			if s.recover()! { return error('Activated') }
			if _ := s.selection() { return error('Visible') }
			row := store.inspect()!
			if row.phase != 1 || row.route != keys[0] { return error('Pending') }
			s.activate(row.life)!
		}
		'mark', 'commit' {
			// Crash at a real durable boundary, before settlement can run.
			row := store.read()!
			marked := store.step(row, .mark, '', '', false, fn () bool { return true })!
			if mode == 'commit' {
				store.step(marked, .commit, '', keys[1], false, fn () bool { return true })!
			}
			route_checkpoint()!
		}
		'recover-a', 'recover-b' {
			if !s.recover()! { return error('Recover') }
			row := s.selection()!
			if row.route != keys[int(mode == 'recover-b')] || !s.recover()!
				|| s.selection()!.revision != row.revision { return error('Repair') }
		}
		'sign', 'deny-sign' {
			token := os.get_raw_line().trim_space()
			req := s.selection()!
			mut ok := true
			s.select_bearer(req, token) or { ok = false }
			if ok != (mode == 'sign') { return error('Sign-in') }
		}
		'out' { s.sign_out(s.selection()!)! }
		'to-a', 'to-b', 'stale' {
			req := s.selection()!
			change := hashish.VroomMcpRouteChange{
				life: req.life
				revision: req.revision
				route: keys[int(mode != 'to-a')]
				writer: if mode == 'stale' { 'keeper' } else { 'caller' }
				generation: 1
			}
			result := s.change(change, chan int{}) or { 'refused' }
			if result != if mode == 'stale' { 'refused' } else { 'written' } { return error('Change') }
		}
		'held', 'other', 'list-a', 'list-b', 'late' {
			lease := s.connect(fn (_ string, _ string, _ string, _ string, _ string) i64 {
				return time.now().unix() + 60
			}) or {
				if mode in ['held', 'other'] { return }
				return error('Connection unavailable')
			}
			defer { lease.close() }
			list := lease.refresh() or {
				if mode == 'late' { return }
				return error('Listing failed')
			}
			if mode == 'late' && list.as_map()['tools']!.as_array().len == 0 { return }
			if mode !in ['list-a', 'list-b'] { return error('Unexpected connection') }
			tools := list.as_map()['tools']!.as_array()
			if tools.len == 0 || list.str().contains('only-b') != (mode == 'list-b') { return error('Wrong tools') }
			echo := lease.call(list.as_map()['revision']!.str(), 'mcp__files__echo', '{"text":"ok"}')!
			if echo.as_map()['output']!.as_array()[0].as_map()['text']!.str() != 'ok' { return error('Wrong echo') }
		}
		else { return error('Mode') }
	}
}
