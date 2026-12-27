module durable

import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import rand
import time

fn archive_workspace() !string {
	root := os.join_path(os.temp_dir(), 'vroom-restore-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn rich_session() !map[string]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-archive-resume.json').to_string()
	return parse_json(raw)!.as_map()
}

fn test_restore_chord_archive_preserves_baseline_and_watermark() ! {
	root := archive_workspace()!
	defer { os.rmdir_all(root) or {} }
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-chord-store.json').to_string()
	for item in field(parse_json(raw)!.as_map(), 'cases').as_array() {
		test := item.as_map()
		name := str_field(test, 'name')
		owner := str_field(test, 'owner')
		original := field(test, 'parts')
		parts := decode_chord_archive(encode({'result': original}))!
		log := store_from_archive(owner, parts)!
		floor := query_id(parts[0].as_map(), 'lastSeq')!
		assert log.floor == floor
		handle := import_chord_archive(root, name, owner, parts)!
		expected := render(original, .canonical)
		assert render(handle.export_archive()!, .canonical) == expected
		assert handle.mint_id()! == query_id(parts[0].as_map(), 'nextId')!
		assert render(handle.export_archive()!, .canonical) == expected
		handle.close()
		resumed := open_chord_store(root, name, 'write', owner)!
		defer { resumed.close() }
		assert resumed.outbox(floor, 1)!.as_array().len == 0
		assert render(resumed.export_archive()!, .canonical) == expected
	}
}

fn test_archive_resume() ! {
	root := archive_workspace()!
	defer { os.rmdir_all(root) or {} }
	test := rich_session()!
	parts := field(test, 'parts').as_array()
	request := encode(field(test, 'request'))
	expected := render(field(test, 'updated'), .canonical)
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{cap: 100}
	for round in 0 .. (if measuring { 110 } else { 1 }) {
		name := 'session-' + round.str()
		timer := time.new_stopwatch()
		source := import_chord_archive(root, name, 'harness', parts)!
		source.close()
		writer := open_chord_store(root, name, 'write', 'harness')!
		first := writer.mint_id()!
		second := writer.mint_id()!
		receipt := writer.exchange(request)!
		writer.close()
		reader := open_chord_store(root, name, 'read', 'harness')!
		archive := reader.export_archive()!
		reader.close()
		elapsed := timer.elapsed().nanoseconds()
		assert first == 15 && second == 16
		assert render(receipt, .canonical) == render(field(test, 'outcome'), .canonical)
		assert render(archive, .canonical) == expected
		if round >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(encode({
		'entries': json2.Any(8)
		'commits': 2
		'reopens': 2
		'warmup':  10
		'samples': samples.len
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(samples.map(json2.Any(it)))
	}))
}

fn test_archive_rollback_and_isolation() ! {
	root := archive_workspace()!
	defer { os.rmdir_all(root) or {} }
	test := rich_session()!
	mut parts := field(test, 'parts').as_array()
	expected := render(parts, .canonical)
	writer := import_chord_archive(root, 'race', 'harness', parts)!
	defer { writer.close() }
	parts[0] = json2.null
	mut returned := writer.export_archive()!.as_array()
	returned[1] = json2.null
	assert render(writer.export_archive()!, .canonical) == expected
	stale := open_chord_store(root, 'race', 'write', 'harness')!
	defer { stale.close() }
	request := field(test, 'request').as_map()
	frame := encode({'expectedSequence': field(request, 'expectedSequence'), 'batches': field(request, 'batches')})
	assert writer.commit(frame, fn (_ int, _ i64) {})!.receipts == [i64(10), 11]
	if _ := stale.commit(frame, fn (_ int, _ i64) { panic('Stale writer issued a receipt') }) {
		assert false
	}
	assert !stale.is_closed()
	assert render(stale.export_archive()!, .canonical) == expected
	assert stale.outbox(9, 10)!.as_array().len == 0
	assert stale.refresh()! == 11
	assert render(stale.export_archive()!, .canonical) == render(field(test, 'updated'), .canonical)
	assert render(stale.outbox(9, 10)!, .canonical) == render(field(test, 'suffix'), .canonical)
	assert stale.mint_id()! == 17
}
