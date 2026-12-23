module durable

import hashish.internal.model { encode, field, parse_json, str_field }
import json2
import math

fn jsonl_writes(raw string) ![]json2.Any {
	return parse_json('[' + raw + ']')!.as_array()
}

fn state_rejects(before string, rejected string) ! {
	mut s := JsonlState{}
	s.replay(jsonl_writes(before)!, 1)!
	writes := jsonl_writes(rejected)!
	if _ := s.replay(writes, 2) {
		assert false, 'Unexpected record acceptance'
	} else {
		assert err.msg() == jsonl_bad_state
	}
}

fn test_jsonl_state_sequence_global_ids_and_update_tables() ! {
	mut s := JsonlState{}
	s.replay(jsonl_writes('{"type":"conversation","value":{"id":25}},{"type":"conversation","value":{"id":-1}},
		{"type":"entry","value":{"id":9007199254740991,"conversationId":25,"data":{"x":"ok"}}},
		{"type":"entry","value":{"id":0}},{"type":"entry","value":{"id":-9007199254740991}},
		{"type":"task","value":{"id":17,"state":{"status":"pending"}}},
		{"type":"task","value":{"id":17,"state":{"status":"waiting"}}},
		{"type":"submission","value":{"id":21,"status":"queued"}}')!, 2)!
	assert field(s.counts(), 'tasks').int() == 1
	assert field(s.snapshot().as_map(), 'tasks').as_array().len == 1
	s.replay(jsonl_writes('{"type":"task","value":{"id":17,"state":{"status":"terminal"}}},
		{"type":"submission","value":{"id":21,"status":"placed"}},
		{"type":"submission","value":{"id":21,"status":"done"}}')!, 9)!
	s.replay([]json2.Any{}, jsonl_safe_max)!
	assert encode(s.counts()) == '{"conversations":2,"entries":3,"tasks":1,"submissions":1,"documents":0}'
	assert encode(s.snapshot()) == '{"conversations":[{"id":-1},{"id":25}],"entries":[{"id":-9007199254740991},{"id":0},{"id":9007199254740991,"conversationId":25,"data":{"x":"ok"}}],"tasks":[{"id":17,"state":{"status":"terminal"}}],"submissions":[{"id":21,"status":"done"}],"documents":[]}'
	for seq in [i64(-1), 0, 1, 2, jsonl_safe_max + 1] {
		mut check := JsonlState{}
		check.replay([]json2.Any{}, 2)!
		if _ := check.replay([]json2.Any{}, seq) {
			assert false
		}
	}
}

fn test_jsonl_state_rejects_unsafe_cross_table_or_unjoined_writes() ! {
	conv := '{"type":"conversation","value":{"id":7}}'
	entry := '{"type":"entry","value":{"id":7}}'
	task := '{"type":"task","value":{"id":7,"state":{"status":"sleeping"}}}'
	sub := '{"type":"submission","value":{"id":7,"status":"unanswered"}}'
	doc := state_create(7, '')
	for first in [conv, entry, task, sub, doc] {
		for second in [conv, entry, task, sub, doc] {
			if first == second && first in [task, sub] { continue }
			state_rejects(first, second)!
			state_rejects('', first + ',' + second)!
		}
	}
	for bad in ['null', '[]', '{}', '{"type":"task.sidecar","id":7,"ordinal":0}',
		'{"type":"document.copy","record":{"id":7}}', '{"type":"entry","value":{"id":false}}',
		entry.replace(':7', ':9007199254740992'), entry.replace(':7', ':0.01'),
		conv.replace(':7', ':7,"owner":null'), task.replace('sleeping', 'invalid'),
		task.replace('{"status":"sleeping"}', 'null'), sub.replace('unanswered', 'placedx')] {
		state_rejects('', bad)!
	}
}

fn state_create(id int, extra string) string {
	return '{"type":"document.create","record":{"id":' + id.str() + ',"scope":{"kind":"session"},"kind":"test"' + extra + '},"content":{"kind":"base","version":1,"value":{"text":"🟡A","rows":[1,2]}}}'
}

fn state_delta(ops string) string {
	return '{"type":"document.change","id":7,"content":{"kind":"delta","version":1,"ops":[' + ops + ']}}'
}

fn test_jsonl_state_address_identity_and_retirement_in_either_order() ! {
	one := state_create(7, '')
	two := state_create(8, '')
	retire := '{"type":"document.retire","id":7}'
	for replacement in [two + ',' + retire, retire + ',' + two] {
		mut s := JsonlState{}
		s.replay(jsonl_writes(one)!, 1)!
		s.replay(jsonl_writes(replacement)!, 10)!
		assert field(s.counts(), 'documents').int() == 1
		assert encode(field(s.snapshot().as_map(), 'documents')) == '[{"record":{"id":8,"scope":{"kind":"session"},"kind":"test","createdAt":10},"version":1,"value":{"text":"🟡A","rows":[1,2]},"deltasSinceBase":0}]'
		if _ := s.replay(jsonl_writes('{"type":"entry","value":{"id":7}}')!, 11) {
			assert false
		}
	}
	for pair in [one + ',' + retire, retire + ',' + one] {
		mut s := JsonlState{}
		s.replay(jsonl_writes(two + ',' + pair)!, 1)!
		assert s.documents.len == 1 && 8 in s.documents && 7 !in s.documents
	}
	mut scopes := JsonlState{}
	scopes.replay(jsonl_writes([state_create(11, ',"key":""'), state_create(10, ',"key":"alpha"'),
		state_create(9, '').replace('"session"', '"conversation","conversationId":1'),
		state_create(8, '').replace('"session"', '"task","taskId":1'), one].join(','))!, 1)!
	assert field(scopes.snapshot().as_map(), 'documents').as_array().map(field(field(it.as_map(), 'record').as_map(), 'id').int()) == [
		7,
		8,
		9,
		10,
		11,
	]
	state_rejects(one, two)!
	state_rejects('', one + ',' + two)!
	state_rejects(one, two.replace('"session"', '"session","extra":1'))!
	state_rejects(one.replace('"session"', '"task","taskId":1'), two.replace('"session"', '"task","taskId":1.0'))!
	for bad in [retire, state_delta(''), one.replace('"session"', '"task"'),
		one.replace('"session"', '"unknown"'), state_create(7, ',"key":null'),
		state_create(7, ',"retiredAt":1'), one.replace('"base"', '"delta"'),
		one.replace('"version":1', '"version":0'), one.replace('"kind":"test"', '"kind":true')] {
		state_rejects('', bad)!
	}
	state_rejects(one, retire + ',' + retire)!
	state_rejects(one, state_delta('') + ',' + state_delta(''))!
	state_rejects('', one + ',' + state_delta(''))!
	for bad in [retire, one, state_delta('')] { state_rejects(one + ',' + retire, bad)! }
}

fn test_jsonl_state_materializes_literal_deltas_and_resets_on_base() ! {
	mut s := JsonlState{}
	s.replay(jsonl_writes(state_create(7, ''))!, 5)!
	first := state_delta('["a",["text"],"B"],["s",["key"],true],["m",["rows"],[1,0]]')
	second := state_delta('["t",["text"],2],["d",["key"]],["p",["rows"],1,1,[8,9]]')
	s.replay(jsonl_writes(first)!, 6)!
	s.replay(jsonl_writes(second)!, 7)!
	assert encode(s.documents[7].value) == '{"text":"AB","rows":[2,8,9]}'
	assert s.documents[7].deltas == 2
	s.replay(jsonl_writes(state_delta('["r",{"ok":true}]'))!, 8)!
	assert encode(s.documents[7].value) == '{"ok":true}' && s.documents[7].deltas == 3
	s.replay(jsonl_writes('{"type":"document.change","id":7,"content":{"kind":"base","version":9,"value":{"a":1}}}')!, 9)!
	assert s.documents[7].version == 9 && s.documents[7].deltas == 0
	assert field(s.documents[7].record, 'createdAt').int() == 5
	state_rejects(state_create(7, ''), state_delta('').replace('"version":1', '"version":9'))!
	state_rejects('', state_delta('').replace('"document.change","id":7', '"document.create","record":{"id":7,"scope":{"kind":"session"},"kind":"test"}'))!
	for bad in ['["r",null]', 'null', '[]', '["d",[]]', '["a",["text"],"ok"],["a","short"]',
		'["#",1,["text"]],["a",1,"x"]', '["s",["__proto__"],1]', '["t",["text"],1]',
		'["a",["missing"],"x"]', '["m",["rows"],[0,0]]', '["s",["rows",20],0]', '["r",{},1]'] {
		state_rejects(state_create(7, ''), state_delta(bad))!
	}
	s.replay(jsonl_writes('{"type":"document.retire","id":7},' + state_delta('').replace('"version":1', '"version":9'))!, 10)!
	assert s.documents.len == 0
}

fn test_jsonl_state_bounds_and_detaches_retained_data() ! {
	mut s := JsonlState{}
	raw := jsonl_writes('{"type":"entry","value":{"id":1,"data":{"name":"original"}}}')!
	s.replay(raw, 1)!
	mut source := raw[0].as_map()['value']!.as_map()['data']!.as_map()
	source['name'] = 'later edit'
	mut copy := s.snapshot().as_map()['entries']!.as_array()[0].as_map()['data']!.as_map()
	assert str_field(copy, 'name') == 'original'
	copy['name'] = 'detached edit'
	assert s.snapshot().as_map()['entries']!.as_array()[0].as_map()['data']!.as_map()['name']!.str() == 'original'
	for budget in [JsonlBudget{ values: 2 }, JsonlBudget{ bytes: 5 }] {
		mut limited := JsonlState{ budget: budget }
		if _ := limited.replay(jsonl_writes(state_create(7, ''))!, 1) {
			assert false
		}
	}
	if _ := s.replay([json2.Any(math.inf(1))], 2) {
		assert false
	}
	// An otherwise valid batch exceeds the cumulative work cap by revisiting
	// a large read-only part of the base on each edit.
	large := state_create(7, '').replace('🟡A', 'v'.repeat(262144))
	edits := '["s",["x"],1]'
	state_rejects(large, state_delta(([edits].repeat(256)).join(',')))!
	mut repeated := JsonlState{}
	repeated.replay(jsonl_writes(large)!, 1)!
	chunk := jsonl_writes(state_delta(([edits].repeat(128)).join(',')))!
	repeated.replay(chunk, 2)!
	if _ := repeated.replay(chunk, 3) {
		assert false
	}
	state_rejects(state_create(7, ''), state_delta(([edits].repeat(513)).join(',')))!
}
