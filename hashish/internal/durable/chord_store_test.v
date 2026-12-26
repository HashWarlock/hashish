module durable

import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import rand
import time

fn store_tmp() !string {
	root := os.join_path(os.temp_dir(), 'vroom-chord-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn store_cases() ![]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-chord-store.json').to_string()
	suite := parse_json(raw)!.as_map()
	assert str_field(suite, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return field(suite, 'cases').as_array()
}

fn store_transfer(expected i64, commits []json2.Any) string {
	return encode({'op': json2.Any('applyBatch'), 'expectedSequence': expected, 'commits': commits})
}

fn test_chord_store_bidirectional_history_and_archive() ! {
	root := store_tmp()!
	defer { os.rmdir_all(root) or {} }
	for item in store_cases()! {
		data := item.as_map()
		name := str_field(data, 'name')
		label := str_field(data, 'owner')
		commits := field(data, 'commits').as_array()
		expected := render(field(data, 'parts'), .canonical)
		store := open_chord_store(root, name, 'create', label)!
		results := field(data, 'results').as_array()
		for i, frame in field(data, 'requests').as_array() {
			actual := store.exchange(encode(frame))!
			assert render(actual, .canonical) == render(results[i], .canonical)
		}
		assert render(store.outbox(0, 1000)!, .canonical) == render(commits, .canonical)
		assert render(store.export_archive()!, .canonical) == expected
		store.close()
		reopened := open_chord_store(root, name, 'read', label)!
		assert render(reopened.export_archive()!, .canonical) == expected
		reopened.close()
		replica := open_chord_store(root, name + '-copy', 'replica', label)!
		assert replica.apply_batch(store_transfer(0, commits[..3]))! == 3
		assert replica.apply_batch(store_transfer(3, commits[3..]))! == commits.len
		assert render(replica.export_archive()!, .canonical) == expected
		replica.close()
	}
}

fn test_chord_store_atomic_replay_stale_writers_and_callbacks() ! {
	root := store_tmp()!
	defer { os.rmdir_all(root) or {} }
	commits := field(store_cases()![0].as_map(), 'commits').as_array()
	copy := open_chord_store(root, 'copy', 'replica', 'harness')!
	defer { copy.close() }
	assert copy.apply_batch(store_transfer(0, commits[..2]))! == 2
	before := encode(copy.export_archive()!)
	for pair in [[commits[2], commits[2]], [commits[2], commits[4]]] {
		if _ := copy.apply_batch(store_transfer(2, pair)) { assert false }
		assert encode(copy.export_archive()!) == before
		assert copy.refresh()! == 2
	}
	writer := open_chord_store(root, 'fresh', 'create', 'harness')!
	defer { writer.close() }
	stale := open_chord_store(root, 'fresh', 'write', 'harness')!
	defer { stale.close() }
	frame := '{"expectedSequence":1,"batches":[[{"type":"conversation","value":{"id":1}}]]}'
	cb := fn [writer, root] (index int, seq i64) {
		assert index == 0 && seq == 2
		assert writer.refresh() or { panic(err) } == 2
		check := open_chord_store(root, 'fresh', 'read', 'harness') or { panic(err) }
		defer { check.close() }
		state := check.status() or { panic(err) }
		assert field(state.as_map(), 'lastSequence').i64() == seq
	}
	assert writer.commit(frame, cb)!.receipts == [i64(2)]
	if _ := stale.commit(frame, fn (_ int, _ i64) { panic('Duplicate receipt') }) { assert false }
	assert stale.outbox(1, 10)!.as_array().len == 0
	assert stale.refresh()! == 2
	assert stale.outbox(1, 10)!.as_array().len == 1
}

fn test_chord_store_replay_reopen_export() ! {
	root := store_tmp()!
	defer { os.rmdir_all(root) or {} }
	data := store_cases()![0].as_map()
	request := store_transfer(0, field(data, 'commits').as_array())
	expected := render(field(data, 'parts'), .canonical)
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{cap: 100}
	for round in 0 .. (if measuring { 110 } else { 1 }) {
		name := 'copy-${round}'
		replica := open_chord_store(root, name, 'replica', 'harness')!
		timer := time.new_stopwatch()
		seq := replica.apply_batch(request)!
		replica.close()
		reader := open_chord_store(root, name, 'read', 'harness')!
		archive := reader.export_archive()!
		reader.close()
		elapsed := timer.elapsed().nanoseconds()
		assert seq == 9 && archive.as_array().len == 37
		assert render(archive, .canonical) == expected
		if round >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'commits': json2.Any(9)
		'parts':   37
		'warmup':  10
		'samples': samples.len
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(samples.map(json2.Any(it)))
	}))
}
