module dashboard

import hashish.internal.model { encode, field, parse_json, sha, strings_any }
import json2
import os
import rand

fn tab_catalog(details bool) []json2.Any {
	mut allowed := ['map.view']
	if details { allowed << 'case.get' }
	return [json2.Any({
		'id':          json2.Any('billing')
		'permissions': strings_any(allowed)
	})]
}

fn tab_save(root string, revision int, command string, details bool) !json2.Any {
	return save_panes(root, sha('tenant 1'), tab_catalog(details), {
		'view':     json2.Any('panes')
		'revision': revision
		'edit':     parse_json(command)!
	})!
}

fn tab_read(root string, details bool) !json2.Any {
	return read_panes(root, sha('tenant 1'), tab_catalog(details))!
}

fn tab_tree(value json2.Any) !PaneNode {
	return parse_panes(field(value.as_map(), 'tree'))!
}

fn test_tabs_seed_is_atomic_private_and_only_at_revision_zero() ! {
	root := os.join_path(os.temp_dir(), 'hs-tabs-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	for edit in [
		'{"kind":"seed","tabs":["metric:billing:cases"]}',
		'{"kind":"seed","tabs":["product:billing","product:billing"]}',
		'{"kind":"seed","tabs":["product:billing"],"focused":null}',
		'{"kind":"seed","tabs":["product:billing",0]}',
		'{"kind":"seed","tabs":[]}',
		'{"kind":"seed","tabs":["product:billing"],"user":"other"}',
		'{"kind":"seed","tabs":["product:other"]}',
		'{"kind":"seed","closed":["product:billing"]}',
	] {
		if _ := tab_save(root, 0, edit, false) { assert false, edit }
	}
	assert field(tab_read(root, true)!.as_map(), 'revision').int() == 0
	seed := '{"kind":"seed","tabs":["product:billing","metric:billing:cases","metric:billing:tools"]}'
	first := tab_save(root, 0, seed, true)!
	assert tab_tree(first)!.tabs.len == 3
	assert tab_tree(first)!.active == 'product:billing'
	assert encode(tab_read(root, true)!) == encode(first)
	for edit in [
		seed,
		'{"kind":"tab","pane":"metric:billing:cases","paneGroup":"g1"}',
		'{"kind":"tab","pane":"product:billing","paneGroup":"missing"}',
		'{"kind":"focus","pane":"metric:billing:cases"}',
		'{"kind":"tab","pane":"product:billing","paneGroup":"g1","before":null}',
	] {
		if _ := tab_save(root, 1, edit, false) { assert false, edit }
	}
	if _ := tab_save(root, 1, seed, true) { assert false }
	assert encode(tab_read(root, true)!) == encode(first)
	group := tab_save(root, 1, '{"kind":"tab","pane":"metric:billing:standards","paneGroup":"g1"}',
		false)!
	assert !encode(group).contains('cases')
	other := tab_read(root, true)!
	assert tab_tree(other)!.order() == ['product:billing', 'metric:billing:cases',
		'metric:billing:tools', 'metric:billing:standards']
	assert tab_tree(other)!.active == 'metric:billing:standards'
	// Reuse after a lost reply cannot repeat a write.
	if _ := tab_save(root, 1, seed, true) {
		assert false
	} else {
		assert err.msg() == conflict
	}
	assert field(tab_read(root, true)!.as_map(), 'revision').int() == 2
	assert field(read(root, sha('tenant 1'), tab_catalog(true))!.as_map(), 'revision').int() == 0
	assert field(read_panes(root, sha('tenant 2'), tab_catalog(true))!.as_map(), 'revision').int() == 0
}

fn test_focus_follows_a_tab_out_of_zoom_and_hidden_groups_have_no_handles() ! {
	root := os.join_path(os.temp_dir(), 'hs-tabs-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	tab_save(root, 0, '{"kind":"seed","tabs":["product:billing","metric:billing:cases"]}', true)!
	next := tab_save(root, 1, '{"kind":"split","pane":"metric:billing:cases","paneGroup":"g1","edge":"right"}',
		true)!
	edge := field(next.as_map(), 'dividers').as_array()[0].as_map()
	assert field(edge, 'min').f64() == 0.1 && field(edge, 'max').f64() == 0.9
	second := field(edge, 'second').str()
	reduced := tab_read(root, false)!
	assert !encode(reduced).contains(second)
	assert field(reduced.as_map(), 'dividers').as_array().len == 0
	if _ := tab_save(root, 2, '{"kind":"tab","pane":"metric:billing:tools","paneGroup":"'
		+ second + '"}', false) {
		assert false
	}
	tab_save(root, 2, '{"kind":"zoom","pane":"product:billing"}', true)!
	local := tab_save(root, 3, '{"kind":"tab","pane":"metric:billing:tools","paneGroup":"g1"}', true)!
	assert tab_tree(local)!.groups()[0].zoomed
	away := tab_save(root, 4, '{"kind":"focus","pane":"metric:billing:cases"}', true)!
	assert !tab_tree(away)!.groups().any(it.zoomed)
	again := tab_save(root, 5, '{"kind":"tab","pane":"metric:billing:tools","paneGroup":"'
		+ second + '"}', true)!
	assert tab_tree(again)!.order() == ['product:billing', 'metric:billing:tools',
		'metric:billing:cases']
	assert field(again.as_map(), 'revision').int() == 6
	assert encode(again) == encode(tab_read(root, true)!)
}

fn test_moving_or_splitting_the_zoomed_tab_restores_focus_in_one_commit() ! {
	root := os.join_path(os.temp_dir(), 'hs-tabs-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	tab_save(root, 0, '{"kind":"seed","tabs":["product:billing","metric:billing:cases","metric:billing:tools"]}', true)!
	tab_save(root, 1, '{"kind":"zoom","pane":"product:billing"}', true)!
	split := tab_save(root, 2, '{"kind":"split","pane":"product:billing","paneGroup":"g1","edge":"bottom"}', true)!
	tree := tab_tree(split)!
	assert !tree.groups().any(it.zoomed)
	assert tree.groups()[1].active == 'product:billing'
	tab_save(root, 3, '{"kind":"zoom","pane":"metric:billing:cases"}', true)!
	moved := tab_save(root, 4, '{"kind":"move","pane":"metric:billing:cases","paneGroup":"'
		+ tree.groups()[1].group + '","before":null}', true)!
	assert !tab_tree(moved)!.groups().any(it.zoomed)
	assert tab_tree(moved)!.groups()[1].active == 'metric:billing:cases'
	assert field(moved.as_map(), 'revision').int() == 5
	assert encode(moved) == encode(tab_read(root, true)!)
}
