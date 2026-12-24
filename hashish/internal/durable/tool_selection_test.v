module durable

import hashish.internal.model { digest, encode, field, sha }
import json2
import os
import rand

const tool_owner = 'designer@' + sha('test owner')

fn selection_edit(id string, revision int, action string) map[string]json2.Any {
	return {
		'id':        json2.Any(id)
		'action':    action
		'requestId': rand.uuid_v4()
		'revision':  revision
	}
}

fn selected_names(root string, id string, actor string, revision int) ![]string {
	at, stored := tool_names(root, 'shop', actor, id, revision)!
	assert revision == 0 || revision == at
	return stored
}

fn test_private_tool_selection_guards_replay_and_survives_compaction_and_forks() ! {
	root := os.join_path(os.temp_dir(), 'tools-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	mut init := selection_edit(id, 0, 'create')
	init['title'] = 'Selection'
	apply(root, 'shop', tool_owner, init)!
	mut request := selection_edit(id, 1, 'tool_search')
	request['query'] = 'load private catalog entry'
	_, default_limit := tool_request(request)!
	assert default_limit == 8
	allow := fn () ! {}
	deny := fn () ! { return error('Access revoked') }
	tools := ['private_read']
	result := json2.Any({
		'description': json2.Any('Read a component')
	})
	if _ := apply(root, 'shop', tool_owner, request) {
		assert false
	}
	if _ := save_tool_names(root, 'shop', tool_owner, request, tools, result, deny) {
		assert false
	}
	assert watch(root, 'shop', id, 1, 40)!.len == 0
	saved := save_tool_names(root, 'shop', tool_owner, request, tools, result, allow)!
	assert field(saved.as_map(), 'revision').int() == 2
	assert selected_names(root, id, tool_owner, 1)!.len == 0
	assert selected_names(root, id, tool_owner, 0)! == tools
	for actor in ['designer@' + sha('colleague'), 'admin@' + sha('test owner')] {
		assert selected_names(root, id, actor, 0)!.len == 0
	}
	if _ := save_tool_names(root, 'shop', tool_owner, request, tools, result, deny) {
		assert false
	}
	if _ := save_tool_names(root, 'shop', tool_owner, request, tools, json2.Any('new description'), allow) {
		assert false
	}
	shared := encode(read(root, 'shop', id)!)
	for secret in ['private_read', 'toolNames', 'selectionDigest', 'load private', 'Read a component'] {
		assert !shared.contains(secret)
	}
	for i in 2 .. 6 {
		mut note := selection_edit(id, i, 'message')
		note['message'] = 'Review note ${i}'
		apply(root, 'shop', tool_owner, note)!
	}
	plan := summary_plan(root, 'shop', id, 6, 1)!.as_map()
	mut review := selection_edit(id, 6, 'compact')
	review['keepRecentTokens'] = 1
	review['hash'] = field(plan, 'hash')
	review['message'] = 'Reviewed'
	compact(root, 'shop', tool_owner, review, allow)!
	assert selected_names(root, id, tool_owner, 7)! == tools
	apply(root, 'shop', tool_owner, selection_edit(id, 7, 'reset'))!
	assert selected_names(root, id, tool_owner, 8)! == tools
	save_tool_names(root, 'shop', tool_owner, selection_edit(id, 8, 'clear_tools'), [], json2.null, allow)!
	assert selected_names(root, id, tool_owner, 0)!.len == 0
	assert digest(save_tool_names(root, 'shop', tool_owner, request, tools, result, allow)!) == digest(saved)
	assert selected_names(root, id, tool_owner, 0)!.len == 0
	// A fork carries the forking principal's selection at its cut only.
	for actor in [tool_owner, 'designer@' + sha('colleague')] {
		for rev in [1, 2, 7, 8, 9] {
			child := rand.uuid_v4()
			mut fork_request := selection_edit(child, 0, 'fork')
			fork_request['sourceId'] = id
			fork_request['sourceRevision'] = rev
			fork_request['title'] = 'Branch'
			apply(root, 'shop', actor, fork_request)!
			expected := actor == tool_owner && rev > 1 && rev < 9
			assert (selected_names(root, child, tool_owner, 0)! == tools) == expected
		}
	}
}

fn test_selection_rejects_invalid_or_unbounded_private_records() {
	for raw in [json2.Any(json2.null), json2.Any('read'), json2.Any([json2.Any(7)]),
		json2.Any([json2.Any('read'), json2.Any('read')]), json2.Any([json2.Any('bad/name')]),
		json2.Any([]json2.Any{len: 33, init: json2.Any('t' + index.str())})] {
		if _ := saved_names(raw) {
			assert false
		}
	}
}
