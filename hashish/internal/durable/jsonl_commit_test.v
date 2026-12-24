module durable

import hashish.internal.model { digest, encode, field, parse_json, str_field }
import json2

fn commit_files(raw json2.Any) map[string]string {
	mut files := map[string]string{}
	for name, text in raw.as_map() { files[name] = text.str() }
	return files
}

fn test_jsonl_batches_match_pi_receipts_bytes_and_refusals() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-jsonl-commit.json').to_string()
	fixture := parse_json(raw)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(fixture, 'cases').as_array()
	assert cases.len == 34
	mut accepted := 0
	mut refused := 0
	mut partial := 0
	mut offered := 0
	mut reclaimed := 0
	for item in cases {
		example := item.as_map()
		name := str_field(example, 'name')
		files := commit_files(field(example, 'files'))
		request := field(example, 'request')
		plan := plan_jsonl_commit(files, encode(request)) or {
			assert false, name + ' ' + err.msg()
			return
		}
		assert files == commit_files(field(example, 'files')), name
		assert plan.previous == field(request.as_map(), 'expectedSequence').i64(), name
		assert plan.requested == field(request.as_map(), 'batches').as_array().len, name
		assert plan.stored == field(example, 'stored').int(), name
		assert plan.refused == field(example, 'refused').bool(), name
		assert digest(plan.receipts) == digest(field(example, 'receipts')), name
		assert plan.appended == commit_files(field(example, 'published')), name
		assert plan.files == commit_files(field(example, 'reclaimed')), name
		assert recover_jsonl(plan.files)!.files == plan.files, name
		if plan.appended != plan.files { reclaimed++ }
		offered += plan.requested
		accepted += plan.stored
		if plan.refused {
			refused++
			if plan.stored > 0 { partial++ }
			if _ := plan.verify_complete() { assert false, name }
		} else {
			plan.verify_complete()!
		}
	}
	assert offered == 58 && accepted == 39
	assert refused == 17 && partial == 2 && reclaimed == 7
}

fn test_jsonl_commit_requires_an_exact_sequence_and_clean_snapshot() ! {
	empty := { 'main.jsonl': '' }
	text := '{"expectedSequence":0,"batches":[[]]}'
	exact := text + ' '.repeat(jsonl_request_bytes - text.len)
	plan := plan_jsonl_commit(empty, exact)!
	plan.verify_complete()!
	assert plan.stored == 1 && plan.previous == 0
	assert empty['main.jsonl'] == ''
	full := '{"expectedSequence":0,"batches":[' + '[],'.repeat(63) + '[]]}'
	many := plan_jsonl_commit(empty, full)!
	many.verify_complete()!
	assert many.stored == 64
	for bad in [exact + ' ', full.replace('[]]}', '[],[]]}'), '[]', '{}', text + '{}',
		'{"expectedSequence":0,"batches":[]}', '{"expectedSequence":0,"batches":"x"}',
		'{"expectedSequence":0,"batches":[[]],"extra":true}',
		'{"expectedSequence":0,"batches":[[]],"\\u0062atches":[[]]}',
		'{"expectedSequence":-1,"batches":[[]]}','{"expectedSequence":1,"batches":[[]]}'] {
		if _ := plan_jsonl_commit(empty, bad) { assert false }
	}
	if _ := plan_jsonl_commit(plan.files, text) { assert false }
	if _ := plan_jsonl_commit({'main.jsonl':'partial'}, text) { assert false }
	if _ := plan_jsonl_commit({'main.jsonl':'', 'doc-3.jsonl.reclaim':'incomplete'}, text) { assert false }
	last := '{"format":1,"type":"commit","seq":9007199254740990,"writes":[]}\n'
	near := plan_jsonl_commit({'main.jsonl': last}, '{"expectedSequence":9007199254740990,"batches":[[]]}')!
	near.verify_complete()!
	assert near.receipts[0].as_array()[1].i64() == jsonl_safe_max
	if _ := plan_jsonl_commit(near.files,'{"expectedSequence":9007199254740991,"batches":[[]]}') {
		assert false
	}
}

fn test_jsonl_malformed_operations_cannot_reach_publication() ! {
	for bad in ['null','false','1','"task"', '{}', '{"type":"entry","value":{"id":-9007199254740992}}',
		'{"type":"task.sidecar","id":2,"ordinal":0}', '{"type":"task","value":{"id":1}}',
		'{"type":"task","value":{"id":-2,"state":{"status":"pending"}}}',
		'{"type":"document.change","id":1,"content":{"kind":"base","version":1,"value":{}}}',
		'{"type":"document.create","record":{"id":3,"kind":"x","scope":{"kind":"session"}},"content":{"kind":"delta","version":1,"ops":[]}}',
		'{"type":"document.create","record":{"id":-1,"kind":"x","scope":{"kind":"session"}},"content":{"kind":"base","version":1,"value":{}}}',
		'{"type":"entry","value":{"id":3},"ordinal":1}', '{"type":"file","path":"../x"}'] {
		request := '{"expectedSequence":0,"batches":[[],[' + bad + '],[]]}'
		plan := plan_jsonl_commit({'main.jsonl':''}, request)!
		assert plan.refused && plan.stored == 1 && plan.requested == 3, bad
		assert plan.files['main.jsonl'].count('\n') == 1
		if _ := plan.verify_complete() { assert false, bad }
	}
}

fn test_commit_numbers_distinguish_record_ids_from_decimal_payloads() ! {
	for bad in ['{"expectedSequence":0.999999999999999999,"batches":[[]]}',
		'{"expectedSequence":1e0,"batches":[[]]}',
		'{"batches":[[{"type":"entry","value":{"\\u0069d":8.00000000000000001}}]],"expectedSequence":1}',
		'{"expectedSequence":1,"batches":[[{"type":"document.copy","source":{"id":3,"at":1.0}}]]}',
		'{"expectedSequence":1,"batches":[[{"type":"document.retire","id":2e0}]]}',
		'{"expectedSequence":1,"batches":[[{"type":"document.create","record":{"scope":{"taskId":1e2}}}]]}'] {
		if _ := commit_request(bad) { assert false, bad }
	}
	ok := '{"expectedSequence":0,"batches":[[{"type":"document.create","record":{"id":3,"kind":"plan",' +
		'"scope":{"kind":"session"}},"content":{"kind":"base","version":1,"value":{"id":1.25,' +
		'"cost":2.2e3,"name":"a \\"decimal\\" 2.3","scope":{"taskId":1.5}}}}]]}'
	plan := plan_jsonl_commit({'main.jsonl':''}, ok)!
	plan.verify_complete()!
	assert plan.files['doc-3.jsonl'].contains('"id":1.25')
}
