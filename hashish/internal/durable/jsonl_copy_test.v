module durable

import hashish.internal.model { encode, field, parse_json }
import json2

const copy_source = '{"type":"document.create","record":{"id":8,"kind":"plan","scope":{"kind":"conversation","conversationId":3},"history":"rewindable","fork":"asOf"},"content":{"kind":"base","version":1,"value":{"n":1}}}'
const copy_target = '{"type":"document.copy","record":{"id":9,"kind":"plan","scope":{"kind":"conversation","conversationId":4},"history":"rewindable","fork":"asOf"},"source":{"id":8,"at":"current"}}'

fn copy_writes(raw string) ![]json2.Any {
	return parse_json('[' + raw + ']')!.as_array()
}

fn copy_fixture() !JsonlState {
	mut s := JsonlState{}
	s.replay(copy_writes(copy_source)!, 3)!
	s.replay(copy_writes('{"type":"document.change","id":8,"content":{"kind":"delta","version":1,"ops":[["s",["n"],2]]}}')!, 7)!
	s.replay(copy_writes('{"type":"document.change","id":8,"content":{"kind":"base","version":2,"value":{"n":3}}}')!, 9)!
	return s
}

fn copy_denied(s &JsonlState, raw string) ! {
	mut budget := JsonlCopyBudget{}
	writes := copy_writes(raw)!
	if _ := s.resolve_copies(writes, mut budget) {
		assert false, 'Unexpected document copy acceptance'
	} else {
		assert err.msg() == jsonl_bad_copy
	}
}

fn test_jsonl_copy_materializes_independent_bases_at_requested_points() ! {
	mut s := copy_fixture()!
	mut budget := JsonlCopyBudget{}
	historical := copy_target.replace('"current"', '8')
	older := copy_target.replace('"current"', '3').replace('"id":9', '"id":10').replace('conversationId":4', 'conversationId":5')
	other := '{"type":"entry","value":{"id":12}}'
	writes := copy_writes(historical + ',' + other + ',' + older)!
	original := encode(writes)
	before := encode(s.snapshot())
	current := s.resolve_copies(copy_writes(copy_target)!, mut budget)!
	assert encode(field(current[0].as_map(), 'content')) == '{"kind":"base","version":2,"value":{"n":3}}'
	resolved := s.resolve_copies(writes, mut budget)!
	assert encode(field(resolved[0].as_map(), 'content')) == '{"kind":"base","version":1,"value":{"n":2}}'
	assert encode(resolved[1]) == other
	assert encode(field(resolved[2].as_map(), 'content')) == '{"kind":"base","version":1,"value":{"n":1}}'
	assert encode(writes) == original
	assert encode(s.snapshot()) == before
	assert 'source' !in resolved[0].as_map()
	assert field(resolved[0].as_map(), 'type').str() == 'document.create'
	s.replay(copy_writes('{"type":"document.retire","id":8}')!, 12)!
	copy_denied(s, copy_target)!
	copy_denied(s, copy_target.replace('"current"', '12'))!
	assert encode(s.resolve_copies(writes, mut budget)!) == encode(resolved)
	s.replay(resolved, 14)!
	doc := s.read_document(9, 14)!.as_map()
	assert field(doc, 'deltasSinceBase').int() == 0
	assert field(field(doc, 'record').as_map(), 'createdAt').int() == 14
	assert encode(field(doc, 'value')) == '{"n":2}'
}

fn test_jsonl_copy_rejects_source_writes_in_either_order() ! {
	s := copy_fixture()!
	for raw in [copy_source, '{"type":"document.retire","id":8}',
		'{"type":"document.change","id":8,"content":{"kind":"delta","version":2,"ops":[]}}'] {
		copy_denied(s, raw + ',' + copy_target)!
		copy_denied(s, copy_target + ',' + raw)!
	}
	copy_denied(s, copy_target.replace('"id":9', '"id":8'))!
	chain := copy_target.replace('"id":9', '"id":10').replace('"id":8', '"id":9')
	copy_denied(s, copy_target + ',' + chain)!
	copy_denied(s, chain + ',' + copy_target)!
	// Both IDs already exist here, so a read from 8 would succeed without
	// checking all copy destinations before materializing sources.
	mut two := copy_fixture()!
	two.replay(copy_writes(copy_source.replace('"id":8', '"id":11').replace('conversationId":3', 'conversationId":2'))!, 10)!
	replace := copy_target.replace('"id":9', '"id":8').replace('"id":8,"at"', '"id":11,"at"')
	copy_denied(two, copy_target + ',' + replace)!
	copy_denied(two, replace + ',' + copy_target)!
}

fn test_jsonl_copy_rejects_invalid_sources_shapes_and_mismatched_metadata() ! {
	s := copy_fixture()!
	for point in ['0', '2', '-1', '9007199254740992', '1.5', 'null', 'false', '"7"', '"latest"'] {
		copy_denied(s, copy_target.replace('"current"', point))!
	}
	for id in ['9007199254740992', '-9007199254740992', 'true', 'null', '1.5', '"1"'] {
		copy_denied(s, copy_target.replace('"id":8', '"id":' + id))!
		copy_denied(s, copy_target.replace('"id":9', '"id":' + id))!
		copy_denied(s, copy_target.replace('"conversationId":4', '"conversationId":' + id))!
	}
	for raw in [copy_target.replace('"id":8', '"id":77'), copy_target.replace('"plan"', '"notes"'),
		copy_target.replace('"plan"', '"plan","key":""'), copy_target.replace('"asOf"', '"current"'),
		copy_target.replace('"rewindable"', '"latest"').replace('"asOf"', '"current"'),
		copy_target.replace(',"at":"current"', ''), copy_target.replace('"id":8,', ''),
		copy_target.replace('"id":8', '"id":8,"extra":7'),
		copy_target.replace('"id":9', '"id":9,"createdAt":1'),
		copy_target.replace('"record":', '"value":null,"record":'),
		copy_target.replace('"record":', '"missing":')] {
		copy_denied(s, raw)!
	}
	for scope in ['"kind":"session"', '"kind":"task","taskId":8'] {
		mut unsupported := JsonlState{}
		unsupported.replay(copy_writes(copy_source.replace('"kind":"conversation","conversationId":3', scope))!, 1)!
		copy_denied(unsupported, copy_target)!
		copy_denied(s, copy_target.replace('"kind":"conversation","conversationId":4', scope).replace(',"history":"rewindable","fork":"asOf"', ''))!
	}
	mut latest := JsonlState{}
	latest.replay(copy_writes(copy_source.replace('"rewindable"', '"latest"').replace('"asOf"', '"current"'))!, 1)!
	target := copy_target.replace('"rewindable"', '"latest"').replace('"asOf"', '"current"')
	mut budget := JsonlCopyBudget{}
	assert latest.resolve_copies(copy_writes(target)!, mut budget)!.len == 1
	copy_denied(latest, target.replace('"at":"current"', '"at":1'))!
}

fn test_jsonl_create_record_scopes_and_fork_modes() ! {
	conversation := field(parse_json(copy_source)!.as_map(), 'record').as_map()
	base := encode(conversation)
	for mode in ['asOf', 'current', 'initial'] {
		rewindable := base.replace('"asOf"', '"' + mode + '"')
		jsonl_create_record(parse_json(rewindable)!.as_map())!
		if mode != 'asOf' {
			jsonl_create_record(parse_json(rewindable.replace('"rewindable"', '"latest"'))!.as_map())!
		}
	}
	session := '{"id":0,"kind":"settings","scope":{"kind":"session"}}'
	task := '{"id":1,"kind":"progress","key":"","scope":{"kind":"task","taskId":-9007199254740991}}'
	jsonl_create_record(parse_json(session)!.as_map())!
	jsonl_create_record(parse_json(task)!.as_map())!
	for raw in [session.replace('"id":0', '"id":0,"fork":"current"'),
		task.replace('"id":1', '"id":1,"history":"latest"'),
		session.replace('"session"', '"session","conversationId":4'),
		task.replace('-9007199254740991', '-9007199254740992'),
		base.replace('"id":8', '"id":8,"retiredAt":5'), base.replace('"rewindable"', '"latest"'),
		base.replace('"asOf"', '"invalid"'), base.replace('"rewindable"', '"invalid"'),
		base.replace(',"history":"rewindable"', ''), base.replace(',"fork":"asOf"', ''),
		base.replace('"plan"', 'null'), base.replace('"plan"', '"plan","key":null')] {
		record := parse_json(raw)!.as_map()
		if _ := jsonl_create_record(record) {
			assert false, 'Invalid document accepted'
		}
	}
}

fn copy_over_budget(s &JsonlState, writes []json2.Any, mut budget JsonlCopyBudget) ! {
	if _ := s.resolve_copies(writes, mut budget) {
		assert false, 'Expected cumulative copy limit'
	} else {
		assert err.msg() == jsonl_bad_copy
	}
}

fn test_jsonl_copy_budgets_span_batches_and_exclude_ordinary_writes() ! {
	s := copy_fixture()!
	writes := copy_writes(copy_target.replace('"current"', '7'))!
	mut complete := JsonlCopyBudget{}
	first := s.resolve_copies(writes, mut complete)!
	size := encode(first[0]).len
	work := jsonl_delta_work - complete.history.work
	nodes := recovery_max_values - complete.values
	assert complete.copies == 63
	assert complete.bytes == 16_777_216 - size
	assert work > 0 && nodes > 0
	for _ in 1 .. 64 { s.resolve_copies(writes, mut complete)! }
	copy_over_budget(s, writes, mut complete)!
	ordinary := copy_writes('null,{"type":"unsupported"}')!
	assert encode(s.resolve_copies(ordinary, mut complete)!) == encode(ordinary)
	mut bytes := JsonlCopyBudget{ bytes: 2 * size - 1 }
	s.resolve_copies(writes, mut bytes)!
	copy_over_budget(s, writes, mut bytes)!
	mut values := JsonlCopyBudget{ values: nodes }
	s.resolve_copies(writes, mut values)!
	copy_over_budget(s, writes, mut values)!
	mut history := JsonlCopyBudget{ history: JsonlEditBudget{ work: work } }
	s.resolve_copies(writes, mut history)!
	assert history.history.work == 0
	copy_over_budget(s, writes, mut history)!
	assert s.resolve_copies(copy_writes(copy_target)!, mut history)!.len == 1
	mut single := JsonlCopyBudget{ copies: 1 }
	copy_over_budget(s, copy_writes(copy_target + ',' + copy_target)!, mut single)!
	assert s.edits.work == jsonl_delta_work - work
}

fn test_jsonl_copy_preserves_empty_family_keys_and_charges_escaped_content() ! {
	mut s := JsonlState{}
	source := copy_source.replace('"kind":"plan"', '"kind":"plan","key":""').replace('"n":1',
		'"note":"🟡\\n\\t\\\\"').replace('"id":8', '"id":9007199254740991')
	s.replay(copy_writes(source)!, 1)!
	singleton := copy_target.replace('"id":8', '"id":9007199254740991')
	copy_denied(s, singleton)!
	family := singleton.replace('"kind":"plan"', '"kind":"plan","key":""').replace('"conversationId":4',
		'"conversationId":-9007199254740991')
	writes := copy_writes(family)!
	mut budget := JsonlCopyBudget{}
	resolved := s.resolve_copies(writes, mut budget)!
	size := encode(resolved[0]).len
	assert budget.bytes == recovery_max_bytes - size
	assert encode(field(resolved[0].as_map(), 'content')) == '{"kind":"base","version":1,"value":{"note":"🟡\\n\\t\\\\"}}'
	mut exact := JsonlCopyBudget{ bytes: size }
	s.resolve_copies(writes, mut exact)!
	assert exact.bytes == 0
	mut short := JsonlCopyBudget{ bytes: size - 1 }
	copy_over_budget(s, writes, mut short)!
}
