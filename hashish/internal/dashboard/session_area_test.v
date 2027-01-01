module dashboard

import hashish.internal.model { field, parse_json, str_field }
import json2
import math
import time

// Compare directly with the recorded answer. Parsing the expectation
// with the implementation under test would hide normalization mistakes.
fn assert_area_value(actual json2.Any, expected json2.Any, where string) {
	match expected {
		map[string]json2.Any {
			assert actual is map[string]json2.Any, where
			data := actual.as_map()
			assert data.len == expected.len, where
			for name, value in expected {
				assert name in data, where
				assert_area_value(field(data, name), value, where + '.' + name)
			}
		}
		[]json2.Any {
			assert actual is []json2.Any, where
			data := actual.as_array()
			assert data.len == expected.len, where
			for i, value in expected { assert_area_value(data[i], value, where + '[' + i.str() + ']') }
		}
		f64, f32 {
			assert math.abs(actual.f64() - expected.f64()) < 1e-10, where
		}
		else { assert model.encode(actual) == model.encode(expected), where }
	}
}

fn test_upstream_coding_area_snapshots() ! {
	data := parse_json($embed_file('@VMODROOT/hashish/internal/dashboard/testdata/pi-coding-area.json').to_string())!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert field(data, 'cases').as_array().len == 33
	assert field(data, 'pinned').int() == 114
	grids := field(data, 'grids').as_array()
	steps := field(data, 'steps').as_array()
	assert steps.len == 123
	assert_area_value(new_area().snapshot(), grids[0], 'initial')
	for i, raw in steps {
		step := raw.as_map()
		input := grids[field(step, 'input').int()]
		output := field(step, 'output').int()
		cmd := field(step, 'command')
		where := 'step ' + i.str() + ' ' + model.encode(cmd)
		if output < 0 {
			if _ := read_area(input) { assert false, where }
			continue
		}
		before := read_area(input)!
		if str_field(cmd.as_map(), 'kind') == 'parse' {
			assert_area_value(before.snapshot(), grids[output], where)
			continue
		}
		original := before.snapshot()
		after, focus := before.changed(cmd, str_field(step, 'fresh')) or { return error(where) }
		after.checked()!
		assert focus == str_field(step, 'focus'), where
		assert_area_value(after.snapshot(), grids[output], where)
		assert_area_value(before.snapshot(), original, 'original ' + where)
		if field(step, 'same').bool() { assert before == after, where }
	}
}

fn test_area_segment_identity_and_legacy_records() ! {
	one := AreaView{'part', 'file', 'each', ['a/b']}
	two := AreaView{'part', 'file', 'each', ['a', 'b']}
	assert one.pane() == 'side:file/a%2Fb'
	assert two.pane() == 'side:file/a/b'
	assert one.pane() != two.pane()
	assert area_segment('∆') == '%E2%88%86'
	for bad in ['null', '{}', '{"tree":{},"views":{}}',
		'{"tree":{"kind":"group","paneGroup":"a","tabs":["transcript","transcript"]},"views":{}}'] {
		if _ := read_area(parse_json(bad)!) { assert false, bad }
	}
}

fn area_open_thing(name string) json2.Any {
	return {
		'kind': json2.Any('open')
		'view': json2.Any({'kind': json2.Any('thing'), 'thing': json2.Any(name), 'piece': json2.Any([]json2.Any{})})
		'focus': json2.Any(true)
	}
}

fn test_area_limits_authorization_and_reserved_panes() ! {
	mut grid := new_area()
	for i in 0 .. 47 {
		next, _ := grid.change_area(area_open_thing('tab-' + i.str()))!
		grid = next
	}
	assert grid.tree.order().len == 48
	if _, _ := grid.change_area(area_open_thing('too-many')) { assert false }
	visible, complete := grid.project_area(fn (view json2.Any) bool {
		return str_field(view.as_map(), 'thing') == 'tab-2'
	})
	assert !complete
	assert visible.tree.order() == ['transcript', 'thing:tab-2']
	assert !model.encode(visible.snapshot()).contains('tab-11')
	assert grid.tree.order().len == 48
	for text in ['{"kind":"arrange","edit":{"kind":"mark","pane":"transcript"}}',
		'{"kind":"open","view":{"kind":"thing","thing":"id","piece":[1]},"focus":true}',
		'{"kind":"open","view":{"kind":"thing","thing":"id","piece":[]},"focus":"true"}',
		'{"kind":"open","view":{"kind":"thing","thing":"id","piece":[]},"placement":"unknown","focus":true}',
		'{"kind":"parse","tree":{},"views":{}}'] {
		if _, _ := new_area().change_area(parse_json(text)!) { assert false, text }
	}
}

fn test_area_round_trip_timings() ! {
	mut area := new_area()
	for i in 0 .. 15 {
		after, _ := area.change_area(area_open_thing('tab-' + i.str()))!
		area = after
	}
	stored := model.encode(area.snapshot())
	cmd := parse_json('{"kind":"focus","view":{"kind":"thing","thing":"tab-1","piece":[]}}')!
	mut ns := []i64{}
	for i in 0 .. 102 {
		mut timer := time.new_stopwatch()
		before := read_area(parse_json(stored)!)!
		next, _ := before.change_area(cmd)!
		saved := model.encode(next.snapshot())
		duration := timer.elapsed().nanoseconds()
		assert saved.len > 0 && next.recent == ['thing:tab-1']
		if i != 0 { ns << duration }
	}
	println('Area load, focus and encode for 16 tabs in ns ' + json2.encode(ns))
}

fn test_replay_original_react_area_interactions() ! {
	data := parse_json($embed_file('@VMODROOT/hashish/internal/dashboard/testdata/pi-coding-moves.json').to_string())!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert field(data, 'cases').as_array().len == 5
	steps := field(data, 'steps').as_array()
	assert steps.len == 11
	for i, raw in steps {
		row := raw.as_map()
		initial := read_area(field(row, 'input'))!
		command := field(row, 'command').as_map()
		result := initial.navigate(command, str_field(row, 'fresh'))!
		assert result.focus == str_field(row, 'focus'), i.str()
		assert result.history == str_field(row, 'history'), i.str()
		assert result.route == model.string_list(row, 'route'), i.str()
		assert_area_value(result.grid.snapshot(), field(row, 'output'), 'gesture ' + i.str())
	}
}

fn test_explicit_navigation_rejects_stale_handles_and_keeps_background_updates_quiet() ! {
	grid, _ := new_area().change_area(area_open_thing('notes'))!
	quiet := grid.move_area(parse_json('{"kind":"navigate","focused":"transcript","narrow":false,"action":{"kind":"piece","pane":"thing:notes","piece":["draft"],"how":"replace"}}')!)!
	assert quiet.history == '' && quiet.focus == transcript_id
	assert quiet.grid.views['thing:notes'].piece == ['draft']
	press := quiet.grid.move_area(parse_json('{"kind":"navigate","focused":"transcript","narrow":false,"action":{"kind":"activate","pane":"thing:notes","by":"press"}}')!)!
	assert press.history == 'replace' && press.route == ['~thing', 'notes', 'draft']
	tab := press.grid.move_area(parse_json('{"kind":"navigate","focused":"thing:notes","narrow":true,"action":{"kind":"activate","pane":"transcript","by":"tab"}}')!)!
	assert tab.history == 'push' && tab.route.len == 0
	for cmd in ['{"kind":"navigate","focused":"missing","narrow":true,"action":{"kind":"seen","pane":"thing:notes"}}',
		'{"kind":"navigate","focused":"transcript","narrow":false,"action":{"kind":"activate","pane":"thing:unknown","by":"tab"}}',
		'{"kind":"navigate","focused":"transcript","narrow":"yes","action":{"kind":"close","closed":["thing:notes"]}}'] {
		if _ := grid.move_area(parse_json(cmd)!) { assert false, cmd }
	}
}
