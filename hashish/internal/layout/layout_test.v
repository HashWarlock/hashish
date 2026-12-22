module layout

import hashish.internal.model { encode, field, parse_json, sha }
import hashish.internal.storage { local, private_sqlite_writer }
import json2
import os
import rand

fn editor(name string) string {
	return 'mapper@' + sha(name)
}

fn move(id string, x int, y int) map[string]json2.Any {
	return {
		'action': json2.Any('move')
		'id':     id
		'x':      x
		'y':      y
	}
}

fn edge(action string, a string, b string) map[string]json2.Any {
	return {
		'action': json2.Any(action)
		'from':   a
		'to':     b
	}
}

fn test_persistent_layout_is_shared_only_by_the_exact_portfolio() ! {
	root := os.join_path(os.temp_dir(), 'hs-layout-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	products := ['shop', 'billing', 'returns']
	alice := editor('alice')
	bob := editor('bob')
	blank := '{"positions":[],"connections":[]}'
	assert encode(read(root, products)!) == blank
	assert !os.exists(root)
	args := parse_json('{"action":"move","id":"shop","x":-100000,"y":100000}')!
	apply(root, products, alice, args.as_map())!
	apply(root, products, bob, move('billing', 13, 40))!
	apply(root, products, alice, edge('connect', 'shop', 'billing'))!
	apply(root, products, bob, edge('connect', 'billing', 'shop'))!
	apply(root, products, bob, edge('connect', 'returns', 'billing'))!
	result := apply(root, products, alice, move('billing', -10, 0))!
	assert encode(result) == '{"positions":[{"id":"billing","x":-10,"y":0},{"id":"shop","x":-100000,"y":100000}],'
		+ '"connections":[{"from":"billing","to":"returns"},{"from":"billing","to":"shop"}]}'
	assert encode(read(root, ['returns', 'billing', 'shop'])!) == encode(result)
	assert encode(read(root, ['billing', 'shop'])!) == blank
	assert encode(read(root, ['returns', 'billing', 'other'])!) == blank
	apply(root, ['shop'], alice, move('shop', 1, 2))!
	assert encode(read(root, products)!) == encode(result)
	for _ in 0 .. 2 {
		apply(root, products, bob, edge('disconnect', 'shop', 'billing'))!
	}
	left := field(read(root, products)!.as_map(), 'connections')
	assert encode(left) == '[{"from":"billing","to":"returns"}]'
	assert os.read_file(local(root, '.hashstack/.gitignore')!)! == '*\n'
	$if !windows {
		assert os.lstat(local(root, database)!)!.mode & 0o777 == 0o600
	}
}

fn test_reject_invalid_inputs_before_creating_a_store() ! {
	root := os.join_path(os.temp_dir(), 'hs-layout-denied-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	products := ['a', 'b']
	actor := editor('alice')
	for bad in [[]string{}, ['a', 'a'], ['a', ' '], ['a', 'b\x00'], []string{len: 17, init: index.str()}] {
		if _ := read(root, bad) { assert false, 'Allowed malformed portfolio' }
	}
	for invalid in ['', 'mapper@anonymous', '@' + sha('name'), 'admin@' + actor] {
		if _ := apply(root, products, invalid, move('a', 0, 0)) { assert false, 'Allowed invalid actor' }
	}
	for args in [move('outside', 0, 0), move('a', -100001, 0), move('b', 0, 100001),
		edge('connect', 'a', 'a'), edge('connect', 'outside', 'b'), edge('disconnect', 'a', 'c'),
		edge('remove', 'a', 'b'), parse_json('{"action":"move","id":"a","x":0,"z":0}')!.as_map(),
		parse_json('{"action":"connect","from":"a","to":"b","actor":"admin"}')!.as_map()] {
		if _ := apply(root, products, actor, args) { assert false, 'Unexpectedly applied ${args}' }
	}
	for value in [json2.Any(false), json2.Any('12'), json2.Any(1.5), json2.Any(json2.null),
		json2.Any(i64(4294967296)), json2.Any(max_u64)] {
		mut args := move('a', 12, 24)
		args['x'] = value
		if _ := apply(root, products, actor, args) { assert false, 'Allowed malformed coordinate' }
	}
	assert !os.exists(root)
}

fn write_position(root string, id string) string {
	apply(root, ['a', 'b'], editor(id), move(id, 1, 2)) or { return err.msg() }
	return 'ok'
}

fn test_concurrent_moves_preserve_both_nodes() ! {
	root := os.join_path(os.temp_dir(), 'hs-layout-race-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	first := spawn write_position(root, 'a')
	second := spawn write_position(root, 'b')
	results := [first.wait(), second.wait()]
	assert results == ['ok', 'ok']
	assert field(read(root, ['a', 'b'])!.as_map(), 'positions').as_array().len == 2
}

fn test_foreign_position_in_the_snapshot_rolls_back_the_edit() ! {
	root := os.join_path(os.temp_dir(), 'hs-layout-rollback-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	original := apply(root, ['shop'], editor('alice'), move('shop', 1, 1))!
	mut db := private_sqlite_writer(root, database)!
	db.exec("CREATE TRIGGER inject AFTER INSERT ON positions BEGIN
		INSERT INTO positions VALUES (NEW.board,'foreign',0,0,NEW.actor,NEW.at); END;")!
	db.close()
	if _ := apply(root, ['shop'], editor('bob'), move('shop', 2, 2)) {
		assert false, 'Unexpected foreign entry in portfolio'
	}
	assert encode(read(root, ['shop'])!) == encode(original)
}
