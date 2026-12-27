module durable

import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import rand

fn live_tail_reference() ![]json2.Any {
	blob := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-session-tails.json').to_string()
	fixture := parse_json(blob)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	steps := field(fixture, 'steps').as_array()
	assert steps.len == 40
	return steps
}

fn live_tail_calls(step map[string]json2.Any, op string) map[string]json2.Any {
	mut query := {
		'op': json2.Any(op)
		'conversationId': field(step, 'conversationId')
	}
	if 'at' in step { query['at'] = field(step, 'at') }
	return query
}

fn test_session_context_matches_cached_and_uncached_pi() ! {
	mut memory := new_memory_store()
	defer { memory.close() }
	shared := new_shared_memory()
	defer { shared.close() }
	for i, raw in live_tail_reference()! {
		step := raw.as_map()
		if 'writes' in step {
			seq := field(step, 'sequence').i64()
			writes := field(step, 'writes').as_array()
			prepared := memory.prepare_commit(writes, seq)!
			assert prepared.seq == seq
			assert memory.apply()! == seq
			assert memory.apply()! == seq
			assert shared.commit([writes], ignore_memory_receipt)!.receipts == [seq]
			continue
		}
		for op, key in {'contextBounds': 'bounds', 'readContext': 'view'} {
			request := live_tail_calls(step, op)
			if 'invalid' in step {
				if _ := memory.query(request) { assert false }
				if _ := memory.session_query(request, false) { assert false }
				if _ := shared.query(request) { assert false }
				continue
			}
			expected := render(field(step, key), .canonical)
			assert render(memory.exchange(encode(request))!, .canonical) == expected, 'cold step ' + i.str()
			assert render(memory.query(request)!, .canonical) == expected, 'repeat step ' + i.str()
			assert render(memory.session_query(request, false)!, .canonical) == expected
			assert render(shared.query(request)!, .canonical) == expected
		}
	}
}

fn check_tail_backend(writer PersistentSession, reader PersistentSession, offset i64) ! {
	defer {
		reader.close()
		writer.close()
	}
	mut prior := ''
	for i, raw in live_tail_reference()! {
		step := raw.as_map()
		if 'writes' in step {
			seq := field(step, 'sequence').i64() + offset
			data := {
				'op': json2.Any('commit')
				'expectedSequence': seq - 1
				'batches': [field(step, 'writes')]
			}
			assert field(exchange_store(writer, encode(data))!.as_map(), 'stored').int() == 1
			query := '{"op":"contextBounds","conversationId":2}'
			if prior != '' { assert render(exchange_store(reader, query)!, .canonical) == prior }
			assert reader.refresh()! == seq
			prior = render(exchange_store(reader, query)!, .canonical)
			continue
		}
		for op, key in {'contextBounds': 'bounds', 'readContext': 'view'} {
			request := encode(live_tail_calls(step, op))
			if 'invalid' in step {
				if _ := exchange_store(writer, request) { assert false }
				if _ := exchange_store(reader, request) { assert false }
				continue
			}
			expected := render(field(step, key), .canonical)
			assert render(exchange_store(writer, request)!, .canonical) == expected, 'writer step ' + i.str()
			assert render(exchange_store(writer, request)!, .canonical) == expected
			assert render(exchange_store(reader, request)!, .canonical) == expected, 'reader step ' + i.str()
		}
	}
}

fn test_live_tail_views_across_persistent_sessions() ! {
	root := os.join_path(os.temp_dir(), 'vroom-context-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	journal := open_live_store(root, 'journal', 'create')!
	check_tail_backend(journal, open_live_store(root, 'journal', 'read')!, 0)!
	sqlite := open_pi_sqlite(root, 'sessions.sqlite', 'create', '')!
	check_tail_backend(sqlite, open_pi_sqlite(root, 'sessions.sqlite', 'read', '')!, 0)!
	chord_store := open_chord_store(root, 'context', 'create', 'harness')!
	check_tail_backend(chord_store, open_chord_store(root, 'context', 'read', 'harness')!, 1)!
}

fn commit_tail_records(mut store MemoryStorage, values string) ! {
	batch := parse_json(values)!.as_array()
	result := store.commit([batch], ignore_memory_receipt)!
	assert !result.refused && result.receipts.len == 1
}

fn test_live_tail_invalidation_and_discarded_drafts() ! {
	mut mem := new_memory_store()
	defer { mem.close() }
	commit_tail_records(mut mem, '[{"type":"conversation","value":{"id":2}},{"type":"entry","value":{"id":3,"conversationId":2,"kind":"note"}}]')!
	latest := '{"op":"contextBounds","conversationId":2}'
	assert field(mem.exchange(latest)!.as_map(), 'tail').int() == 3
	marker := '[{"type":"entry","value":{"id":6,"conversationId":2,"kind":"reset","head":6,"data":{"owner":"team"}}}]'
	mem.prepare_commit(parse_json(marker)!.as_array(), none)!
	assert field(mem.exchange(latest)!.as_map(), 'tail').int() == 3
	mem.discard()!
	assert field(mem.exchange(latest)!.as_map(), 'tail').int() == 3
	commit_tail_records(mut mem, marker)!
	assert mem.view == none
	mut response := mem.exchange(latest)!.as_map().clone()
	assert mem.view == none
	assert field(response, 'tail').int() == 6
	mut edited := field(field(response, 'head').as_map(), 'data').as_map()
	edited['owner'] = 'other'
	assert encode(mem.exchange(latest)!).contains('"team"')
	commit_tail_records(mut mem, '[{"type":"conversation","value":{"id":7,"parent":{"conversationId":2,"at":5}}}]')!
	child := '{"op":"contextBounds","conversationId":7}'
	assert field(mem.exchange(child)!.as_map(), 'tail').int() == 3
	// A sparse import can place a marker inside a previously visible prefix.
	commit_tail_records(mut mem, '[{"type":"entry","value":{"id":5,"conversationId":2,"kind":"note","head":5}}]')!
	assert !mem.index.warm
	assert field(mem.exchange(child)!.as_map(), 'tail').int() == 5
	assert field(mem.exchange(latest)!.as_map(), 'tail').int() == 6
	for query in ['{"op":"readContext","conversationId":7,"at":6}',
		'{"op":"contextBounds","conversationId":2,"at":4}', '{"op":"readContext","conversationId":2,"at":0}',
		'{"op":"contextBounds","conversationId":0}', '{"op":"contextBounds","conversationId":2,"visible":true}',
		'{"op":"readContext","conversationId":9}', '{"op":"readContext","conversationId":2,"at":null}'] {
		if _ := mem.exchange(query) { assert false, query }
	}
	mem.close()
	assert !mem.index.warm
	if _ := mem.exchange(latest) { assert false }
}

fn tail_frame(sequence int, id int) string {
	writes := if id == 3 {
		'[{"type":"conversation","value":{"id":2}},{"type":"entry","value":{"id":3,"conversationId":2,"kind":"note"}}]'
	} else {
		'[{"type":"entry","value":{"id":${id},"conversationId":2,"kind":"reset","head":${id}}}]'
	}
	return '{"expectedSequence":${sequence},"batches":[${writes}]}'
}

fn test_failed_publication_never_advances_the_writer_cache() ! {
	root := os.join_path(os.temp_dir(), 'tail-failure-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	query := '{"op":"contextBounds","conversationId":2}'
	no_receipt := fn (_ int, _ i64) { panic('Receipt for rejected batch') }
	for fault in ['append', 'flush'] {
		store := open_live_store(root, fault, 'create')!
		store.commit(tail_frame(0, 3), ignore_memory_receipt)!
		assert field(store.exchange(query)!.as_map(), 'tail').int() == 3
		mut owner := store.owner
		owner.observe = fn [fault] (stage string, file string) ! {
			if stage == fault && file == 'main.jsonl' { return error('Interrupted publication') }
		}
		if _ := store.commit(tail_frame(1, 4), no_receipt) { assert false }
		assert store.is_closed()
		if _ := store.exchange(query) { assert false }
		recovered := open_live_store(root, fault, 'write')!
		want := if fault == 'append' { 3 } else { 4 }
		assert field(recovered.exchange(query)!.as_map(), 'tail').int() == want
		recovered.close()
	}
	db := open_pi_sqlite(root, 'rollback.sqlite', 'create', '')!
	defer { db.close() }
	db.commit(tail_frame(0, 3), ignore_memory_receipt)!
	old := db.exchange(query)!
	db.owner.db.exec("CREATE TEMP TRIGGER fail_tail BEFORE UPDATE ON durable_metadata BEGIN SELECT RAISE(ABORT, 'fail'); END")!
	if _ := db.commit(tail_frame(1, 4), no_receipt) { assert false }
	assert db.exchange(query)! == old
	assert db.refresh()! == 1
	assert db.exchange(query)! == old
	db.owner.db.exec('DROP TRIGGER temp.fail_tail')!
	db.commit(tail_frame(1, 4), ignore_memory_receipt)!
	assert field(db.exchange(query)!.as_map(), 'tail').int() == 4

	winner := open_chord_store(root, 'cas', 'create', 'harness')!
	defer { winner.close() }
	winner.commit(tail_frame(1, 3), ignore_memory_receipt)!
	loser := open_chord_store(root, 'cas', 'write', 'harness')!
	defer { loser.close() }
	assert loser.exchange(query)! == old
	winner.commit(tail_frame(2, 4), ignore_memory_receipt)!
	if _ := loser.commit(tail_frame(2, 5), no_receipt) { assert false }
	assert loser.exchange(query)! == old
	assert loser.refresh()! == 3
	assert loser.exchange(query)! == winner.exchange(query)!
	assert field(loser.exchange(query)!.as_map(), 'tail').int() == 4
}

fn test_tail_invalidation_covers_future_fork_positions_and_partial_receipts() ! {
	mut mem := new_memory_store()
	defer { mem.close() }
	commit_tail_records(mut mem, '[{"type":"conversation","value":{"id":2}},{"type":"entry","value":{"id":3,"conversationId":2,"kind":"note"}},{"type":"conversation","value":{"id":4,"parent":{"conversationId":2,"at":10}}}]')!
	q := '{"op":"contextBounds","conversationId":4}'
	assert field(mem.exchange(q)!.as_map(), 'tail').int() == 3
	marker := parse_json('[{"type":"entry","value":{"id":8,"conversationId":2,"kind":"reset","head":8}}]')!.as_array()
	unseen := parse_json('[{"type":"entry","value":{"id":11,"conversationId":4,"kind":"note"}}]')!.as_array()
	refused := mem.commit([marker, marker, unseen], ignore_memory_receipt)!
	assert refused.refused && refused.receipts == [i64(2)]
	assert !mem.index.warm
	assert field(mem.exchange(q)!.as_map(), 'tail').int() == 8
	assert field(mem.exchange(q)!.as_map(), 'head').as_map()['id']!.int() == 8
}
