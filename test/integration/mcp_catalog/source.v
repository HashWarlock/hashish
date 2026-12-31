module main

// Every invocation uses a private test product. The caller supplies
// loopback ports and synthetic state. Credentials arrive only on stdin.
import hashish
import hashish.internal.durable
import hashish.internal.keystore
import hashish.internal.model
import os
import rand
import time

fn source_input() []string {
	data := os.read_file('source') or { return []string{} }
	return data.trim_space().split(' ')
}

fn source_state(keys []string) hashish.VroomMcpSource {
	data := source_input()
	if data.len != 5 || data[0] == 'missing' { return hashish.VroomMcpSource{} }
	return hashish.VroomMcpSource{
		id: 'cloud'
		maker: if data[0] == 'foreign' { 'other.plugin' } else { 'cloud.plugin' }
		route: if data[0] == 'off' { '' } else { keys[int(data[0] == 'b')] }
		version: data[1].i64()
		signed_in: data[2] == 'in'
		archived: data[3] == 'archived'
	}
}

fn source_host(home string, target hashish.VroomMcpSettingsTarget, keys []string,
	choices []hashish.VroomMcpChoice, fail bool) !hashish.VroomMcpServerSettings {
	return hashish.vroom_mcp_server_settings(home, target, choices, hashish.VroomMcpSettingsPolicy{
		rights: fn [target] (t hashish.VroomMcpSettingsTarget) hashish.VroomMcpSettingsRights {
			return hashish.VroomMcpSettingsRights{
				generation: if t == target { i64(1) } else { i64(0) }
				create: true
				editor: true
				source: 'Cloud'
			}
		}
		approve: fn [target, keys] (t hashish.VroomMcpSettingsTarget, key string) bool {
			input := source_input()
			return input.len == 5 && t == target && key in keys
				&& (input[4] == 'all' || (input[4] == 'a' && key == keys[0]) || (input[4] == 'b' && key == keys[1]))
		}
		work: fn (_ hashish.VroomMcpSettingsTarget, _ string) bool { return false }
		delegate: fn [target] (t hashish.VroomMcpSettingsTarget, action string) bool {
			return t == target && action in ['source','retire','recover']
		}
		provider: fn [keys] (_ hashish.VroomMcpSettingsTarget) hashish.VroomMcpSource { return source_state(keys) }
		gone: fn [target, fail] (t hashish.VroomMcpSettingsTarget, life string) ! {
			if target != t || life != os.read_file('life')! { return error('Wrong life') }
			if fail { return error('Unavailable') }
			os.write_file('notice', life)!
		}
	})!
}

// Kill after the OS accepted a key but before SQL can publish the pointer.
fn source_interruption(store durable.McpSettingsStore, target hashish.VroomMcpSettingsTarget, version i64) ! {
	row := store.read()!
	user := target.principal
	slot := version.str() + '/' + rand.uuid_v4()
	key := model.sha([user, target.product, target.workspace, target.server, row.life,
		row.epoch, row.route, slot].join('\x00'))[7..]
	os.write_file('reservation', key)!
	old := store.account(user, row)!
	store.reserve_slot(user, row, slot)!
	store.publish_account(user, row, old, slot, fn () bool { return true }, fn [key] () ! {
		keystore.store_mcp(key, os.get_raw_line().trim_space())!
		route_checkpoint()!
	})!
}

fn source_probe() ! {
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
	who := model.sha(if mode == 'other' { 'viewer' } else { 'editor' })
	target := hashish.VroomMcpSettingsTarget{who, 'orders', route_room, 'files'}
	s := source_host(home, target, keys, choices, mode == 'fail-delete')!
	store := durable.McpSettingsStore{home, 'orders', route_room, 'files'}
	provider := source_state(keys)
	if mode == 'make' {
		if _ := s.provision_source('other.plugin', 'files', keys[0]) { return error('Maker') }
		if _ := s.provision_source('cloud.plugin', 'files', keys[1]) { return error('Address') }
		os.write_file('life', s.provision_source('cloud.plugin', 'files', keys[0])!)!
		return
	}
	life := os.read_file('life')!
	match mode {
		'reserve' { source_interruption(store, target, provider.version)! }
		'cleanup' {
			key := os.read_file('reservation')!
			value, _ := keystore.load_mcp(key)!
			if value == '' || !s.recover()! || s.collect_accounts()! != 0 { return error('Cleanup') }
			if _, _ := keystore.load_mcp(key) { return error('Slot survived') }
		}
		'delete' { s.retire(life)! }
		'fail-delete' {
			mut ok := true
			s.retire(life) or { ok = false }
			if ok || store.inspect()!.phase != 4 || s.recover()! { return error('Unexpected activation') }
		}
		'written','unchanged','signed-out','refused','waiting','gone','unavailable' {
			if s.follow_source(life)! != mode { return error('Follow') }
		}
		'sign','old','denied','foreign' {
			req := s.selection()!
			token := os.get_raw_line().trim_space()
			mut personal := true
			s.select_bearer(req, token) or { personal = false }
			if personal { return error('Personal credential') }
			by := if mode == 'foreign' { 'foreign.plugin' } else { 'cloud.plugin' }
			g := if mode == 'old' { provider.version - 1 } else { provider.version }
			mut ok := true
			s.source_sign_in(req, by, g, token) or { ok = false }
			if ok != (mode == 'sign') { return error('Sign-in') }
		}
		'list-a','list-b','held','late','other' {
			lease := s.connect(fn (_ string, _ string, _ string, _ string, _ string) i64 {
				return time.now().unix() + 60
			}) or {
				if mode in ['held','other'] { return }
				return error('Connect')
			}
			defer { lease.close() }
			list := lease.refresh() or {
				if mode == 'late' { return }
				return error('Refresh')
			}
			tools := list.as_map()['tools']!.as_array()
			if mode == 'late' && tools.len == 0 { return }
			if mode !in ['list-a','list-b'] || tools.len == 0 || list.str().contains('mcp__files__where') != (mode == 'list-b') {
				return error('List')
			}
			echo := lease.call(list.as_map()['revision']!.str(), 'mcp__files__echo','{"text":"ready"}')!
			if echo.as_map()['output']!.as_array()[0].as_map()['text']!.str() != 'ready' { return error('Echo') }
		}
		else { return error('Mode') }
	}
}
