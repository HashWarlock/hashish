module durable

import hashish.internal.model { digest, encode, field, parse_json, str_field }
import json2
import os
import time

fn test_memory_storage_matches_pi_in_order() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-memory.json').to_string()
	fixture := parse_json(raw)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	scenarios := field(fixture, 'scenarios').as_array()
	assert scenarios.len == 38
	mut calls := 0
	mut errors := 0
	mut refused := 0
	mut partial := 0
	mut receipts := 0
	mut commits := 0
	mut methods := map[string]bool{}
	for example in scenarios {
		mut store := new_memory_store()
		name := str_field(example.as_map(), 'name')
		for index, raw_step in field(example.as_map(), 'steps').as_array() {
			step := raw_step.as_map()
			request := field(step, 'request')
			op := str_field(request.as_map(), 'op')
			methods[op] = true
			calls++
			if op == 'commit' { commits++ }
			detail := '${name} ${index} ${op}'
			result := store.exchange(encode(request)) or {
				assert 'error' in step && field(step, 'error').bool(), detail + ' ' + err.msg()
				errors++
				continue
			}
			assert 'result' in step && 'error' !in step, detail
			expected := field(step, 'result')
			assert digest(result) == digest(expected), detail + ' got ' + encode(result).limit(240)
				+ ' expected ' + encode(expected).limit(240)
			if op == 'commit' {
				receipts += field(result.as_map(), 'receipts').as_array().len
				if str_field(result.as_map(), 'kind') == 'refused' {
					refused++
					if field(result.as_map(), 'stored').int() > 0 { partial++ }
				}
			}
		}
	}
	assert calls == 536 && methods.len == 18
	assert commits == 174 && receipts == 164
	assert refused == 18 && partial == 4 && errors == 19
}

fn memory_test_batches() [][]json2.Any {
	mut batches := [][]json2.Any{cap: 16}
	for i in 0 .. 16 {
		mut writes := []json2.Any{cap: 17}
		if i == 0 {
			writes << json2.Any({'type': json2.Any('conversation'), 'value': json2.Any({'id': json2.Any(1)})})
		}
		for j in 0 .. 16 {
			id := 16 * i + j + 2
			writes << json2.Any({
				'type': json2.Any('entry')
				'value': json2.Any({
					'id': json2.Any(id)
					'conversationId': 1
					'kind': 'note'
					'data': 'Entry ${id}'
				})
			})
		}
		batches << writes
	}
	return batches
}

fn test_memory_storage_pages_and_measurement() ! {
	batches := memory_test_batches()
	mut queries := []map[string]json2.Any{}
	for i in 0 .. 16 {
		mut q := {
			'op': json2.Any('scanEntries')
			'query': json2.Any({'conversationId': json2.Any(1), 'order': 'ascending'})
			'limit': json2.Any(16)
		}
		if i > 0 { q['cursor'] = {'after': json2.Any(16 * i + 1), 'order': 'ascending'} }
		queries << q
	}
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{cap: 100}
	for round in 0 .. (if measuring { 110 } else { 1 }) {
		mut pages := []json2.Any{cap: 16}
		timer := time.new_stopwatch()
		mut store := new_memory_store()
		result := store.commit(batches, ignore_memory_receipt)!
		for request in queries { pages << store.query(request)! }
		store.close()
		elapsed := timer.elapsed().nanoseconds()
		// Keep verification active when the benchmark is built with -prod.
		if result.refused || result.receipts.len != 16 || pages.len != 16 {
			return error('Incomplete memory benchmark')
		}
		for i, raw_page in pages {
			if result.receipts[i] != i + 1 { return error('Wrong memory receipt') }
			page := raw_page.as_map()
			values := field(page, 'items').as_array()
			if values.len != 16 { return error('Wrong memory page size') }
			for j, row in values {
				write := batches[i][if i == 0 { j + 1 } else { j }]
				if row != field(write.as_map(), 'value') { return error('Unexpected memory entry') }
			}
			if ('next' in page) != (i < 15)
				|| (i < 15 && field(page, 'next') != field(queries[i + 1], 'cursor')) {
				return error('Unexpected memory cursor')
			}
		}
		if round >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'batches': json2.Any(16)
		'writes': 257
		'entries': 256
		'pages': 16
		'samples': 100
		'warmup': 10
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
		'ns': json2.Any(samples.map(json2.Any(it)))
	}))
}

fn test_memory_preparation_and_reads_cannot_mutate_live_records() ! {
	mut store := new_memory_store()
	source := parse_json('[{"type":"entry","value":{"id":8,"conversationId":1,"data":[{"score":4}]}}]')!.as_array()
	plan := store.prepare_commit(source, i64(7))!
	mut from_input := source[0].as_map()['value']!.as_map()['data']!.as_array()[0].as_map()
	from_input['score'] = 55
	mut exposed := plan.writes[0].as_map()['value']!.as_map()['data']!.as_array()[0].as_map()
	assert exposed['score']!.int() == 4
	exposed['score'] = 88
	unpublished := store.exchange('{"op":"entry","id":8}')!
	assert unpublished is json2.Null
	reserved := store.mint_id()!
	assert reserved == 2
	installed := store.apply()!
	assert installed == 7
	following := store.mint_id()!
	assert following == 9
	first := store.exchange('{"op":"entry","id":8}')!.as_map()
	mut data := first['entry']!.as_map()['data']!.as_array()[0].as_map()
	assert data['score']!.int() == 4
	data['score'] = 101
	second := store.exchange('{"op":"entry","id":8}')!.as_map()
	assert second['entry']!.as_map()['data']!.as_array()[0].as_map()['score']!.int() == 4
	repeated := store.apply()!
	assert repeated == 7
	next_id := store.mint_id()!
	assert next_id == 10
}

struct MemoryTestReceipts {
mut:
	checks   []i64
	indexes  []int
	received []i64
}

fn test_memory_receipts_follow_apply_including_an_interrupted_call() ! {
	for fail in [false, true] {
		mut store := new_memory_store()
		store.exchange('{"op":"commit","batches":[[{"type":"conversation","value":{"id":1}}]]}')!
		mut log := &MemoryTestReceipts{}
		one := parse_json('[{"type":"entry","value":{"id":2,"conversationId":1}}]')!.as_array()
		two := parse_json('[{"type":"entry","value":{"id":3,"conversationId":1}}]')!.as_array()
		receive := fn [mut log] (i int, seq i64) {
			assert log.checks == [i64(2), 3]
			log.indexes << i
			log.received << seq
		}
		guard := fn [mut log, fail] (seq i64) ! {
			assert log.received.len == 0
			log.checks << seq
			if fail && seq == 3 { return error('injected') }
		}
		if result := store.commit_guarded([one, two], receive, guard) {
			assert !fail
			assert !result.refused && result.receipts == [i64(2), 3]
			assert log.indexes == [0, 1] && log.received == [i64(2), 3]
		} else {
			assert fail && err.msg() == 'injected'
			assert log.indexes == [0] && log.received == [i64(2)]
			absent := store.exchange('{"op":"entry","id":3}')!
			assert absent is json2.Null
			available := store.mint_id()!
			assert available == 3
		}
		entry := store.exchange('{"op":"entry","id":2}')!.as_map()
		assert entry['commitSeq']!.int() == 2
	}
}

fn test_memory_retirement_refusal_rolls_back_metadata_indexes_and_budgets() ! {
	mut store := new_memory_store()
	create := '{"type":"document.create","record":{"id":4,"kind":"plan","scope":{"kind":"conversation","conversationId":1},"history":"rewindable","fork":"asOf"},"content":{"kind":"base","version":1,"value":{"n":1}}}'
	store.exchange('{"op":"commit","batches":[[{"type":"conversation","value":{"id":1}},' +
		create + ',{"type":"submission","value":{"id":2,"conversationId":1,"requestId":"release","status":"queued"}}]]}')!
	read := '{"op":"document","id":4,"at":"current"}'
	sub := '{"op":"submissionByRequest","requestId":"release","conversationId":1}'
	before := encode(store.exchange(read)!)
	queued := encode(store.exchange(sub)!)
	remaining := store.remaining
	budget := store.state.budget
	// Retire an existing record, create two competing successors, and
	// replace a submission before the final address collision is detected.
	bad := '{"op":"commit","batches":[[{"type":"document.retire","id":4},' +
		'{"type":"submission","value":{"id":2,"conversationId":1,"requestId":"other","status":"done"}},' +
		create.replace('"id":4', '"id":5') + ',' + create.replace('"id":4', '"id":6') + ']]}'
	for _ in 0 .. 3 {
		status := store.exchange(bad)!.as_map()
		assert str_field(status, 'kind') == 'refused' && field(status, 'stored').int() == 0
		assert store.state.seq == 1 && store.remaining == remaining && store.state.budget == budget
		doc_after := encode(store.exchange(read)!)
		assert doc_after == before
		request_after := encode(store.exchange(sub)!)
		assert request_after == queued
	}
	next_id := store.mint_id()!
	assert next_id == 5
	store.exchange('{"op":"commit","batches":[[]]}')!
	current_doc := encode(store.exchange(read)!)
	assert current_doc == before
	current_submission := encode(store.exchange(sub)!)
	assert current_submission == queued
	unclaimed := store.exchange(sub.replace('release', 'other'))!
	assert unclaimed is json2.Null
}

fn test_memory_only_a_successful_replacement_changes_the_pending_plan() ! {
	mut store := new_memory_store()
	store.exchange('{"op":"prepareCommit","writes":[{"type":"conversation","value":{"id":4}}]}')!
	for seq in ['0', '1.25', '1e0', '1.00000000000000001', '9007199254740992'] {
		if _ := store.exchange('{"op":"prepareCommit","seq":' + seq + ',"writes":[]}') { assert false }
	}
	installed := store.apply()!
	assert installed == 1
	next_id := store.mint_id()!
	assert next_id == 5
	store.exchange('{"op":"prepareCommit","writes":[],"seq":10}')!
	store.exchange('{"op":"commit","batches":[[]]}')!
	if _ := store.apply() { assert false }
	store.exchange('{"op":"prepareCommit","writes":[],"seq":10}')!
	store.discard()!
	if _ := store.apply() { assert false }
	store.close()
	store.close()
	assert store.is_closed()
	if _ := store.apply() { assert false }
	if _ := store.mint_id() { assert false }
}

fn test_memory_aliases_share_the_revision_cache_id_space_and_close() ! {
	mut a := new_memory_store()
	a.exchange('{"op":"commit","batches":[[{"type":"conversation","value":{"id":1}}]]}')!
	scan := '{"op":"scanConversations","query":{},"limit":4}'
	initial := field(a.exchange(scan)!.as_map(), 'items').as_array().len
	assert initial == 1
	mut b := a
	b.exchange('{"op":"commit","batches":[[{"type":"conversation","value":{"id":5}}]]}')!
	extended := field(a.exchange(scan)!.as_map(), 'items').as_array().len
	assert extended == 2
	first_mint := a.mint_id()!
	assert first_mint == 6
	second_mint := b.mint_id()!
	assert second_mint == 7
	receipt := a.exchange('{"op":"commit","batches":[[]]}')!
	assert a.state.seq == 3
	assert b.state.seq == 3
	assert encode(field(receipt.as_map(), 'receipts')) == '[[0,3]]'
	b.close()
	assert a.is_closed()
	if _ := a.exchange(scan) { assert false }
}
