module dashboard

import hashish.internal.model { field, parse_json, str_field, string_list }
import json2
import math
import time

// Unpack the generator's interned nodes without running the parser under
// test on the expected answers. Children always precede their parents.
fn fixture_nodes(values []json2.Any) []PaneNode {
	mut nodes := []PaneNode{}
	for item in values {
		obj := item.as_map()
		mut children := []PaneNode{}
		mut sizes := []f64{}
		if 'children' in obj {
			for ref in field(obj, 'children').as_array() {
				children << nodes[ref.int()]
			}
			sizes = field(obj, 'sizes').as_array().map(it.f64())
		}
		nodes << PaneNode{
			group:    str_field(obj, 'paneGroup')
			tabs:     string_list(obj, 'tabs')
			active:   str_field(obj, 'active')
			pending:  str_field(obj, 'pending')
			zoomed:   field(obj, 'zoomed') == json2.Any(true)
			axis:     str_field(obj, 'direction')
			children: children
			sizes:    sizes
		}
	}
	return nodes
}

fn check_layout_node(got PaneNode, expected PaneNode, label string) {
	assert got.group == expected.group, label
	assert got.tabs == expected.tabs, label
	assert got.active == expected.active, label
	assert got.pending == expected.pending, label
	assert got.zoomed == expected.zoomed, label
	assert got.axis == expected.axis, label
	assert got.children.len == expected.children.len, label
	assert got.sizes.len == expected.sizes.len, label
	for i, child in got.children {
		// A small *absolute* tolerance can miss a collapsed pane at 2^-55.
		assert got.sizes[i] > 0, label
		assert math.abs(got.sizes[i] / expected.sizes[i] - 1.0) < 1e-12, label
		check_layout_node(child, expected.children[i], label)
	}
}

fn check_pane_call(row map[string]json2.Any, nodes []PaneNode, label string) ! {
	name := str_field(row, 'name')
	after := field(row, 'after').int()
	if name == 'splitRange' || name == 'pairShare' {
		a, b := field(row, 'a').f64(), field(row, 'b').f64()
		if name == 'pairShare' {
			x, y := resized_pair(a, b, field(row, 'delta').f64())
			assert x > 0 && y > 0, label
			assert math.abs(x / (x + y) - field(row, 'share').f64()) < 1e-14, label
		} else {
			lo, hi := divider_bounds(a, b)
			assert lo == field(row, 'min').f64() && lo == field(row, 'least').f64(), label
			assert hi == field(row, 'max').f64(), label
			assert (hi <= lo) == field(row, 'fixed').bool(), label
		}
		return
	}
	if name == 'paneTree' {
		check_layout_node(tab_group(string_list(row, 'tabs')), nodes[after], label)
		return
	}
	if name == 'parsePaneTree' {
		mut reader := PaneReader{ max_tabs: 56 }
		got := reader.read(field(row, 'raw')) or {
			assert after == -1, label
			return
		}
		assert after >= 0, label
		check_layout_node(got, nodes[after], label)
		return
	}
	tree := nodes[field(row, 'before').int()]
	pane := str_field(row, 'pane')
	match name {
		'groupsOf' {
			expected := field(row, 'groups').as_array()
			got := tree.groups()
			assert got.len == expected.len, label
			for i, item in got {
				check_layout_node(item, nodes[expected[i].int()], label)
			}
		}
		'panesOf' { assert tree.order() == string_list(row, 'order'), label }
		'groupOf', 'neighbourOf', 'zoomedGroup', 'keepPanes' {
			got := match name {
				'groupOf' { tree.containing(pane) or { PaneNode{} } }
				'neighbourOf' {
					tree.neighbour(pane, str_field(row, 'direction')) or { PaneNode{} }
				}
				'zoomedGroup' {
					found := tree.groups().filter(it.zoomed)
					assert found.len <= 1, label
					found[0] or { PaneNode{} }
				}
				else { tree.visible_tree(tab_set(string_list(row, 'allowed'))) }
			}
			if after < 0 {
				assert got.order().len == 0, label
			} else {
				check_layout_node(got, nodes[after], label)
			}
		}
		else {
			raw := field(row, 'edit')
			closed := string_list(raw.as_map(), 'closed')
			// The large band exercises Pi's pure close algorithm. No HTTP
			// command or persisted layout may exceed the host limit of 48.
			edit := if closed.len > 48 {
				assert closed.len == 1999 && tree.tabs.len == 2000, label
				PaneEdit{ op: 'close', closed: closed }
			} else {
				decode_edit(raw)!
			}
			got := tree.edit(edit, str_field(row, 'fresh'))
			check_layout_node(got.tree, nodes[after], label)
			assert got.replaced == str_field(row, 'replaced'), label
			assert got.focus == str_field(row, 'focus'), label
		}
	}
}

fn test_pinned_tree_case_calls() ! {
	trace := parse_json($embed_file('@VMODROOT/hashish/internal/dashboard/testdata/pi-pane-cases.json').to_string())!.as_map()
	assert str_field(trace, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	nodes := fixture_nodes(field(trace, 'nodes').as_array())
	cases := field(trace, 'cases').as_array()
	assert cases.len == 43
	mut total := 0
	mut last := 0
	mut times := []i64{}
	for item in cases {
		test := item.as_map()
		line := field(test, 'line').int()
		assert line > last
		last = line
		calls := field(test, 'calls').as_array()
		assert calls.len > 0
		clock := time.new_stopwatch()
		for i, call in calls {
			at := 'tree.test.ts:' + line.str() + ' #' + i.str() + ' ' + str_field(call.as_map(), 'name')
			check_pane_call(call.as_map(), nodes, at)!
			total++
		}
		times << clock.elapsed().nanoseconds()
	}
	assert total == 548
	println(json2.encode({ 'case_ns': times }))
}

fn test_pinned_command_edits_preserve_private_tabs_and_late_arrivals() ! {
	trace := parse_json($embed_file('@VMODROOT/hashish/internal/dashboard/testdata/pi-pane-controls.json').to_string())!.as_map()
	assert str_field(trace, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	rows := field(trace, 'operations').as_array()
	assert rows.len == 4
	for i, entry in rows {
		row := entry.as_map()
		before := parse_panes(field(row, 'before'))!
		command := decode_edit(field(row, 'edit'))!
		changed := before.edit(command, 'unused').tree
		label := command.op + ' #' + i.str()
		assert 'h' in changed.order()
		assert ('p4' in changed.order()) == (i == 3)
		check_layout_node(changed, parse_panes(field(row, 'after'))!, label)
		view := changed.visible_tree(tab_set(['p1', 'p2', 'p3', 'p4']))
		assert 'h' !in view.order()
		check_layout_node(view, parse_panes(field(row, 'view'))!, label)
	}
}
