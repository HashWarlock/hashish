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

fn test_packet_keeps_the_active_reset_message_as_untrusted_user_text() ! {
	mut room := sample_room()!
	graph := sample_graph()!
	room['entries'] = parse_json('[{"action":"reset","message":"Inherited","revision":3,"inherited":true,"sourceId":"parent"},
		{"action":"reset","message":"Prior","revision":2},
		{"action":"reset","message":"Continue","revision":3},
		{"action":"message","message":"Next","revision":4}]')!
	room['resetRevision'] = 3
	active := field(packet(graph, room, 32768)!.as_map(), 'entries').as_array()
	assert active.map(str_field(it.as_map(), 'message')) == ['Continue', 'Next']
	assert str_field(active[0].as_map(), 'role') == 'user'
	assert str_field(active[0].as_map(), 'trust') == 'untrusted'
	room['resetRevision'] = 5
	assert field(packet(graph, room, 32768)!.as_map(), 'entries').as_array().len == 0
	room['resetRevision'] = 0
	room['entries'] = field(room, 'entries').as_array()[..1].clone()
	inherited := field(packet(graph, room, 32768)!.as_map(), 'entries').as_array()
	assert inherited.len == 1 && str_field(inherited[0].as_map(), 'message') == 'Inherited'
	assert str_field(inherited[0].as_map(), 'sourceId') == 'parent'
	assert str_field(inherited[0].as_map(), 'trust') == 'untrusted'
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

fn test_packet_scans_only_included_evidence_and_rejects_credentials_without_echoing_them() ! {
	mut graph := sample_graph()!
	mut room := sample_room()!
	doc := Node{
		id: 'document:guide'
		kind: 'document'
		title: 'Guide'
		hash: sha('guide')
		data: parse_json('{"content":"Authorization: Bearer private-value"}')!
	}
	graph.nodes << doc
	// A document that is neither pinned nor projected must not block other work.
	assert !encode(packet(graph, room, 32768)!).contains('private-value')
	room['pins'] = [json2.Any({'target':json2.Any(doc.id), 'hash':doc.hash})]
	for content in [doc.data, json2.Any('Bearer private-value ' + 'text'.repeat(512)),
		parse_json('{"nested":[{"api_key":"private-value"}]}')!] {
		graph.nodes[graph.nodes.len - 1].data = content
		packet(graph, room, 32768) or {
			assert err.msg() == 'Vroom context may contain credentials'
			continue
		}
		assert false, 'Sensitive evidence reached a Vroom packet'
	}
}

fn test_packet_checks_rule_data_and_historical_turns() ! {
	mut graph := sample_graph()!
	mut room := sample_room()!
	// This statement from the bundled IETF pack is text about credentials.
	graph.nodes << Node{
		id: 'rule:ietf'
		kind: 'rule'
		title: 'Block exposure of likely bearer credentials in the selected page before projecting it into another node.'
	}
	assert field(packet(graph, room, 32768)!.as_map(), 'rules').as_array().len == 2
	graph.nodes << Node{id:'rule:local', kind:'rule', data:json2.Any('api_key=private-value')}
	if _ := packet(graph, room, 32768) { assert false, 'Sensitive rule data reached a Vroom packet' }
	room['entries'] = parse_json('[{"action":"respond","inherited":true,"revision":1,
		"message":"Bearer private-value"}]')!
	if _ := packet(sample_graph()!, room, 32768) { assert false, 'Sensitive history reached a Vroom packet' }
}

fn test_only_resolved_file_context_is_scanned_charged_and_bound_to_the_turn() ! {
	graph := sample_graph()!
	mut room := sample_room()!
	plain := packet(graph, room, 32768)!
	content := '📦 "荷物"'.repeat(200)
	first := json2.Any({
		'path': json2.Any('plan/outcome.md')
		'content': content
		'bytes': content.len
		'lines': 1
		'truncated': false
		'trust': 'untrusted'
		'digest': sha(content)
		'revision': 6
	})
	second := parse_json('{"path":"plan/second.md","content":"Second","trust":"untrusted"}')!
	files := [first, second]
	room['attachments'] = files
	assert encode(packet(graph, room, 32768)!) == encode(plain)
	out := packet_with_attachments(graph, room, 32768, files)!.as_map()
	assert encode(field(out, 'attachments')) == encode(files)
	assert field(out, 'bytes').int() == encode(out).len
	assert encode(out) == encode(packet_with_attachments(graph, room, 32768, files)!)
	assert field(out, 'digest') != field(plain.as_map(), 'digest')
	reversed := packet_with_attachments(graph, room, 32768, [second, first])!
	assert field(out, 'digest') != field(reversed.as_map(), 'digest')
	if _ := packet_with_attachments(graph, room, 2048, files) {
		assert false, 'A file cannot be silently omitted to make room'
	}
	if _ := packet_with_attachments(graph, room, 32768, []json2.Any{len: 5, init: first}) {
		assert false, 'Too many files'
	}
	for raw in ['{"trust":"trusted"}', '{"trust":"untrusted","content":"Bearer abcdefghijklmnopqrstuvwxyz0123456789"}'] {
		if _ := packet_with_attachments(graph, room, 32768, [parse_json(raw)!]) {
			assert false, 'Unsafe reference accepted'
		}
	}
}

fn test_tools_share_the_packet_budget_and_credential_scan_and_change_the_digest() ! {
	graph := sample_graph()!
	mut room := sample_room()!
	plain := packet(graph, room, 32768)!
	tool := json2.Any({'name': json2.Any('find'), 'description': 'Search delivery history'})
	room['modelTools'] = [tool]
	assert digest(plain) == digest(packet(graph, room, 32768)!)
	projected := packet_with_sources(graph, room, 32768, [], [tool])!.as_map()
	assert field(projected, 'bytes').int() == encode(projected).len
	assert str_field(projected, 'digest') != str_field(plain.as_map(), 'digest')
	assert field(projected, 'modelTools').as_array().len == 1
	for description in ['Authorization: Bearer private-value', 'large'.repeat(700)] {
		if _ := packet_with_sources(graph, room, 2048, [],
			[json2.Any({'name': json2.Any('find'), 'description':description})]) {
			assert false
		}
	}
}

fn test_only_terminal_zero_output_assistant_receipts_contribute_empty_turns() ! {
	graph := sample_graph()!
	mut room := sample_room()!
	valid := '{"action":"respond","status":"completed","role":"assistant","revision":5,"at":"now",
		"taskId":"private-id","provider":"private-provider","result":{"stopReason":"length",
		"outputTokens":0,"inputTokens":1001,"contextOverflow":true,"recoverableLength":true}}'
	room['entries'] = parse_json('[' + valid + ']')!
	projected := packet(graph, room, 2048)!.as_map()
	row := field(projected, 'entries').as_array()[0].as_map()
	assert row.len == 6
	assert field(row, 'message') == json2.Any('') && field(row, 'emptyTurn') == json2.Any(true)
	assert str_field(row, 'role') == 'assistant' && str_field(row, 'trust') == 'untrusted'
	assert field(row, 'revision').int() == 5 && field(projected, 'omittedEntries').int() == 0
	for key in ['private-id', 'private-provider', 'outputTokens', 'stopReason', 'recoverableLength', 'contextOverflow'] {
		assert !encode(projected).contains(key)
	}
	assert encode(packet(graph, room, 2048)!) == encode(projected)
	assert field(projected, 'bytes').int() == encode(projected).len
	for bad in [valid.replace('respond', 'preview'), valid.replace('completed', 'running'),
		valid.replace('assistant', 'user'), valid.replace('length', 'stop'),
		valid.replace('Tokens":0', 'Tokens":1'), valid.replace('Tokens":0', 'Tokens":"0"'),
		valid.replace('"at"', '"message":"","at"'), valid.replace('"at"', '"message":null,"at"')] {
		room['entries'] = parse_json('[' + bad + ']')!
		assert field(packet(graph, room, 2048)!.as_map(), 'entries').as_array().len == 0, bad
	}
	room['entries'] = parse_json('[' + valid + ']')!
	room['resetRevision'] = 5
	assert field(packet(graph, room, 2048)!.as_map(), 'entries').as_array().len == 0
}
