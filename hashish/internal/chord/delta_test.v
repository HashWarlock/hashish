module chord

import hashish.internal.model { encode, parse_json, sha }
import json2
import os
import rand

fn wire(text string) ![]json2.Any {
	return parse_json(text)!.as_array()
}

fn test_apply_pi_wire_immutable() ! {
	base := parse_json('{"s":"😀hi","l":[1,2,3]}')!
	ops := wire('[["#",0,["s"]],["t",0,2],["a","!"],["m",["l"],[2,0,1]],["p",1,1,[9,8]],["d",["l",0]],["s",["l",3],7],["a",0,"?"]]')!
	assert encode(apply_delta(base, ops)!) == '{"s":"hi!?","l":[9,8,2,7]}'
	assert encode(base) == '{"s":"😀hi","l":[1,2,3]}'
	assert encode(apply_delta(base, wire('[["r",[1,2]],["p",[],1,0,[3]],["m",[1,2,0]]]')!)!) == '[3,2,1]'
}

fn test_delta_numeric_property_keys_match_pi_and_preserve_literal_strings() ! {
	// Pi applies numeric object segments as JavaScript property keys. Raw
	// JSON preserves a negative zero until the property lookup takes place.
	base := parse_json('{"0":"zero","-0":"literal","1":"one","nested":{"0":["a"]}}')!
	for n in ['-0', '-0.0', '-0e10', '0', '0.0'] {
		ops := wire('[["s",[' + n + '],"set"],["a",["-0"],"!"],["a",["nested",' + n + ',-0],"b"]]')!
		assert apply_delta(base, ops)! == parse_json('{"0":"set","1":"one","-0":"literal!","nested":{"0":["ab"]}}')!
	}
	edits := wire('[["#",0,[-0]],["t",0,1],["a","!"],["s",[1e0],"positive"],["d",["-0"]]]')!
	assert encode(apply_delta(base, edits)!) == '{"0":"ero!","1":"positive","nested":{"0":["a"]}}'
	assert apply_delta(base, wire('[["d",[-0]]]')!)! == parse_json('{"1":"one","-0":"literal","nested":{"0":["a"]}}')!
	assert encode(base) == '{"0":"zero","-0":"literal","1":"one","nested":{"0":["a"]}}'
	if _ := apply_delta(base, wire('[["d",["nested",0,"-0"]]]')!) { assert false }
}

fn test_fail_closed_on_unsafe_or_ambiguous_delta() ! {
	base := parse_json('{"s":"😀hi","l":[1,2,3]}')!
	for text in [
		'[["s",["s"],1],["s",["__proto__"],0]]',
		'[["d",["prototype"]]]',
		'[["s",["constructor"],0]]',
		'[["a","!"]]',
		'[["s",[],0]]',
		'[["s",["l",4],0]]',
		'[["s",["l","0"],0]]',
		'[["d",["l",-1]]]',
		'[["t",["s"],1]]',
		'[["t",["s"],0.1]]',
		'[["p",["l"],1,0,1]]',
		'[["m",["l"],[0,2,2]]]',
		'[["m",["l"],[0,1]]]',
		'[["#",0,["s"]],["r",{}],["s",0,0]]',
		'[["s",0,1]]',
		'[["d",1,2]]',
		'[["?"]]',
		'[[]]',
		'[null]',
		'[["s",["missing","s"],1]]',
	] {
		if _ := apply_delta(base, wire(text)!) {
			assert false, text
		}
		assert encode(base) == '{"s":"😀hi","l":[1,2,3]}'
	}
}

fn test_replay_pi_deltas_across_pages() ! {
	root := os.join_path(os.temp_dir(), 'chord-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	for i, text in ['{"text":"😀hello world","items":[1,2]}',
		'{"text":"😀hello world!","items":[1,2]}', '{"text":"hello world!","items":[1,2]}',
		'{"text":"hello world!","items":[1,3,2]}',
		'{"text":"hello world!","items":[1,3,2],"prototype":0}', 'null'] {
		commit(root, 'product', 'room', i, i.str(), sha(text), {
			'doc': parse_json(text)!
		}, [])!
	}
	commit(root, 'product', 'room', 6, 'hide', sha('hide'), {
		'private': json2.Any('secret')
	}, [])!
	commit(root, 'product', 'room', 7, 'clear', sha('clear'), {}, ['doc'])!
	mut replica := parse_json('{}')!
	for since in [0, 2, 4, 6] {
		page_ops := watch_delta(root, 'product', 'room', 'doc', since, 2)!
		assert page_ops.len == 2
		for delta in page_ops {
			replica = apply_delta(replica, delta.ops)!
			assert replica == projection(at(root, 'product', 'room', delta.revision)!.docs, 'doc')
			if delta.revision == 2 {
				assert encode(delta.ops) == '[["a",["value","text"],"!"]]'
			}
			if delta.revision == 3 {
				assert encode(delta.ops) == '[["t",["value","text"],2]]'
			}
			if delta.revision == 4 {
				assert encode(delta.ops) == '[["p",["value","items"],1,0,[3]]]'
			}
			if delta.revision == 7 {
				assert delta.ops.len == 0
			}
		}
	}
	assert encode(replica) == '{}'
	assert watch_delta(root, 'elsewhere', 'room', 'doc', 0, 2)!.len == 0
}

// Fixtures adapted from earendil-works/pi@24110871cb139a4a4cfb77fcec32cc6ceb147708
// packages/chord/test/{delta-diff,delta}.test.ts (MIT, docs/vroom/PI-LICENSE).
// Node 24 ran packages/chord/src/delta/index.ts directly. Cases 1–9 use
// encoder().encode(diffRevisions(before, after)). Every expected result
// or rejection came from applyImmutable(before, decoder().decode(wire)).
// Pi also decoded and applied the V-generated projectionWire to
// {value:before}, producing {value:after}. Recheck both directions in
// Pi before changing these fixtures. CI only needs the local JSON.
fn test_pi_delta_reference_conformance() ! {
	fixtures := parse_json($embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-delta.json').to_string())!.as_array()
	assert fixtures.len == 24
	mut rejections := 0
	for raw in fixtures {
		fixture := raw.as_map()
		name := fixture['name']!.str()
		before := fixture['before']!
		original := encode(before)
		ops := fixture['wire']!.as_array()
		if 'reject' in fixture {
			if _ := apply_delta(before, ops) {
				assert false, name
			}
			rejections++
		} else {
			after := fixture['after']!
			actual := apply_delta(before, ops) or { return error('${name}: ${err}') }
			assert actual == after, name
			// The V producer may choose a different sequence of tuples.
			// Replay its document projection to the same reference value.
			start := json2.Any({
				'value': before
			})
			end := json2.Any({
				'value': after
			})
			generated := difference(start, end)
			assert encode(generated) == encode(fixture['projectionWire']!), name
			assert apply_delta(start, generated)! == end, name
		}
		assert encode(before) == original, name
	}
	assert rejections == 8
}

// Path IDs persist across pages. Short forms do not. A failed page cannot
// poison the next decode and a fresh reader can start at any replacement.
fn test_pi_stream_dictionary_replay_and_restart() ! {
	mut sender := DeltaEncoder{}
	mut receiver := DeltaDecoder{}
	mut state := parse_json('{"s":""}')!
	for data in [
		['[["a",["s"],"a"],["a",["s"],"b"]]', '[["a",["s"],"a"],["a","b"]]'],
		['[["a",["s"],"c"]]', '[["#",0,["s"]],["a",0,"c"]]'],
		['[["a",["s"],"d"]]', '[["a",0,"d"]]'],
	] {
		ops := sender.batch(wire(data[0])!)!
		assert encode(ops) == data[1]
		state = receiver.apply(state, ops)!
	}
	assert encode(state) == '{"s":"abcd"}'
	if _ := receiver.apply(state, wire('[["a","e"]]')!) { assert false }
	if _ := receiver.apply(state, wire('[["#",0,["missing"]],["a",0,"e"]]')!) { assert false }
	assert encode(receiver.apply(state, wire('[["a",0,"e"]]')!)!) == '{"s":"abcde"}'
	if _ := sender.batch(wire('[["r",{}],["unknown",[]]]')!) { assert false }
	assert encode(sender.batch(wire('[["a",["s"],"x"]]')!)!) == '[["a",0,"x"]]'
	restart := sender.batch(wire('[["r",{"s":"new"}],["a",["s"],"!"]]')!)!
	assert encode(restart) == '[["r",{"s":"new"}],["a",["s"],"!"]]'
	state = receiver.apply(state, restart)!
	assert state == apply_delta(json2.Any(json2.null), restart)!
	if _ := receiver.apply(state, wire('[["a",0,"x"]]')!) { assert false }
}

fn test_delta_encoder_keeps_nested_arguments_and_distinct_paths() ! {
	mut sender := DeltaEncoder{}
	mut receiver := DeltaDecoder{}
	mut base := parse_json('{"items":[0,1],"k":false}')!
	canonical := wire('[["p",["items"],1,0,[4,5]],["m",["items"],[3,2,1,0]],["s",["k"],true],["d",["k"]]]')!
	encoded := sender.batch(canonical)!
	assert encode(encoded) == '[["p",["items"],1,0,[4,5]],["m",[3,2,1,0]],["s",["k"],true],["d"]]'
	base = receiver.apply(base, encoded)!
	assert encode(base) == '{"items":[1,5,4,0]}'
	assert encode(sender.batch(wire('[["s",["k"],null]]')!)!) == '[["#",0,["k"]],["s",0,null]]'
}
