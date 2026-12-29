module dashboard

import hashish.internal.model { encode, field, parse_json, sha, strings_any }
import hashish.internal.storage { private_sqlite_writer }
import json2
import os
import rand

fn pane_cards(extra []string) []json2.Any {
	mut permissions := ['map.view']
	permissions << extra
	return [json2.Any({
		'id':          json2.Any('billing')
		'permissions': strings_any(permissions)
	})]
}

fn pane_args(revision int, edit string) !map[string]json2.Any {
	return {
		'revision': json2.Any(revision)
		'view':     'panes'
		'edit':     parse_json(edit)!
	}
}

fn tree_of(value json2.Any) !PaneNode {
	return parse_panes(field(value.as_map(), 'tree'))!
}

fn test_pane_preferences_roundtrip_without_revealing_or_losing_hidden_tabs() ! {
	root := os.join_path(os.temp_dir(), 'hs-groups-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('billing design')
	full := pane_cards(['case.get', 'vroom.read'])
	partial := pane_cards([])
	initial := read_panes(root, user, full)!
	assert tree_of(initial)!.order().len == 0
	save_panes(root, user, full, pane_args(0, '{"kind":"open","pane":"product:billing"}')!)!
	save_panes(root, user, full, pane_args(1, '{"kind":"pending","paneGroup":"g1","pane":"metric:billing:cases"}')!)!
	save_panes(root, user, full, pane_args(2, '{"kind":"open","pane":"metric:billing:rooms","anchor":"product:billing"}')!)!
	state := read_panes(root, user, full)!
	assert tree_of(state)!.order() == ['product:billing', 'metric:billing:cases', 'metric:billing:rooms']
	view := read_panes(root, user, partial)!
	assert tree_of(view)!.order() == ['product:billing']
	assert !encode(view).contains('metric:billing')
	assert encode(read_panes(root, sha('different viewer'), full)!) == encode(initial)
	assert field(read(root, user, full)!.as_map(), 'revision').int() == 0
	for edit in [
		'{"kind":"pending","paneGroup":"g1","pane":"metric:billing:tools"}',
		'{"kind":"close","closed":["metric:billing:cases"]}',
		'{"kind":"open","pane":"metric:billing:rooms"}',
		'{"kind":"open","pane":"product:billing","user":"owner"}',
		'{"kind":"open","pane":"product:other"}',
		'{"kind":"move","pane":"product:billing","paneGroup":"unknown","before":null}',
		'{"kind":"resize","direction":"row","share":1.5,"first":"g1","second":"g2"}',
		'{"kind":"close","closed":[2]}',
		'{"kind":"close","closed":[]}',
		'{"kind":"split","pane":"product:billing","edge":"south","paneGroup":"g1"}',
		'{"kind":"zoom","pane":true}',
		'{"kind":"replace","pane":"product:billing","next":"metric:billing:cases"}',
		'{"kind":"activate","pane":"product:billing","untrusted":1}',
	] {
		if _ := save_panes(root, user, partial, pane_args(3, edit)!) {
			assert false, edit
		}
	}
	assert encode(read_panes(root, user, full)!) == encode(state)
	other := save_panes(root, user, partial, pane_args(3, '{"kind":"open","pane":"metric:billing:tools"}')!)!
	assert !encode(other).contains('metric:billing:cases')
	assert tree_of(other)!.order() == ['product:billing', 'metric:billing:tools']
	restored := tree_of(read_panes(root, user, full)!)!
	assert restored.order() == ['product:billing', 'metric:billing:cases', 'metric:billing:tools',
		'metric:billing:rooms']
	assert restored.named('g1')?.pending == 'metric:billing:cases'
	aside := restored.groups()[1].group
	if _ := save_panes(root, user, partial, pane_args(4, '{"kind":"move","pane":"product:billing","paneGroup":"' + aside + '","before":null}')!) {
		assert false
	}
	resized := save_panes(root, user, full, pane_args(4, '{"kind":"resize","direction":"row","share":0.35,"first":"g1","second":"' + aside + '"}')!)!
	assert tree_of(resized)!.sizes == [0.35, 0.65]
	assert encode(read_panes(root, user, full)!) == encode(resized)
	assert encode(read_panes(root, user, partial)!).contains('metric:billing:tools')
	close := save_panes(root, user, full, pane_args(5, '{"kind":"close","closed":["metric:billing:rooms"],"focused":"metric:billing:rooms"}')!)!
	assert field(close.as_map(), 'focus').str() == 'metric:billing:tools'
	assert tree_of(close)!.axis == ''
}

fn test_damaged_pane_snapshot_cannot_be_overwritten() ! {
	root := os.join_path(os.temp_dir(), 'hs-restore-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('case owner')
	cards := pane_cards([])
	save_panes(root, user, cards, pane_args(0, '{"kind":"open","pane":"product:billing"}')!)!
	mut db := private_sqlite_writer(root, database)!
	db.exec('UPDATE pane_trees SET state=\'{"kind":"split","direction":"row","children":[{}],"sizes":[]}\'')!
	db.close()
	if _ := read_panes(root, user, cards) {
		assert false
	}
	if _ := save_panes(root, user, cards, pane_args(1, '{"kind":"open","pane":"product:billing"}')!) {
		assert false
	}
}

fn test_bounded_parse_and_hidden_membership() ! {
	b := board(sha('viewer'), pane_cards([]))!
	initial := initial_panes()
	private := PaneNode{ group: 'g1', tabs: ['private'], active: 'private' }
	assert !b.can_commit_panes(initial, private, 1, 120)
	assert !b.can_commit_panes(private, initial, 1, 120)
	assert !b.can_commit_panes(private, private, 0, 120)
	assert !b.can_commit_panes(private, private, 1, 65537)
	assert b.can_commit_panes(private, private, 1, 65536)
	mut tabs := []string{}
	for i in 0 .. 49 { tabs << i.str() }
	too_many := PaneNode{ group: 'g1', tabs: tabs, active: '0' }
	if _ := parse_panes(too_many.json_tree()) {
		assert false
	}
	mut deep := private
	for _ in 0 .. 25 { deep = PaneNode{ axis: 'row', children: [deep], sizes: [1.0] } }
	if _ := parse_panes(deep.json_tree()) {
		assert false
	}
}
