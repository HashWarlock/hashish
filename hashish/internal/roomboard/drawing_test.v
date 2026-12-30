module roomboard

import hashish.internal.dashboard
import hashish.internal.model { field, parse_json, str_field, string_list }
import json2
import math
import os
import rand

fn drawing_fixture() !map[string]json2.Any {
	text := $embed_file('@VMODROOT/hashish/internal/roomboard/testdata/pi-board-drawing.json').to_string()
	data := parse_json(text)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert field(data, 'cases').as_array().len == 13
	return data
}

fn same_value(a json2.Any, b json2.Any) {
	match b {
		map[string]json2.Any {
			assert a is map[string]json2.Any
			assert a.as_map().len == b.as_map().len
			for k, v in b.as_map() {
				assert k in a.as_map()
				same_value(field(a.as_map(), k), v)
			}
		}
		[]json2.Any {
			assert a is []json2.Any
			assert a.as_array().len == b.as_array().len
			for i, x in b.as_array() { same_value(a.as_array()[i], x) }
		}
		string, bool, json2.Null {
			assert a.json_str() == b.json_str()
		}
		else {
			n := number(a, -1e8, 1e8) or { panic('expected number') }
			assert math.abs(n - b.f64()) < 1e-8, 'got ${n}, expected ${b}'
		}
	}
}

fn test_pi_drawn_and_font() ! {
	data := drawing_fixture()!
	glyphs := field(data, 'glyphs').as_map()
	assert glyphs.len == 98
	for ch, want in glyphs {
		g := glyph(ch.runes()[0])
		assert '[${g.advance},' + json2.encode(g.strokes) + ']' == want.str(), ch
	}
	cases := field(data, 'items').as_array()
	assert cases.len == 12
	for c in cases {
		input := field(c.as_map(), 'input')
		want := field(c.as_map(), 'output')
		id := str_field(want.as_map(), 'id')
		item := new_item(input, id)!
		same_value(item, want)
		mut record := item.as_map().clone()
		record['author'] = {
			'kind': json2.Any('server')
		}
		record['z'] = 0
		same_value(shown(record)!, field(c.as_map(), 'shown'))
	}
	arg := field(cases[0].as_map(), 'input')
	a := draw(arg)!
	b := draw(arg)!
	assert str_field(a.as_map(), 'id') != str_field(b.as_map(), 'id')
	for bad in [
		'{"kind":"rect","x":1,"w":10,"h":10}',
		'{"kind":"pencil","points":[1,1,1]}',
		'{"kind":"pencil","points":[1,1,1,1,1]}',
		'{"kind":"line","x1":1,"y1":3,"x2":2,"y2":3,"rotation":2}',
		'{"kind":"line","x1":1,"y1":3,"x2":2,"y2":3,"id":"foreign"}',
		'{"kind":"text","text":"A","size":-3,"x":0,"y":0}',
		'{"kind":"text","text":"A","width":null,"x":0,"y":0}',
		'{"kind":"ellipse","x":0,"y":0,"w":1,"h":1,"color":"invisible"}',
	] {
		if _ := draw(parse_json(bad)!) {
			assert false, bad
		}
	}
}

fn test_pi_tool_call_cards() ! {
	cards := field(drawing_fixture()!, 'tools').as_array()
	assert cards.len == 7
	for c in cards {
		input := field(c.as_map(), 'input')
		answer := field(c.as_map(), 'answer')
		if str_field(c.as_map(), 'fn') == 'countOf' {
			if n := card_count(input) {
				assert n == answer.int()
			} else {
				assert answer is json2.Null
			}
		} else {
			if id := card_board(input) {
				assert id == answer.str()
			} else {
				assert answer is json2.Null
			}
		}
	}
}

fn fixture_access(_ Scope) Grant {
	return Grant{ generation: 1, draw: true, make: true }
}

fn test_pi_robustness_and_frame_bounds() ! {
	edge := field(drawing_fixture()!, 'edge').as_array()
	assert edge.len == 10
	root := os.join_path(os.temp_dir(), 'board-edge-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut stack := []Gesture{}
	for entry in edge {
		e := entry.as_map()
		match str_field(e, 'op') {
			'applied' {
				s := Scope{ product: 'sales', room: rand.uuid_v4(), board: rand.uuid_v4(), principal: 'sha256:' + 'a'.repeat(64), kind: 'server' }
				b := open(root, s, true, fixture_access)!
				defer { b.close() }
				adds := string_list(e, 'ids')
				for id in adds {
					item := new_item(parse_json('{"kind":"rect","x":0,"y":0,"w":10,"h":10}')!, id)!
					b.edit('add', [item], -1)!
				}
				kind := str_field(e, 'kind')
				mut args := []json2.Any{}
				for id in string_list(e, 'asked') {
					if kind == 'change' {
						args << json2.Any({
							'item': json2.Any(id)
							'text': 'y'
						})
					} else {
						args << json2.Any(id)
					}
				}
				result := b.edit(kind, args, -1)!
				want := string_list(e, 'keep')
				assert result.ids == want
				if want.len > 0 {
					assert b.undo(-1)!.ids == want
				} else {
					assert b.state.history.done.len == 0
				}
			}
			'stack' {
				n := field(e, 'coords').int()
				mut parts := []Part{}
				for i in 0 .. field(e, 'count').int() {
					id := if n > 0 { 'p' + i.str() } else { 's' }
					mut item := new_item(parse_json('{"kind":"rect","x":0,"y":0,"w":1,"h":1}')!, id)!.as_map().clone()
					if n > 0 {
						mut coords := []json2.Any{}
						for j in 0 .. n { coords << json2.Any(f64(j % 97) / 97) }
						item['body'] = {
							'kind':   json2.Any('pencil')
							'points': coords
						}
					}
					parts << Part{id, i, json2.encode(item), ''}
				}
				append_entry(mut stack, gesture(if n > 0 { 3 } else { 1 }, parts))
				assert stack.len == field(e, 'kept').int()
				assert stack[0].parts[0].id == str_field(e, 'first')
			}
			'hit' {
				item := field(e, 'item').as_map()
				target := dashboard.BoardShape{ box: box(item)!, kind: str_field(field(item, 'body').as_map(), 'kind') }
				p := field(e, 'p').as_array()
				hit := target.touches(p[0].f64(), p[1].f64(), field(e, 't').f64())!
				assert hit == field(e, 'hit').bool()
			}
			'region' {
				r := region(field(e, 'rows').as_array())!
				same_value({
					'x': json2.Any(r.x)
					'y': r.y
					'w': r.w
					'h': r.h
				}, field(e, 'rect'))
			}
			else {
				assert false
			}
		}
	}
}
