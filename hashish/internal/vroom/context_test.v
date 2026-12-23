module vroom

import hashish.internal.model { Edge, Graph, Node, digest, encode, field, parse_json, sha, str_field, string_list }
import json2

fn sample_room() !map[string]json2.Any {
	return parse_json('{"id":"room","product":"shop","revision":6,"resetRevision":0,"pins":[],
		"entries":[{"action":"message","message":"parent","revision":3,"inherited":true,"sourceId":"parent"},
		{"action":"create","revision":1},{"action":"message","message":"local","revision":2},
		{"action":"reset","revision":3},{"action":"message","message":"after","revision":4},
		{"action":"claim","revision":5},{"action":"complete","revision":6}]}')!.as_map()
}

fn sample_graph() !Graph {
	return Graph{
		nodes: [
			Node{id:'product:shop', kind:'product', hash:sha('shop'), title:'Shop', data:json2.Any('Catalog')},
			Node{id:'component:app', kind:'component', hash:sha('app'), title:'Store', data:json2.Any('Evidence')},
			Node{id:'component:hidden', kind:'component', hash:sha('hidden'), title:'Hidden', data:json2.Any('Unrelated')},
			Node{id:'comment:approved', kind:'comment', hash:sha('comment'), title:'Reviewed',
				data:parse_json('{"target":"component:app","message":"Related discussion"}')!},
			Node{id:'rule:ownership', kind:'rule', hash:sha('control'), title:'Control', data:json2.Any('Rule')},
		]
		edges:[Edge{'product:shop','contains','component:hidden'}]
	}
}

fn test_only_current_pins_reviews_and_active_messages_enter_room_packet() ! {
	graph := sample_graph()!
	mut room := sample_room()!
	room['resetRevision'] = 3
	pin := json2.Any({'target':json2.Any('component:app'), 'hash':sha('app')})
	validate_target(graph, pin.as_map())!
	room['pins'] = [pin]
	first := packet(graph,room,32768)!.as_map()
	assert field(first,'rules').as_array().len == 1
	evidence := field(first,'evidence').as_array()
	assert evidence.map(str_field(it.as_map(),'id')) == ['product:shop','component:app','comment:approved']
	assert !encode(first).contains('Unrelated')
	notes := field(first,'entries').as_array()
	assert notes.len == 1 && str_field(notes[0].as_map(),'message') == 'after'
	assert str_field(notes[0].as_map(),'trust') == 'untrusted'
	assert field(first,'bytes').int() == encode(first).len
	mut content := first.clone()
	content.delete('bytes')
	content.delete('digest')
	assert str_field(first,'digest') == digest(content)
	mut stale := pin.as_map().clone()
	stale['hash'] = sha('old')
	if _ := validate_target(graph,stale) { assert false }
	room['pins'] = [json2.Any(stale)]
	second := packet(graph,room,32768)!.as_map()
	assert string_list(second,'stale') == ['component:app']
	assert field(second,'evidence').as_array().len == 1
	assert !encode(second).contains('Related discussion')
	assert str_field(second,'digest') != str_field(first,'digest')
}

fn test_packet_charges_escaped_bytes_and_keeps_newest_suffix() ! {
	mut room := sample_room()!
	graph := sample_graph()!
	mut entries := []json2.Any{}
	for i in 1 .. 201 {
		entries << json2.Any({
			'action': json2.Any('message')
			'message': '📦 "荷物"\n'.repeat(12)
			'revision': i
		})
	}
	room['entries'] = entries
	room['revision'] = 200
	for limit in [2048, 4096, 16384, 65536] {
		out := packet(graph,room,limit)!.as_map()
		assert out == packet(graph,room,limit)!.as_map()
		if limit <= 4096 {
			mut suffix := room.clone()
			suffix['entries'] = entries[180..].clone()
			suffix['omittedEntries'] = 180
			assert packet(graph, suffix, limit)!.as_map() == out
		}
		assert encode(out).len <= limit
		kept := field(out,'entries').as_array()
		assert kept.len + field(out,'omittedEntries').int() == 200
		assert field(kept.last().as_map(),'revision').int() == 200
	}
	if _ := packet(graph,room,2047) { assert false }
	if _ := packet(Graph{},room,4096) { assert false }
}
