module durable

import hashish.internal.model { encode, field, parse_json, str_field }
import json2

fn history_apply(mut s JsonlState, seq i64, raw string) ! {
	s.replay(parse_json('[' + raw + ']')!.as_array(), seq)!
}

fn history_create(id i64, extra string) string {
	return '{"type":"document.create","record":{"id":' + id.str() +
		',"kind":"plan","scope":{"kind":"conversation","conversationId":1},"history":"rewindable"' +
		extra + '},"content":{"kind":"base","version":1,"value":{"count":0}}}'
}

fn history_check(s &JsonlState, id i64, at i64, version int, count int, deltas int) ! {
	doc := s.read_document(id, at)!.as_map()
	assert field(doc, 'version').int() == version
	assert field(doc, 'deltasSinceBase').int() == deltas
	assert encode(field(doc, 'value')) == '{"count":' + count.str() + '}'
}

fn history_ids(rows []json2.Any) []i64 {
	return rows.map(field(it.as_map(), 'id').i64())
}

fn test_jsonl_rewindable_document_materializes_only_from_nearest_base() ! {
	mut s := JsonlState{}
	history_apply(mut s, 5, history_create(9, ''))!
	history_apply(mut s, 7, '{"type":"document.change","id":9,"content":{"kind":"delta","version":1,"ops":[["s",["count"],1]]}}')!
	history_apply(mut s, 12, '{"type":"document.change","id":9,"content":{"kind":"delta","version":1,"ops":[]}}')!
	history_apply(mut s, 20, '{"type":"document.change","id":9,"content":{"kind":"base","version":2,"value":{"count":2}}}')!
	history_apply(mut s, 23, '{"type":"document.change","id":9,"content":{"kind":"delta","version":2,"ops":[["s",["count"],3]]}}')!
	remaining := s.edits.work
	assert s.revisions[9].len == 5
	assert s.revisions[9][1].base is json2.Null
	assert s.revisions[9][2].base is json2.Null
	assert s.revisions[9][4].base is json2.Null
	assert s.read_document(99, 6)! is json2.Null
	assert s.read_document(9, 4)! is json2.Null
	history_check(s, 9, 5, 1, 0, 0)!
	history_check(s, 9, 11, 1, 1, 1)!
	history_check(s, 9, 12, 1, 1, 2)!
	history_check(s, 9, 19, 1, 1, 2)!
	history_check(s, 9, 20, 2, 2, 0)!
	history_check(s, 9, -1, 2, 3, 1)!
	history_check(s, 9, jsonl_safe_max, 2, 3, 1)!
	// A caller cannot change the live state or its history by editing a result.
	for at in [i64(5), 7, -1] {
		doc := s.read_document(9, at)!.as_map()
		mut value := field(doc, 'value').as_map()
		value['count'] = 77
		mut scope := field(field(doc, 'record').as_map(), 'scope').as_map()
		scope['conversationId'] = 88
	}
	history_check(s, 9, 5, 1, 0, 0)!
	history_check(s, 9, 7, 1, 1, 1)!
	history_check(s, 9, -1, 2, 3, 1)!
	assert s.edits.work == remaining
	history_apply(mut s, 30, history_create(3, '') + ',{"type":"document.retire","id":9}')!
	address := parse_json('{"kind":"plan","scope":{"conversationId":1,"kind":"conversation"}}')!.as_map()
	assert s.find_document(address, 4)! is json2.Null
	old := s.find_document(address, 29)!
	assert field(old.as_map(), 'id').int() == 9
	assert field(old.as_map(), 'createdAt').int() == 5
	assert field(old.as_map(), 'retiredAt').int() == 30
	assert encode(field(s.read_document(9, 23)!.as_map(), 'record')) == encode(old)
	assert s.read_document(9, 30)! is json2.Null
	assert s.read_document(9, -1)! is json2.Null
	assert s.read_document(3, 29)! is json2.Null
	assert field(s.find_document(address, 30)!.as_map(), 'id').int() == 3
	assert field(s.find_document(address, -1)!.as_map(), 'id').int() == 3
	assert history_ids(s.scan_documents(address, 29, 0, 5)!) == [i64(9)]
	assert history_ids(s.scan_documents(address, 30, 0, 5)!) == [i64(3)]
}

fn test_jsonl_document_scans_filter_scope_and_kind_before_limit() ! {
	mut s := JsonlState{}
	history_apply(mut s, 5, [history_create(10, ',"key":""'), history_create(8, ''),
		history_create(-jsonl_safe_max, ',"key":"🟡"'),
		history_create(7, '').replace('"plan"', '"notes"'),
		history_create(-9, '').replace('"conversationId":1', '"conversationId":2'),
		history_create(6, ',"key":"never"'), '{"type":"document.retire","id":6}'].join(','))!
	query := parse_json('{"scope":{"kind":"conversation","conversationId":1}}')!.as_map()
	plan := parse_json('{"scope":{"kind":"conversation","conversationId":1},"kind":"plan"}')!.as_map()
	empty := parse_json('{"scope":{"kind":"conversation","conversationId":1},"kind":"plan","key":""}')!.as_map()
	assert field(s.find_document(plan, 5)!.as_map(), 'id').int() == 8
	assert field(s.find_document(empty, -1)!.as_map(), 'id').int() == 10
	assert s.read_document(6, 5)! is json2.Null
	assert history_ids(s.scan_documents(query, 5, -jsonl_safe_max - 1, 8)!) == [
		-jsonl_safe_max,
		7,
		8,
		10,
	]
	assert history_ids(s.scan_documents(plan, -1, -jsonl_safe_max - 1, 2)!) == [
		-jsonl_safe_max,
		8,
	]
	assert history_ids(s.scan_documents(plan, 5, -jsonl_safe_max, 1)!) == [i64(8)]
	assert history_ids(s.scan_documents(plan, -1, 8, 2)!) == [i64(10)]
	assert s.scan_documents(query, -1, 10, 2)!.len == 0
	assert s.scan_documents(query, 0, -jsonl_safe_max - 1, 8)!.len == 0
}

fn history_unavailable(s &JsonlState, id i64) ! {
	assert id !in s.revisions
	for at in [i64(0), 1, jsonl_safe_max] {
		if _ := s.read_document(id, at) {
			assert false, 'Expected current-only document history rejection'
		} else {
			assert err.msg() == 'Document does not retain historical content'
		}
	}
}

fn test_jsonl_document_history_survives_pi_reclamation() ! {
	src := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-jsonl-recovery.json').to_string()
	fixture := json2.decode[map[string]json2.Any](src, strict: true)!
	plan := parse_json('{"scope":{"kind":"conversation","conversationId":1},"kind":"plan"}')!.as_map()
	mut checked := 0
	for raw in field(fixture, 'cases').as_array() {
		sample := raw.as_map()
		name := str_field(sample, 'name')
		if name !in ['latest-before-base-reclamation', 'latest-after-base-reclamation',
			'retire-and-recreate-before-reclamation', 'retire-and-recreate-after-reclamation',
			'task-and-session-documents', 'retired-rewindable-retains-history'] {
			continue
		}
		mut files := map[string]string{}
		for path, data in field(sample, 'files').as_map() {
			files[path] = data.str()
		}
		s := recover_jsonl(files)!.state
		match name {
			'latest-before-base-reclamation', 'latest-after-base-reclamation' {
				history_unavailable(s, 3)!
				history_check(s, 3, -1, 2, 3, 1)!
				assert field(s.find_document(plan, 1)!.as_map(), 'id').int() == 3
			}
			'retire-and-recreate-before-reclamation', 'retire-and-recreate-after-reclamation' {
				history_unavailable(s, 3)!
				history_unavailable(s, 4)!
				assert s.read_document(3, -1)! is json2.Null
				history_check(s, 4, -1, 1, 7, 0)!
				assert field(s.find_document(plan, 1)!.as_map(), 'retiredAt').int() == 2
				assert field(s.find_document(plan, 2)!.as_map(), 'id').int() == 4
				assert history_ids(s.scan_documents(plan, 1, 0, 3)!) == [i64(3)]
				assert history_ids(s.scan_documents(plan, 2, 0, 3)!) == [i64(4)]
			}
			'task-and-session-documents' {
				history_unavailable(s, 4)!
				history_unavailable(s, 5)!
				history_check(s, 4, -1, 1, 0, 0)!
				history_check(s, 5, -1, 1, 1, 1)!
				session := parse_json('{"scope":{"kind":"session"}}')!.as_map()
				task := parse_json('{"scope":{"kind":"task","taskId":2}}')!.as_map()
				assert history_ids(s.scan_documents(session, 1, 0, 3)!) == [i64(4)]
				assert history_ids(s.scan_documents(task, 1, 0, 3)!) == [i64(5)]
			}
			else {
				history_check(s, 3, 1, 1, 0, 0)!
				history_check(s, 3, 2, 1, 1, 1)!
				history_check(s, 3, 3, 2, 2, 0)!
				assert s.read_document(3, 4)! is json2.Null
				assert s.find_document(plan, -1)! is json2.Null
				assert field(s.find_document(plan, 1)!.as_map(), 'retiredAt').int() == 4
			}
		}
		checked++
	}
	assert checked == 6
}

fn test_jsonl_document_index_at_store_file_limit() ! {
	// A full offline store with descending IDs and one sidecar per address.
	mut files := map[string]string{}
	mut writes := []string{}
	for n in 0 .. 255 {
		id := (255 - n).str()
		writes << '{"type":"document.create","record":{"id":' + id +
			',"scope":{"kind":"conversation","conversationId":1},"kind":"plan","history":"rewindable","key":"' +
			id + '"},"ordinal":' + n.str() + '}'
		files['doc-' + id + '.jsonl'] = '{"format":1,"type":"record","seq":1,"ordinal":' +
			n.str() + ',"payload":{"type":"document","id":' + id +
			',"content":{"kind":"base","version":1,"value":{"count":' + id + '}}}}\n'
	}
	files['main.jsonl'] = '{"format":1,"type":"commit","seq":1,"writes":[' + writes.join(',') + ']}\n'
	reader := recover_jsonl(files)!.reader()
	assert reader.state.by_scope.len == 1
	assert reader.state.by_address.len == 255
	plan := parse_json('{"scope":{"kind":"conversation","conversationId":1},"kind":"plan"}')!.as_map()
	rows := reader.state.scan_documents(plan, 1, 251, 5)!
	assert history_ids(rows) == [i64(252), 253, 254, 255]
	history_check(reader.state, 255, 1, 1, 255, 0)!
}

fn test_jsonl_address_skips_empty_lifetimes_and_gaps() ! {
	mut s := JsonlState{}
	history_apply(mut s, 2, history_create(9, ''))!
	history_apply(mut s, 3, '{"type":"document.retire","id":9}')!
	history_apply(mut s, 6, history_create(7, '') + ',' + history_create(5, '') +
		',{"type":"document.retire","id":5}')!
	address := parse_json('{"scope":{"kind":"conversation","conversationId":1},"kind":"plan"}')!.as_map()
	assert field(s.find_document(address, 2)!.as_map(), 'id').int() == 9
	assert s.find_document(address, 3)! is json2.Null
	assert s.find_document(address, 5)! is json2.Null
	assert field(s.find_document(address, 6)!.as_map(), 'id').int() == 7
	assert history_ids(s.scan_documents(address, 6, 0, 3)!) == [i64(7)]
}
