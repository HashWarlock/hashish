module durable

import hashish.internal.model { encode, field, parse_json, str_field }
import hashish.internal.storage
import json2
import os
import rand
import time

fn pi_test_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-pi-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn test_pi_schema_bootstrap_and_guard() ! {
	root := pi_test_root()!
	defer { os.rmdir_all(root) or {} }
	$if !windows {
		os.chmod(root, 0o700)!
	}
	mut db := storage.open_pi_file(root, 'test.sqlite', 'create')!
	defer { db.close() }
	db.exec('BEGIN IMMEDIATE')!
	schema := pi_schema('app_')!
	schema.check(db, true, true)!
	schema.check(db, false, false)!
	memory := schema.load(db)!
	assert memory.next_id == 2
	db.commit()!
}

fn pi_count(store SqliteStore, at string) !int {
	view := store.exchange('{"op":"document","id":3,"at":${at}}')!
	if view !is map[string]json2.Any { return error('Lost document on reload') }
	return field(field(view.as_map(), 'value').as_map(), 'count').int()
}

fn test_pi_atomic_abort_and_post_commit_receipts() ! {
	root := pi_test_root()!
	defer { os.rmdir_all(root) or {} }
	store := open_pi_sqlite(root, 'retry.sqlite', 'create', '')!
	defer { store.close() }
	// Cause a real database error after earlier statements succeeded.
	// TEMP objects are private to this test connection.
	store.owner.db.exec("CREATE TEMP TRIGGER fail_metadata BEFORE UPDATE ON durable_metadata BEGIN SELECT RAISE(ABORT, 'fail'); END")!
	request := '{"expectedSequence":0,"batches":[[{"type":"conversation","value":{"id":1}}],[]]}'
	mut refused := false
	store.commit(request, fn (_ int, _ i64) { panic('Unexpected receipt before commit') }) or {
		refused = true
	}
	assert refused
	assert store.refresh()! == 0
	assert store.exchange('{"op":"conversation","id":1}')! is json2.Null
	store.owner.db.exec('DROP TRIGGER temp.fail_metadata')!
	assert store.mint_id()! == 2
	callback := fn [store, root] (index int, seq i64) {
		if index == 0 {
			assert seq == 1
			reader := open_pi_sqlite(root, 'retry.sqlite', 'read', '') or { panic(err) }
			head := reader.refresh() or { panic(err) }
			reader.close()
			assert head == 2
			nested := store.commit('{"expectedSequence":2,"batches":[[]]}', ignore_memory_receipt) or { panic(err) }
			assert nested.receipts == [i64(3)]
		}
	}
	result := store.commit(request, callback)!
	assert result.receipts == [i64(1), 2]
	assert store.refresh()! == 3
	alias := store
	store.close()
	assert alias.is_closed()
	other := open_pi_sqlite(root, 'retry.sqlite', 'write', '')!
	defer { other.close() }
	assert other.mint_id()! == 3
	assert other.refresh()! == 3
}

fn test_pi_commit_query_and_reopen() ! {
	root := pi_test_root()!
	defer { os.rmdir_all(root) or {} }
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-sqlite.json').to_string()
	suite := parse_json(raw)!.as_map()
	assert str_field(suite, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	exchange := field(suite, 'exchange').as_map()
	request := encode({
		'expectedSequence': json2.Any(0)
		'batches':          field(exchange, 'initial')
	})
	appending := encode({
		'expectedSequence': json2.Any(3)
		'batches':          field(exchange, 'append')
	})
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{cap: 100}
	for round in 0 .. (if measuring { 110 } else { 1 }) {
		name := 'store-${round}.sqlite'
		writer := open_pi_sqlite(root, name, 'create', 'app_')!
		seed := writer.commit(request, ignore_memory_receipt)!
		assert seed.receipts == [i64(1), 2, 3]
		assert pi_count(writer, '"current"')! == 1
		timer := time.new_stopwatch()
		result := writer.commit(appending, ignore_memory_receipt)!
		current := pi_count(writer, '"current"')!
		historical := pi_count(writer, '2')!
		writer.close()
		reader := open_pi_sqlite(root, name, 'read', 'app_')!
		again := pi_count(reader, '"current"')!
		reader.close()
		elapsed := timer.elapsed().nanoseconds()
		assert result.receipts == [i64(4)] && !result.refused
		assert current == 2 && historical == 0 && again == current
		if round >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'batches': json2.Any(1)
		'writes':  4
		'reads':   3
		'warmup':  10
		'samples': samples.len
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(samples.map(json2.Any(it)))
	}))
}
