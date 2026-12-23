module dashboard

import hashish.internal.model { encode, field, parse_json, sha, str_field, strings_any }
import json2
import os
import rand

fn split_card(grants []string) json2.Any {
	return {
		'id':          json2.Any('alpha')
		'permissions': strings_any(grants)
		'vrooms':      []json2.Any{}
	}
}

fn split_tile(id string, pane string) json2.Any {
	return {
		'id':   json2.Any(id)
		'size': 'wide'
		'pane': pane
	}
}

fn split_values(value json2.Any) []string {
	mut values := []string{}
	for tile in field(value.as_map(), 'tiles').as_array() {
		assert field(tile.as_map(), 'pane') is string
		values << str_field(tile.as_map(), 'pane')
	}
	return values
}

fn test_split_dashboard_roundtrips_and_collapses_hidden_branches_without_resaving() ! {
	root := os.join_path(os.temp_dir(), 'hs-pane-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('split test')
	full := [split_card(['map.view', 'case.get', 'vroom.read'])]
	limited := [split_card(['map.view'])]
	tiles := [
		split_tile('metric:alpha:tools', 'x50by35bx70by55b'),
		split_tile('metric:alpha:cases', 'x50a'),
		split_tile('product:alpha', 'x50by35bx70a'),
		split_tile('metric:alpha:rooms', 'x50by35a'),
		split_tile('metric:alpha:agents', 'x50by35bx70by55a'),
	]
	args := response(0, 'grove', tiles).as_map()
	saved := save(root, user, full, args)!
	assert encode(saved) == encode(response(1, 'grove', tiles))
	assert encode(read(root, user, full)!) == encode(saved)
	assert split_values(read(root, user, [split_card(['map.view', 'case.get'])])!) == [
		'x50bx70by55b',
		'x50a',
		'x50bx70a',
		'x50bx70by55a',
	]
	view := read(root, user, limited)!
	assert split_values(view) == ['x70by55b', 'x70a', 'x70by55a']
	assert !encode(view).contains('cases') && !encode(view).contains('rooms')
	assert encode(read(root, user, full)!) == encode(saved)
	if _ := save(root, user, full, args) {
		assert false, 'Stale split revision accepted'
	}
	single := [split_tile('metric:alpha:cases', 'y10a'), split_tile('product:alpha', 'y10b')]
	save(root, user, full, response(1, 'paper', single).as_map())!
	one := read(root, user, limited)!
	assert split_values(one) == ['']
	assert split_values(save(root, user, limited, one.as_map())!) == ['']
	hidden := [split_tile('metric:alpha:cases', 'x90a'), split_tile('metric:alpha:rooms', 'x90b')]
	save(root, user, full, response(3, 'paper', hidden).as_map())!
	assert encode(read(root, user, limited)!) == encode(response(4, 'paper', []))
	grid := parse_json('{"revision":4,"theme":"midnight","tiles":[{"id":"product:alpha","size":"small"}]}')!
	save(root, user, limited, grid.as_map())!
	assert 'pane' !in field(read(root, user, full)!.as_map(), 'tiles').as_array()[0].as_map()
}

fn test_reject_partial_overlapping_and_inconsistent_dashboard_splits() ! {
	root := os.join_path(os.temp_dir(), 'hs-pane-invalid-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('split test')
	cards := [split_card(['map.view'])]
	base := split_tile('product:alpha', 'x50a')
	second := 'metric:alpha:agents'
	for path in ['', 'x50a', 'x50ax50a', 'x50by50b', 'x55b', 'y50b', 'x5b', 'x50bb', 'x50c', 'x-5b',
		'x5ab', 'X50b', 'x50B', 'x5\x00b', 'x50b/', '🌕'] {
		for pair in [[base, split_tile(second, path)], [split_tile(second, path), base]] {
			if _ := save(root, user, cards, response(0, 'paper', pair).as_map()) {
				assert false, 'Invalid split persisted'
			}
		}
	}
	for extra in ['', ',"pane":true', ',"pane":null', ',"pane":40', ',"pane":[]',
		',"pane":"x50b","label":"external"'] {
		tile := parse_json('{"id":"metric:alpha:agents","size":"small"${extra}}')!
		if _ := save(root, user, cards, response(0, 'paper', [base, tile]).as_map()) {
			assert false, 'Mixed, invalid or unknown pane fields accepted'
		}
	}
	if _ := save(root, user, cards, response(0, 'paper', [base]).as_map()) {
		assert false, 'Missing sibling accepted'
	}
	assert !os.exists(root)
}

fn test_split_depth_and_every_permitted_ratio() ! {
	visible := {
		'a': true
		'b': true
	}
	for axis in ['x', 'y', 'z'] {
		for ratio in 0 .. 100 {
			token := axis + '${ratio:02d}'
			paths := {
				'a': token + 'a'
				'b': token + 'b'
			}
			allowed := axis != 'z' && ratio >= 10 && ratio <= 90 && ratio % 5 == 0
			if projected := pane_paths(paths, visible) {
				assert allowed && projected == paths, token
			} else {
				assert !allowed, token
			}
		}
	}
	for depth in [12, 13] {
		mut paths := map[string]string{}
		mut all := map[string]bool{}
		for i in 0 .. depth {
			paths[i.str()] = 'x50a'.repeat(i) + 'x50b'
			all[i.str()] = true
		}
		paths['last'] = 'x50a'.repeat(depth)
		all['last'] = true
		if depth == 12 {
			assert pane_paths(paths, all)! == paths
			assert pane_paths(paths, {
				'last': true
			})! == {
				'last': ''
			}
		} else if _ := pane_paths(paths, all) {
			assert false, 'Exceeded maximum split depth'
		}
	}
}
