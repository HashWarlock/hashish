module hashish

import json2
import os
import rand

fn mcp_settings_form(page VroomProductPage) !map[string]json2.Any {
	parts := page.refresh()!
	assert parts.len == 1
	return parts[0].as_map()['form']!.as_map()
}

fn mcp_settings_action(form map[string]json2.Any, action string, machine bool, project bool) !map[string]json2.Any {
	return {
		'handle': form['handle']!
		'action': json2.Any(action)
		'fields': json2.Any({
			'machineFile': json2.Any(machine.str())
			'projectFile': project.str()
		})
	}
}

fn test_mcp_settings_page_access_recovery_and_independent_edits() ! {
	root := os.join_path(os.temp_dir(), 'vroom-file-settings-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	digest := 'sha256:' + 'a'.repeat(64)
	who := 'sha256:' + 'b'.repeat(64)
	other := 'sha256:' + 'c'.repeat(64)
	viewer := fn () i64 { return 1 }
	allowed := fn () bool { return true }
	inventory := json2.encode({
		'problems': json2.Any([]json2.Any{})
		'plugins': json2.Any([json2.Any({
			'plugin': json2.Any('settings')
			'root': 'local'
			'approved': true
			'base': false
			'single': false
			'manifest': '{"name":"team.settings","title":"Settings","version":"1","description":"MCP files"}'
			'facets': json2.Any({'web': json2.Any(digest)})
		})])
	})
	deployment := open_vroom_plugin_deployment(root, 'orders', who, viewer,
		fn (_ string) !string { return '{"failed":[]}' }, inventory)!
	defer { deployment.close() }
	deployment.start_web()!
	p := open_vroom_mcp_file_policy(root, who, 'orders', true, fn (_ string, _ string, _ string) i64 { return 1 })!
	w := open_vroom_mcp_workspace(p, 'person', [rand.uuid_v4()],
		fn (_ string, _ string, _ string, _ string, _ string) VroomMcpWorkspaceAccess {
			return VroomMcpWorkspaceAccess{role: 'editor', generation: 7}
		})!
	grant := fn [digest] (id string, script string) i64 {
		if id == 'settings' && script == digest { return 1 }
		return 0
	}
	load := fn [w] (_ string, _ string) !VroomPageComponent { return vroom_mcp_settings(w)! }
	page := mount_vroom_page(deployment, 'orders', who, viewer, grant, load)!
	defer { page.close() }
	first := mcp_settings_form(page)!
	assert first['fields']!.as_array().len == 2
	assert !compact(first).contains(w.panel()!.revision) && !compact(first).contains(root)
	create := mcp_settings_action(first, 'create', true, false)!
	page.submit(create, allowed)!
	assert !w.panel()!.inherited
	if _ := page.submit(create, allowed) { assert false }
	menu := mcp_settings_form(page)!
	assert menu['buttons']!.as_array().len == 2
	assert !compact(menu).contains(w.panel()!.files)
	change := mcp_settings_action(menu, 'project', false, true)!
	if _ := page.submit(change, fn () bool { return false }) { assert false }
	assert !w.panel()!.project_file
	page.submit(change, allowed)!
	assert w.panel()!.machine_file && w.panel()!.project_file
	stale := mcp_settings_action(mcp_settings_form(page)!, 'machine', false, false)!
	old := w.panel()!
	w.save(old.revision, old.files, '{"projectFile":false}')!
	if _ := page.submit(stale, allowed) { assert false }
	assert w.panel()!.machine_file && !w.panel()!.project_file
	again := mcp_settings_action(mcp_settings_form(page)!, 'machine', false, true)!
	page.submit(again, allowed)!
	assert !w.panel()!.machine_file && !w.panel()!.project_file
	assert 'form' !in page.render_for(false)!.release()![0].as_map()
	p.apply(p.read()!.revision, '{"value":{},"lock":true}')!
	locked := page.refresh()![0].as_map()
	assert 'form' !in locked && compact(locked).contains('Locked by product policy')
	foreign := mount_vroom_page(deployment, 'orders', other, viewer, grant, load)!
	defer { foreign.close() }
	if _ := foreign.render_for(false) { assert false }
	println('PASS signed settings create, independent saves, refused edit, stale revision, retry, read-only, lock and foreign viewer')
}
