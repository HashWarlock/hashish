module dashboard

import hashish.internal.model { field, str_field, parse_json, string_list }
import json2
import math
import time

fn pane_trace() !map[string]json2.Any {
	trace := parse_json($embed_file('@VMODROOT/hashish/internal/dashboard/testdata/pi-pane-tree.json').to_string())!.as_map()
	assert str_field(trace, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return trace
}

fn compare_tree(got PaneNode, expected PaneNode, at string) {
	assert got.axis == expected.axis, at
	assert got.group == expected.group, at
	assert got.tabs == expected.tabs, at
	assert got.active == expected.active, at
	assert got.pending == expected.pending, at
	assert got.zoomed == expected.zoomed, at
	assert got.children.len == expected.children.len, at
	assert got.sizes.len == expected.sizes.len, at
	for i, child in got.children {
		assert math.abs(got.sizes[i] - expected.sizes[i]) < 1e-10, at
		compare_tree(child, expected.children[i], at)
	}
}

fn test_pinned_pane_trees_and_navigation() ! {
	steps := field(pane_trace()!, 'steps').as_array()
	assert steps.len == 190
	mut n := initial_panes()
	mut contacts := 0
	mut samples := []i64{}
	for i, item in steps {
		row := item.as_map()
		edit := field(row, 'edit')
		label := 'edit ' + i.str() + ' ' + str_field(edit.as_map(), 'kind')
		mut out := PaneOutcome{ tree: n }
		if str_field(edit.as_map(), 'kind') == 'filter' {
			mut allowed := map[string]bool{}
			for id in string_list(edit.as_map(), 'allowed') { allowed[id] = true }
			out = PaneOutcome{ tree: n.visible_tree(allowed) }
		} else {
			command := decode_edit(edit) or { return error(label + ' command ' + err.msg()) }
			fresh := str_field(row, 'fresh')
			clock := time.new_stopwatch()
			out = n.edit(command, fresh)
			samples << clock.elapsed().nanoseconds()
		}
		n = out.tree
		mut reader := PaneReader{}
		expected := reader.parse(field(row, 'tree'), 0) or { return error(label + ' expected tree ' + err.msg()) }
		compare_tree(n, expected, label)
		assert out.focus == str_field(row, 'focus'), label
		assert out.replaced == str_field(row, 'replaced'), label
		for value in field(row, 'neighbours').as_array() {
			test := value.as_map()
			expected_ids := string_list(test, 'ids')
			for j, dir in ['left', 'right', 'up', 'down'] {
				found := n.neighbour(str_field(test, 'pane'), dir) or { PaneNode{} }
				assert found.group == expected_ids[j], label + ' ' + dir
				contacts++
			}
		}
	}
	assert contacts == 2232 && samples.len == 189
	println(json2.encode({
		'edit_ns': samples
	}))
}

fn test_pinned_tree_recovery_and_resize() ! {
	data := pane_trace()!
	reads := field(data, 'reads').as_array()
	assert reads.len == 15
	for i, item in reads {
		row := item.as_map()
		wanted := field(row, 'result')
		state := parse_panes(field(row, 'raw')) or {
			assert wanted is json2.Null
			continue
		}
		assert wanted !is json2.Null
		mut reader := PaneReader{}
		compare_tree(state, reader.parse(wanted, 0)!, i.str())
	}
	pairs := field(data, 'pairs').as_array()
	assert pairs.len == 35
	for value in pairs {
		row := value.as_map()
		a, b := field(row, 'a').f64(), field(row, 'b').f64()
		x, y := resized_pair(a, b, field(row, 'delta').f64())
		assert math.abs(x / (x + y) - field(row, 'share').f64()) < 1e-10
		assert x + 1e-10 >= field(row, 'min').f64() && x <= field(row, 'max').f64() + 1e-10
	}
}
