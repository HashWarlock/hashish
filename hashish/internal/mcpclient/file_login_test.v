module mcpclient

import hashish.internal.durable
import hashish.internal.model
import os
import rand

fn test_mcp_pinned_server_keys_machine_scope_and_url_rules() ! {
	f := model.parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-mcp-workspace.json').to_string())!.as_map()
	assert f['revision']!.str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	keys := f['keys']!.as_array()
	assert keys.len == 6
	for test in keys {
		row := test.as_map()
		assert file_server_key('web', row['url']!.str(), row['machine']!.str())! == row['key']!.str()
	}
	box := rand.uuid_v4()
	other := rand.uuid_v4()
	public_url := 'https://tools.example.org/mcp'
	assert file_server_key('web', public_url, box)! == file_server_key('web', public_url, other)!
	assert file_server_key('web', public_url, box)! != file_server_key('other', public_url, box)!
	for url in ['https://127.1/mcp', 'https://127.0.0.256/mcp', 'https://2130706433/mcp',
		'https://0x7f000001/mcp', 'https://0177.0.0.1/mcp', 'http://example.org/mcp',
		'https://guest@tools.example.org/mcp', public_url + '?other=1'] {
		if _ := file_server_key('web', url, box) { assert false, url }
	}
	println('PASS six pinned server keys, public alias separation and eight refused URLs')
}

fn test_workspace_files_follow_policy_without_waking_other_rooms() ! {
	root := os.join_path(os.temp_dir(), 'workspace-view-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	who := model.sha('owner')
	p := durable.open_mcp_file_policy(root, who, 'orders', true, fn (_ string, _ string, _ string) i64 {
		return 1
	})!
	allow := fn (_ string, _ string, _ string, _ string, _ string) durable.McpWorkspaceAccess {
		return durable.McpWorkspaceAccess{'editor', 1}
	}
	room := rand.uuid_v4()
	w := durable.open_mcp_workspace(p, 'person', [room], allow)!
	other := durable.open_mcp_workspace(p, 'person', [rand.uuid_v4()], allow)!
	from := fn () i64 { return 1 }
	read := fn (machine bool, project bool) !FileSnapshot {
		if project { return FileSnapshot{project: '["incorrect"]'} }
		if machine { return FileSnapshot{} }
		return error('unexpected read')
	}
	deny := fn (_ string, _ string, _ string, _ string, _ string) i64 { return 0 }
	web := Peer{id:'site', name:'site', url:'https://tools.example.org/mcp'}
	if _ := open_files(w.effective(), [web], from, read, deny) { assert false }
	if _ := open_workspace_files(w, [web], [], from, read, deny) { assert false }
	s := open_workspace_files(w, [], [], from, read, deny)!
	defer { s.close() }
	first := s.refresh()!.as_map()
	assert first['refused']!.int() == 0
	other.save(other.panel()!.revision, '', '{"projectFile":true}')!
	assert s.refresh()!.as_map()['revision']!.str() == first['revision']!.str()
	w.save(w.panel()!.revision, '', '{"projectFile":true}')!
	assert s.observation() == none
	fresh := s.refresh()!.as_map()
	assert fresh['refused']!.int() == 1 && first['revision']!.str() != fresh['revision']!.str()
	p.apply(p.read()!.revision, '{"value":{"machineFile":false},"lock":true}')!
	assert s.observation() == none
	assert s.refresh()!.as_map()['refused']!.int() == 0
	println('PASS exact workspace account required, isolated rooms, effective edit and lock revoke workers')
}
