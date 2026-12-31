module durable

import hashish.internal.model
import hashish.internal.storage
import json2
import os
import rand

@[heap]
struct McpRoomProbe {
mut:
	role string = 'admin'
	generation i64 = 1
	root i64 = 1
	block string
	revoke int = -1
}

fn (q &McpRoomProbe) product(_ string, _ string, _ string) i64 {
	return q.root
}

fn (mut q McpRoomProbe) access(_ string, _ string, _ string, at string, task string) McpWorkspaceAccess {
	if at == q.block { return McpWorkspaceAccess{} }
	if task == 'configure' {
		if q.revoke == 0 { return McpWorkspaceAccess{} }
		if q.revoke > 0 { q.revoke-- }
	}
	return McpWorkspaceAccess{q.role, q.generation}
}

fn workspace_probe_root() !string {
	root := os.join_path(os.temp_dir(), 'mcp-workspace-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn test_pi_mcp_workspace_scripts_and_role_matrix() ! {
	f := model.parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-mcp-workspace.json').to_string())!.as_map()
	assert f['revision']!.str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f['roles']!.as_array().len == 20
	for entry in f['roles']!.as_array() {
		row := entry.as_map()
		a := McpWorkspaceAccess{mcp_role_order[row['rank']!.int()], 1}
		actor := row['actor']!.str()
		locked := row['locked']!.bool()
		assert a.admits(actor, 'read', locked) == row['read']!.bool()
		assert a.admits(actor, 'configure', locked) == row['edit']!.bool()
		assert a.admits(actor, 'make', locked) == row['edit']!.bool()
		assert a.admits(actor, 'credential', locked) == row['sign']!.bool()
	}
	root := workspace_probe_root()!
	defer { os.rmdir_all(root) or {} }
	mut q := &McpRoomProbe{}
	who := model.sha('agent')
	room := rand.uuid_v4()
	policy := open_mcp_file_policy(root, who, 'billing', true, q.product)!
	host := CodeHost{who, 'billing', room, fn (_ string, _ string) bool { return true }}
	mut id := ''
	assert f['scripts']!.as_array().len == 5
	for i, step in f['scripts']!.as_array() {
		s := step.as_map()
		q.role = mcp_role_order[s['rank']!.int()]
		q.generation++
		w := open_mcp_workspace(policy, 'agent', [room], q.access)!
		tools := w.code_tools()!
		assert tools.map(it.replay_safe) == f['replay']!.as_array().map(it.bool())
		assert tools.all(!it.model && it.script)
		assert !w.panel()!.can_sign_in
		name := 'files-' + i.str()
		session := open_code_session(root, name, 'create', 'test', host, tools)!
		input := {'code': json2.Any(s['code']!.str().replace(f['id']!.str(), id))}
		if i == 0 {
			assert s['result']!.as_map()['error']!.str().contains('Admin')
			if _ := session.submit('req', 'codemode', input) { assert false }
			assert w.panel()!.files == ''
			session.close()
			continue
		}
		session.submit('req', 'codemode', input)!
		result := session.run()!.as_map()
		assert result['status']!.str() == 'completed'
		if i == 1 {
			id = result['result']!.as_map()['files']!.str()
			assert model.valid_uuid(id) && id == w.panel()!.files
		}
		want := model.parse_json(model.encode(s['result']!).replace(f['id']!.str(), id))!
		store_same(result['result']!, want)!
		session.close()
		restored := open_code_session(root, name, 'write', 'test', host, tools)!
		store_same(restored.run()!.as_map()['result']!, want)!
		q.generation++
		if _ := restored.status() { assert false }
		restored.close()
	}
	println('PASS Pi 20 role combinations, five agent scripts in Chord, replay and revoked receipts')
}

fn test_mcp_nearest_setting_lock_and_rollback() ! {
	root := workspace_probe_root()!
	defer { os.rmdir_all(root) or {} }
	mut q := &McpRoomProbe{role: 'editor'}
	who := model.sha('owner')
	policy := open_mcp_file_policy(root, who, 'orders', true, q.product)!
	room, parent, other := rand.uuid_v4(), rand.uuid_v4(), rand.uuid_v4()
	p := open_mcp_workspace(policy, 'person', [parent], q.access)!
	w := open_mcp_workspace(policy, 'person', [room, parent], q.access)!
	sibling := open_mcp_workspace(policy, 'person', [other], q.access)!
	mut notices := chan int{cap: 16}
	listener := w.effective().on_change(fn [notices] () { notices <- 1 })!
	defer { w.effective().unsubscribe(listener) }
	sibling.save(sibling.panel()!.revision, '', '{"projectFile":true}')!
	assert notices.len == 0
	first := w.panel()!
	assert first.can_make && first.can_sign_in && !first.can_edit
	pid := p.save(p.panel()!.revision, '', '{"machineFile":false}')!
	assert notices.len == 1
	origin := w.panel()!
	assert origin.inherited && origin.files == pid && !origin.machine_file
	if _ := w.save(first.revision, '', '{}') { assert false }
	here := w.save(origin.revision, '', '{"projectFile":true}')!
	assert notices.len == 2
	local := w.panel()!
	assert !local.inherited && !local.can_make && local.files == here && local.can_edit
	assert !local.machine_file && local.project_file
	assert !p.panel()!.project_file
	assert !w.effective().read()!.machine_file
	if _ := w.effective().apply(policy.read()!.revision, '{"value":{},"lock":true}') { assert false }
	if _ := w.save(local.revision, '', '{}') { assert false }
	if _ := sibling.save(sibling.panel()!.revision, here, '{"projectFile":false}') { assert false }
	q.revoke = 1
	if _ := w.save(local.revision, here, '{"projectFile":false}') { assert false }
	q.revoke = -1
	assert w.panel()! == local && notices.len == 2
	w.save(local.revision, here, '{"projectFile":false}')!
	assert notices.len == 3
	if _ := w.save(local.revision, here, '{"machineFile":true}') { assert false }
	latest := w.panel()!
	assert !latest.machine_file && !latest.project_file
	w.save(latest.revision, here, '{"machineFile":true}')!
	assert w.panel()!.machine_file
	assert notices.len == 4
	locked := policy.apply(policy.read()!.revision, '{"value":{"machineFile":false},"lock":true}')!
	assert notices.len == 5 && w.panel()!.locked && !w.panel()!.can_make
	assert !w.panel()!.can_edit && !w.panel()!.can_sign_in
	reopen := open_mcp_file_policy(root, who, 'orders', false, q.product)!
	w2 := open_mcp_workspace(reopen, 'person', [room, parent], q.access)!
	assert w2.panel()!.locked && !w2.panel()!.machine_file
	if _ := w2.save(w2.panel()!.revision, '', '{}') { assert false }
	reopen.apply(locked.revision, '{"value":{},"lock":false}')!
	assert w2.panel()!.files == here && w.panel()!.machine_file
	q.generation++
	if _ := w.panel() { assert false }
	println('PASS inheritance, product lock, rollback under changed edit access, stale retry, filtered listeners and restart')
}

fn test_mcp_ancestry_boundaries_and_bad_arguments() ! {
	root := workspace_probe_root()!
	defer { os.rmdir_all(root) or {} }
	mut q := &McpRoomProbe{}
	room, parent := rand.uuid_v4(), rand.uuid_v4()
	p := open_mcp_file_policy(root, model.sha('operator'), 'billing', true, q.product)!
	for path in [[room, room], ['unsafe'], []string{}, []string{len: 33, init: rand.uuid_v4()}] {
		if _ := open_mcp_workspace(p, 'agent', path, q.access) { assert false }
	}
	w := open_mcp_workspace(p, 'agent', [room, parent], q.access)!
	for raw in ['{"role":"admin"}', '{"workspace":null}', '{"switches":{"lock":false}}',
		'{"switches":{"machineFile":0}}', '{"workspace":"' + rand.uuid_v4() + '"}',
		'{"switches":{"projectFile":null}}', '{"switches":[]}', '[]'] {
		if _ := w.invoke(1, model.parse_json(raw)!) { assert false }
	}
	args := model.parse_json('{"workspace":"' + parent + '","switches":{"projectFile":true}}')!
	q.block = parent
	if _ := w.invoke(1, args) { assert false }
	q.block = ''
	id := w.invoke(1, args)!.as_map()['files']!.str()
	assert w.panel()!.inherited && w.panel()!.files == id
	q.block = parent
	if _ := w.panel() { assert false }
	q.block = ''
	q.root = 0
	if _ := w.invoke(2, model.parse_json('{"files":"' + id + '"}')!) { assert false }
	q.root = 1
	mut db := storage.private_sqlite_writer(root, mcp_switch_db)!
	db.exec('UPDATE file_workspaces SET project=0')!
	db.close()
	if _ := w.panel() { assert false }
	println('PASS ancestry, input restrictions, denied parent, revoked product and storage integrity')
}

fn test_mcp_interrupted_intent_replays_only_config() ! {
	root := workspace_probe_root()!
	defer { os.rmdir_all(root) or {} }
	who := model.sha('casey')
	room := rand.uuid_v4()
	mut q := &McpRoomProbe{}
	p := open_mcp_file_policy(root, who, 'billing', true, q.product)!
	w := open_mcp_workspace(p, 'agent', [room], q.access)!
	host := CodeHost{who, 'billing', room, fn (_ string, _ string) bool { return true }}
	tools := w.code_tools()!
	mut current_id := ''
	for i in 0 .. 3 {
		name := 'restore-' + i.str()
		if i == 1 {
			assert w.panel()!.files == ''
			current_id = w.invoke(1, model.parse_json('{}')!)!.as_map()['files']!.str()
		}
		args := match i {
			0 { '{}' }
			1 { '{files:"' + current_id + '"}' }
			else { '{files:"' + current_id + '",switches:{projectFile:true}}' }
		}
		code := 'return await tools.' + tools[i].name + '(' + args + ');'
		first := open_code_session(root, name, 'create', 'test', host, tools)!
		first.submit('turn', 'codemode', {'code': json2.Any(code)})!
		assert first.step()!.as_map()['sequence']!.int() == 4
		first.close()
		again := open_code_session(root, name, 'write', 'test', host, tools)!
		result := again.run()!.as_map()
		if i == 1 {
			assert result['status']!.str() == 'completed'
			assert result['result']!.as_map()['switches']!.as_map()['machineFile']!.bool()
		} else {
			assert result['error']!.str().contains('interrupted')
		}
		again.close()
	}
	assert w.panel()!.files == current_id && !w.panel()!.project_file
	println('PASS interrupted make and configure stay interrupted, config replays after reopen')
}
