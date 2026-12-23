module dashboard

import hashish.internal.model { encode, field, parse_json, sha, strings_any }
import hashish.internal.storage { local }
import json2
import os
import rand

fn product_card(id string) json2.Any {
	return {
		'id':          json2.Any(id)
		'permissions': strings_any(['map.view', 'case.get', 'vroom.read'])
		'vrooms':      []json2.Any{}
	}
}

fn test_dashboard_persists_only_the_subjects_ordered_visible_tiles() ! {
	root := os.join_path(os.temp_dir(), 'hs-dashboard-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('test user')
	id := rand.uuid_v4()
	card := parse_json('{"id":"first","permissions":["map.view","case.get","vroom.read"],"vrooms":[{"id":"${id}","product":"first","archived":false,"title":"Never persist title"}]}')!
	second := product_card('second')
	cards := [card, second]
	fresh := '{"revision":0,"theme":"paper","tiles":[]}'
	assert encode(read(root, user, cards)!) == fresh
	assert !os.exists(root)
	raw := '{"revision":0,"theme":"midnight","tiles":[{"id":"room:first:${id}","size":"large"},{"id":"product:second","size":"small"},{"id":"metric:first:cases","size":"wide"}]}'
	args := parse_json(raw)!.as_map()
	first := save(root, user, cards, args)!
	assert encode(first) == raw.replace('"revision":0', '"revision":1')
	assert encode(read(root, user, [second, card])!) == encode(first)
	assert encode(read(root, user, [card])!) == fresh
	assert encode(read(root, sha('other user'), cards)!) == fresh
	path := local(root, database)!
	$if !windows {
		assert os.lstat(path)!.mode & 0o777 == 0o600
	}
	contents := os.read_file(path)!
	assert !contents.contains('Never persist title')
	assert !contents.contains(user)
	if _ := save(root, user, cards, args) {
		assert false, 'Stale revision accepted'
	} else {
		assert err.msg() == conflict
	}
	// A disappeared room should stay hidden even with the read permission.
	fewer := [product_card('first'), second]
	assert field(read(root, user, fewer)!.as_map(), 'tiles').as_array().len == 2
	assert !encode(read(root, user, fewer)!).contains(id)
	mut edit := args.clone()
	edit['revision'] = 1
	if _ := save(root, user, fewer, edit) {
		assert false, 'Missing room accepted'
	}
	edit['theme'] = 'grove'
	assert field(save(root, user, cards, edit)!.as_map(), 'revision').int() == 2
	assert field(read(root, user, cards)!.as_map(), 'theme').str() == 'grove'
}

fn test_dashboard_rejects_unrecognized_or_inaccessible_fields_before_creating_database() ! {
	root := os.join_path(os.temp_dir(), 'hs-dashboard-invalid-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('test user')
	id := rand.uuid_v4()
	card := parse_json('{"id":"first","permissions":["map.view"],"vrooms":[{"id":"${id}","product":"first","archived":false}]}')!
	raw := '{"revision":0,"theme":"paper","tiles":[{"id":"product:first","size":"small"}]}'
	for invalid in [
		raw.replace('0', '"0"'),
		raw.replace('0', '0.25'),
		raw.replace('0', 'null'),
		raw.replace('0', '-1'),
		raw.replace('0', '2147483648'),
		raw.replace('0', 'true'),
		raw.replace('paper', 'rain'),
		raw.replace('small', 'full'),
		raw.replace('product:first', 'product:second'),
		raw.replace('product:first', 'room:first:' + id),
		raw.replace('product:first', 'metric:first:cases'),
		raw.replace('product:first', 'metric:first:rooms'),
		raw.replace('product:first', 'metric:first:unknown'),
		raw.replace('"theme"', '"user":"other","theme"'),
		raw.replace('"size"', '"message":"unsafe","size"'),
		raw.replace('}]', '},{"id":"product:first","size":"wide"}]'),
		'{"revision":0,"theme":"paper","tiles":[]}',
		'{"revision":0,"theme":"paper","tiles":{}}',
		'{"revision":0,"theme":"paper","tiles":["product:first"]}',
		'{"theme":"paper","tiles":[{"id":"product:first","size":"small"}]}',
	] {
		if _ := save(root, user, [card], parse_json(invalid)!.as_map()) {
			assert false, 'Invalid preferences accepted: ' + invalid
		}
	}
	if _ := read(root, 'anonymous', [card]) {
		assert false
	}
	if _ := read(root, user, [card, card]) {
		assert false
	}
	if _ := read(root, user, [parse_json('{"id":"first","permissions":[]}')!]) {
		assert false
	}
	assert !os.exists(root)
}

fn test_dashboard_checks_tile_limit_and_all_metric_kinds() ! {
	root := os.join_path(os.temp_dir(), 'hs-dashboard-limit-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('test user')
	mut cards := []json2.Any{}
	mut tiles := []json2.Any{}
	for i in 0 .. 6 {
		product := 'p' + i.str()
		cards << product_card(product)
		for kind in ['cases', 'components', 'connectors', 'standards', 'agents', 'skills', 'tools',
			'rooms'] {
			tiles << json2.Any({
				'id':   json2.Any('metric:' + product + ':' + kind)
				'size': 'small'
			})
		}
	}
	first := save(root, user, cards, response(0, 'paper', tiles).as_map())!
	assert field(first.as_map(), 'tiles').as_array().len == 48
	tiles << json2.Any({
		'id':   json2.Any('product:p0')
		'size': 'large'
	})
	if _ := save(root, user, cards, response(1, 'paper', tiles).as_map()) {
		assert false, 'Allowed more than 48 tiles'
	}
	assert encode(first) == encode(read(root, user, cards)!)
}

fn test_system_theme_retains_the_preference_across_modes_and_rejects_unknown_choices() ! {
	root := os.join_path(os.temp_dir(), 'hs-dashboard-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('mode test')
	cards := [product_card('first')]
	tiles := parse_json('[{"id":"product:first","size":"small"}]')!.as_array()
	for index, choice in ['paper', 'system', 'system-grove', 'midnight', 'grove'] {
		args := response(index, choice, tiles).as_map()
		save(root, user, cards, args)!
		assert encode(read(root, user, cards)!) == encode(response(index + 1, choice, tiles))
	}
	for invalid in ['system-midnight', 'system-grove ', 'System', 'system\x00', ''] {
		if _ := save(root, user, cards, response(5, invalid, tiles).as_map()) {
			assert false
		}
	}
	assert encode(read(root, user, cards)!) == encode(response(5, 'grove', tiles))
	assert encode(read(root, sha('other user'), cards)!) == encode(response(0, 'paper', []))
}
