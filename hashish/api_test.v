module hashish

import json2
import os
import rand

// Exercise the public module as an embedding application would, including
// the original Index handle and the read-only lookup methods.
fn test_catalog_api_and_snapshot_handle() ! {
	root := os.join_path(os.temp_dir(), 'hashish-api-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	init_catalog(root, {
		'seed': os.join_path(@VMODROOT, 'examples', 'dispatch.seed.json')
	})!
	assert check(root)!.as_map()['ok']!.bool()
	index := open_graph(root)!
	defer { index.close() }
	assert index.digest == check(root)!.as_map()['digest']!.str()
	assert pretty(index.get('product:dispatch')!).contains('"id": "product:dispatch"')
	assert index.search('dispatch', '', 10)!.as_array().len > 0
	assert index.neighbors('product:dispatch')!.as_array().len > 0
	assert version != ''
}

fn test_vroom_memory_recovers_a_snapshot_and_shares_close() ! {
	files := {
		'main.jsonl': '{"format":1,"type":"commit","seq":5,"writes":[{"type":"conversation","value":{"id":1}}]}\n'
	}
	store := open_vroom_memory(files)!
	alias := store
	id := store.mint_id()!
	assert id == 2
	writes := json2.decode[[]json2.Any]('[{"type":"entry","value":{"id":2,"conversationId":1}}]')!
	plan := alias.prepare_commit(writes, none)!
	assert plan.preview.seq == 6
	seq := plan.apply()!
	assert seq == 6
	row := store.query({'op': json2.Any('entry'), 'id': 2})!
	assert row.as_map()['commitSeq']!.int() == 6
	alias.close()
	assert store.is_closed()
	if _ := plan.apply() { assert false }
	fresh := open_vroom_memory(files)!
	defer { fresh.close() }
	missing := fresh.query({'op': json2.Any('entry'), 'id': 2})!
	assert missing is json2.Null
}
