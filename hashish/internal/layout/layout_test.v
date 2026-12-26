module layout

import hashish.internal.model { LayoutConflict, encode, field, parse_json, sha }
import hashish.internal.storage { local, private_sqlite_writer }
import json2
import os
import rand

fn editor(name string) string {
	return 'mapper@' + sha(name)
}

fn move(id string, x int, y int) map[string]json2.Any {
	return {
		'revision': json2.Any(0)
		'action': json2.Any('move')
		'id':     id
		'x':      x
		'y':      y
	}
}

fn edge(action string, a string, b string) map[string]json2.Any {
	return {
		'revision': json2.Any(0)
		'action': json2.Any(action)
		'from':   a
		'to':     b
	}
}

fn at_revision(item map[string]json2.Any, revision int) map[string]json2.Any {
	mut args := item.clone()
	args['revision'] = revision
	return args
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
	args := parse_json('{"action":"move","id":"shop","revision":0,"x":-100000,"y":100000}')!
	apply(root, products, alice, args.as_map())!
	apply(root, products, bob, move('billing', 13, 40))!
	apply(root, products, alice, edge('connect', 'shop', 'billing'))!
	apply(root, products, bob, at_revision(edge('connect', 'billing', 'shop'), 1))!
	apply(root, products, bob, edge('connect', 'returns', 'billing'))!
	result := apply(root, products, alice, at_revision(move('billing', -10, 0), 1))!
	assert encode(result) == '{"positions":[{"id":"billing","x":-10,"y":0,"revision":2},{"id":"shop","x":-100000,"y":100000,"revision":1}],'
		+ '"connections":[{"from":"billing","to":"returns","revision":1},{"from":"billing","to":"shop","revision":2}]}'
	assert encode(read(root, ['returns', 'billing', 'shop'])!) == encode(result)
	assert encode(read(root, ['billing', 'shop'])!) == blank
	assert encode(read(root, ['returns', 'billing', 'other'])!) == blank
	apply(root, ['shop'], alice, move('shop', 1, 2))!
	assert encode(read(root, products)!) == encode(result)
	for rev in 2 .. 4 {
		apply(root, products, bob, at_revision(edge('disconnect', 'shop', 'billing'), rev))!
	}
	left := field(read(root, products)!.as_map(), 'connections')
	assert encode(left) == '[{"from":"billing","to":"returns","revision":1}]'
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
	for version in [json2.Any(false), json2.Any('0'), json2.Any(-1), json2.Any(0.5),
		json2.Any(json2.null), json2.Any(i64(2147483648)), json2.Any(max_u64)] {
		mut args := move('a', 12, 24)
		args['revision'] = version
		if _ := apply(root, products, actor, args) { assert false, 'Accepted bad revision' }
	}
	mut missing := move('a', 12, 24)
	missing.delete('revision')
	if _ := apply(root, products, actor, missing) { assert false, 'Accepted blind move' }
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
		INSERT INTO positions VALUES (NEW.board,'foreign',0,0,1,NEW.actor,NEW.at); END;")!
	db.close()
	if _ := apply(root, ['shop'], editor('bob'), at_revision(move('shop', 2, 2), 1)) {
		assert false, 'Unexpected foreign entry in portfolio'
	}
	assert encode(read(root, ['shop'])!) == encode(original)
}

fn expect_stale(root string, args map[string]json2.Any) ! {
	before := read(root, ['a', 'b'])!
	if _ := apply(root, ['a', 'b'], editor('late'), args) {
		assert false, 'Overwrote a newer map edit'
	} else {
		assert err is LayoutConflict
	}
	assert encode(read(root, ['b', 'a'])!) == encode(before)
}

fn competing_move(root string, x int) string {
	apply(root, ['a', 'b'], editor(x.str()), move('a', x, 15)) or {
		if err is LayoutConflict { return 'conflict' }
		return err.msg()
	}
	return 'saved'
}

fn test_only_one_concurrent_writer_wins_and_fresh_revision_retries() ! {
	root := os.join_path(os.temp_dir(), 'hs-map-conflict-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	alice := spawn competing_move(root, 1)
	bob := spawn competing_move(root, 2)
	mut results := [alice.wait(), bob.wait()]
	results.sort()
	assert results == ['conflict', 'saved']
	expect_stale(root, move('a', 3, 15))!
	latest := apply(root, ['b', 'a'], editor('alice'), at_revision(move('a', 5, 5), 1))!
	assert encode(field(latest.as_map(), 'positions')) == '[{"id":"a","x":5,"y":5,"revision":2}]'
}

fn test_reversed_and_removed_pairs_never_reuse_a_revision() ! {
	root := os.join_path(os.temp_dir(), 'hs-map-edges-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	ids := ['a','b']
	actor := editor('alice')
	add := edge('connect','b','a')
	drop := edge('disconnect','a','b')
	apply(root, ids, actor, add)!
	expect_stale(root, edge('connect','a','b'))!
	removed := apply(root, ids, actor, at_revision(drop, 1))!
	assert encode(removed) == '{"positions":[],"connections":[],"removed":[{"from":"a","to":"b","revision":2}]}'
	expect_stale(root, add)!
	apply(root, ids, actor, move('a', 8, 8))!
	back := apply(root, ids, actor, at_revision(add, 2))!
	assert 'removed' !in back.as_map()
	assert encode(field(back.as_map(), 'connections')) == '[{"from":"a","to":"b","revision":3}]'
	expect_stale(root, at_revision(drop, 1))!
	expect_stale(root, at_revision(add, 2))!
	apply(root, ids, actor, at_revision(drop, 3))!
}

fn test_legacy_snapshot_migration_and_rollback() ! {
	root := os.join_path(os.temp_dir(), 'hs-layout-legacy-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	ids := ['a','b']
	board := scope(ids)!
	mut old := private_sqlite_writer(root, database)!
	old.exec("CREATE TABLE positions (board TEXT, product TEXT, x INTEGER, y INTEGER, actor TEXT, at TEXT, PRIMARY KEY(board, product));
		CREATE TABLE connections (board TEXT, a TEXT, b TEXT, active INTEGER, actor TEXT, at TEXT, PRIMARY KEY(board,a,b));
		INSERT INTO positions VALUES ('${board}','a',1,2,'old','then');
		INSERT INTO connections VALUES ('${board}','a','b',0,'old','then');")!
	old.close()
	view := read(root, ids)!
	assert encode(view) == '{"positions":[{"id":"a","x":1,"y":2,"revision":1}],"connections":[],"removed":[{"from":"a","to":"b","revision":1}]}'
	expect_stale(root, move('a', 7, 8))!
	mut before := private_sqlite_writer(root, database)!
	assert !versioned(before)!
	before.close()
	apply(root, ids, editor('bob'), at_revision(move('a', 7, 8), 1))!
	apply(root, ids, editor('bob'), at_revision(edge('connect','b','a'), 1))!
	mut db := private_sqlite_writer(root, database)!
	assert versioned(db)!
	if _ := db.exec("INSERT OR REPLACE INTO positions(board,product,x,y,actor,at) VALUES ('${board}','a',0,0,'old','then');") {
		assert false, 'Legacy client silently reset a revision'
	}
	if _ := db.exec("INSERT OR REPLACE INTO connections(board,a,b,active,actor,at) VALUES ('${board}','a','b',0,'old','then');") {
		assert false, 'Legacy client silently restored a removed connection'
	}
	db.exec("UPDATE positions SET revision=2147483647 WHERE board='${board}';")!
	db.close()
	if _ := apply(root, ids, editor('bob'), at_revision(move('a', 1, 2), 2147483647)) {
		assert false, 'Exhausted revision wrapped'
	}
	reopened := read(root, ids)!
	assert encode(reopened) == '{"positions":[{"id":"a","x":7,"y":8,"revision":2147483647}],"connections":[{"from":"a","to":"b","revision":2}]}'
}
