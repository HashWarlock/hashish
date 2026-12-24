module roomsearch

import hashish.internal.chord
import hashish.internal.durable
import hashish.internal.model { encode, field, sha, str_field }
import hashish.internal.storage
import json2
import os
import rand

fn search_root() string {
	return os.join_path(os.temp_dir(), 'hashish-search-' + rand.uuid_v4())
}

fn actor() string {
	return 'mapper@' + sha('searcher')
}

fn edit(id string, revision int, action string) map[string]json2.Any {
	return {
		'id':        json2.Any(id)
		'revision':  json2.Any(revision)
		'requestId': json2.Any(rand.uuid_v4())
		'action':    json2.Any(action)
	}
}

fn room_edit(root string, product string, id string, revision int, action string, value string) ! {
	mut args := edit(id, revision, action)
	if action == 'message' { args['message'] = value }
	if action in ['create', 'rename'] { args['title'] = value }
	durable.apply(root, product, actor(), args)!
}

fn matches(result json2.Any) []json2.Any {
	return field(result.as_map(), 'hits').as_array()
}

fn test_product_scope_and_history_bounds_on_warm_and_cold_indexes() ! {
	root := search_root()
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	for product in ['shop', 'invoices'] {
		room_edit(root, product, id, 0, 'create', 'TitleOnly')!
		room_edit(root, product, id, 1, 'message', product + ' café delivery')!
	}
	assert matches(search(root, 'shop', 'TitleOnly', '', 0, 10)!).len == 0
	invoices := search(root, 'invoices', 'delivery', '', 0, 1)!
	assert str_field(matches(invoices)[0].as_map(), 'snippet') == 'invoices café delivery'
	first := search(root, 'shop', 'cafe delivery', '', 0, 1)!
	assert first == search(root, 'shop', 'cafe delivery', '', 0, 1)!
	assert 'indexedThrough' !in first.as_map()
	assert !field(first.as_map(), 'more').bool()
	assert matches(first).len == 1
	hit := matches(first)[0].as_map()
	assert hit.len == 7
	assert str_field(hit, 'id') == id && str_field(hit, 'role') == 'user'
	assert str_field(hit, 'at') != '' && field(hit, 'revision').int() == 2
	assert str_field(hit, 'snippet') == 'shop café delivery'
	assert matches(search(root, 'shop', 'invoices', '', 0, 10)!).len == 0
	assert matches(search(root, 'shop', 'invoices', id, 0, 10)!).len == 0
	if _ := search(root, 'foreign', 'delivery', id, 0, 10) {
		assert false
	}
	room_edit(root, 'shop', id, 2, 'message', 'shop café delivery')!
	room_edit(root, 'shop', id, 3, 'rename', 'Renamed')!
	room_edit(root, 'shop', id, 4, 'archive', '')!
	recent := search(root, 'shop', '"café delivery" sho*', id, 0, 1)!
	assert field(recent.as_map(), 'more').bool()
	assert field(recent.as_map(), 'indexedThrough').int() == 5
	latest := matches(recent)[0].as_map()
	assert field(latest, 'revision').int() == 3
	assert str_field(latest, 'title') == 'Renamed' && field(latest, 'archived').bool()
	bounded := search(root, 'shop', 'deliv*', id, 3, 1)!
	assert field(matches(bounded)[0].as_map(), 'revision').int() == 2
	assert !field(bounded.as_map(), 'more').bool()
	assert field(bounded.as_map(), 'indexedThrough').int() == 5
	assert matches(search(root, 'shop', 'delivery', id, 2, 10)!).len == 0
	assert matches(search(root, 'shop', 'deliv*', '', 0, 10)!).len == 0
	assert matches(search(root, 'shop', 'delivery', '', 0, 10)!).len == 2
	assert matches(search(root, 'shop', '', '', 0, 10)!).len == 0
	assert field(search(root, 'shop', '!!!', id, 0, 10)!.as_map(), 'indexedThrough').int() == 5
	$if !windows {
		path := storage.private_sqlite_path(root, database('shop'))!
		assert os.lstat(path)!.mode & 0o777 == 0o600
	}
}

fn test_history_and_product_ranking_ignore_query_order_and_other_products() ! {
	root := search_root()
	defer { os.rmdir_all(root) or {} }
	a := rand.uuid_v4()
	b := rand.uuid_v4()
	room_edit(root, 'shop', a, 0, 'create', 'Shipments')!
	room_edit(root, 'shop', a, 1, 'message', 'apple apple banana')!
	room_edit(root, 'shop', a, 2, 'message', 'apple banana banana')!
	room_edit(root, 'shop', b, 0, 'create', 'Orders')!
	for i in 1 .. 4 {
		room_edit(root, 'shop', b, i, 'message', 'banana')!
	}
	// The two messages would tie if only room A were indexed. In the
	// complete product "apple" is rarer, so the older message ranks first.
	query := 'apple banana'
	cold := search(root, 'shop', query, a, 0, 1)!
	assert field(matches(cold)[0].as_map(), 'revision').int() == 2
	assert field(cold.as_map(), 'more').bool()
	all := search(root, 'shop', query, '', 0, 1)!
	assert matches(all) == matches(cold)
	assert search(root, 'shop', query, a, 0, 1)! == cold
	// If both products shared an FTS5 corpus, these additional occurrences
	// would reverse the ranking even though SQL filters out every other hit.
	room_edit(root, 'orchard', a, 0, 'create', 'Harvest')!
	for i in 1 .. 7 {
		room_edit(root, 'orchard', a, i, 'message', 'apple')!
	}
	assert matches(search(root, 'orchard', 'apple', '', 0, 10)!).len == 6
	assert search(root, 'shop', query, a, 0, 1)! == cold
	assert search(root, 'shop', query, '', 0, 1)! == all
	os.rm(storage.private_sqlite_path(root, database('shop'))!)!
	assert search(root, 'shop', query, '', 0, 1)! == all
	assert search(root, 'shop', query, a, 0, 1)! == cold
}

fn test_only_local_committed_messages_and_model_replies_are_indexed() ! {
	root := search_root()
	defer { os.rmdir_all(root) or {} }
	source := rand.uuid_v4()
	room_edit(root, 'shop', source, 0, 'create', 'Initial')!
	mut prompt := edit(source, 1, 'generate')
	prompt['provider'] = 'privateprovider'
	prompt['contextDigest'] = sha('context')
	prompt['policyDigest'] = sha('policy')
	prompt['prompt'] = 'Compare parcels'
	task := durable.generate(root, 'shop', actor(), prompt)!
	assert durable.generate(root, 'shop', actor(), prompt)! == task
	task_id := str_field(task.as_map(), 'taskId')
	claim := durable.claim(root, 'shop', actor(), source, task_id)!
	lease := str_field(claim.as_map(), 'lease')
	pending := search(root, 'shop', 'parcels', source, 0, 20)!
	assert field(pending.as_map(), 'indexedThrough').int() == 3
	assert matches(pending).len == 1 && str_field(matches(pending)[0].as_map(), 'role') == 'user'
	durable.respond(root, 'shop', actor(), source, task_id, lease, {
		'text':         json2.Any('Two matching parcels')
		'model':        json2.Any('privateidentifier')
		'inputTokens':  json2.Any(23)
		'outputTokens': json2.Any(5)
	})!
	child := rand.uuid_v4()
	mut fork := edit(child, 0, 'fork')
	fork['sourceId'] = source
	fork['sourceRevision'] = 4
	fork['title'] = 'Branch'
	durable.apply(root, 'shop', actor(), fork)!
	room_edit(root, 'shop', source, 4, 'reset', '')!
	room_edit(root, 'shop', child, 1, 'message', 'Local branch')!
	all := search(root, 'shop', 'parcels', '', 0, 20)!
	assert matches(all).len == 2
	assert matches(all).all(str_field(it.as_map(), 'id') == source)
	assert matches(search(root, 'shop', 'parcels', child, 0, 20)!).len == 0
	assert matches(search(root, 'shop', 'Local', child, 0, 20)!).len == 1
	answer := matches(search(root, 'shop', 'matching', source, 0, 20)!)[0].as_map()
	assert str_field(answer, 'role') == 'assistant' && field(answer, 'revision').int() == 4
	for hidden in [lease, 'privateprovider', 'privateidentifier', task_id, 'running'] {
		assert !encode(all).contains(hidden)
		assert matches(search(root, 'shop', hidden, '', 0, 20)!).len == 0
	}
}

fn test_search_indexes_reset_messages_once_in_the_source_and_keeps_history() ! {
	root := search_root()
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	room_edit(root, 'shop', id, 0, 'create', 'Session')!
	room_edit(root, 'shop', id, 1, 'message', 'Earlier task')!
	mut reset := edit(id, 2, 'reset')
	reset['message'] = 'Continue deliveries'
	durable.apply(root, 'shop', actor(), reset)!
	cold := matches(search(root, 'shop', 'deliveries', '', 0, 20)!)
	assert cold.len == 1
	hit := cold[0].as_map()
	assert str_field(hit, 'role') == 'user' && field(hit, 'revision').int() == 3
	assert str_field(hit, 'snippet') == 'Continue deliveries'
	mut fork := edit(rand.uuid_v4(), 0, 'fork')
	fork['sourceId'] = id
	fork['sourceRevision'] = 3
	fork['title'] = 'Branch'
	durable.apply(root, 'shop', actor(), fork)!
	room_edit(root, 'shop', id, 3, 'reset', '')!
	assert matches(search(root, 'shop', 'deliveries', '', 0, 20)!) == cold
	assert matches(search(root, 'shop', 'deliveries', id, 3, 20)!).len == 0
	assert matches(search(root, 'shop', 'earlier', id, 3, 20)!).len == 1
}

fn test_clips_unicode_snippets_near_product_match_and_ranks_before_limiting() ! {
	root := search_root()
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	room_edit(root, 'shop', id, 0, 'create', 'Text')!
	room_edit(root, 'shop', id, 1, 'message', '界'.repeat(340) + ' needle ' + '終'.repeat(330))!
	product := matches(search(root, 'shop', 'needle', '', 0, 10)!)[0].as_map()
	assert str_field(product, 'snippet') == '…' + '界'.repeat(47) + ' needle ' + '終'.repeat(244)
	history := matches(search(root, 'shop', 'needle', id, 0, 10)!)[0].as_map()
	assert str_field(history, 'snippet') == '界'.repeat(300)
	room_edit(root, 'shop', id, 2, 'message', 'cargo cargo cargo')!
	room_edit(root, 'shop', id, 3, 'message', 'update '.repeat(50) + 'cargo')!
	page := search(root, 'shop', 'cargo', '', 0, 1)!
	assert field(page.as_map(), 'more').bool()
	assert field(matches(page)[0].as_map(), 'revision').int() == 3
}

fn parallel_lookup(root string) int {
	page := search(root, 'shop', 'item', '', 0, 100) or { return -1 }
	return matches(page).len
}

fn test_multipage_catch_up_and_atomic_rollback_preserve_partial_cursor() ! {
	root := search_root()
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	room_edit(root, 'shop', id, 0, 'create', 'Test')!
	room_edit(root, 'shop', id, 1, 'message', 'First item')!
	assert matches(search(root, 'shop', 'item', '', 0, 1)!).len == 1
	for i in 2 .. 260 {
		room_edit(root, 'shop', id, i, 'message', 'Next item ' + i.str())!
	}
	mut db := storage.private_sqlite_writer(root, database('shop'))!
	defer { db.close() }
	db.exec("CREATE TRIGGER stop_cursor BEFORE UPDATE ON cursors BEGIN SELECT RAISE(ABORT,'test abort'); END;")!
	if _ := search(root, 'shop', 'item', '', 0, 20) {
		assert false, 'Ignored failed cursor update'
	}
	assert db.query('SELECT through FROM cursors', [])! == [['2']]
	assert db.query('SELECT count(*) FROM messages', [])! == [['1']]
	assert db.query("SELECT count(*) FROM message_search WHERE message_search MATCH 'next'", [])! == [['0']]
	db.exec('DROP TRIGGER stop_cursor;')!
	first := spawn parallel_lookup(root)
	second := spawn parallel_lookup(root)
	a := first.wait()
	b := second.wait()
	assert a == 100 && b == 100
	page := search(root, 'shop', 'item', '', 0, 100)!
	assert matches(page).len == 100 && field(page.as_map(), 'more').bool()
	assert db.query('SELECT through FROM cursors', [])! == [['260']]
	assert db.query('SELECT count(*) FROM messages', [])! == [['259']]
	assert db.query("SELECT count(*) FROM message_search WHERE message_search MATCH 'next'", [])! == [['258']]
	// A warm read must not rewrite the cursor or replay existing messages.
	db.exec("CREATE TRIGGER no_replay BEFORE INSERT ON cursors BEGIN SELECT RAISE(ABORT,'replayed'); END;")!
	assert search(root, 'shop', 'item', '', 0, 100)! == page
	os.rm(storage.private_sqlite_path(root, chord.database)!)!
	assert matches(search(root, 'shop', 'item', '', 0, 1)!).len == 0
	assert db.query('SELECT count(*) FROM message_search', [])! == [['0']]
}

fn test_restored_replaced_and_removed_sources_cannot_return_stale_text() ! {
	root := search_root()
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	room_edit(root, 'shop', id, 0, 'create', 'Original')!
	source := storage.private_sqlite_path(root, chord.database)!
	backup := os.join_path(root, 'at-revision-one.sqlite')
	os.cp(source, backup)!
	room_edit(root, 'shop', id, 1, 'message', 'Lost branch')!
	assert matches(search(root, 'shop', 'lost', '', 0, 1)!).len == 1
	// Replace the transcript at the same revision, keeping the original
	// derived database. A length-only bookmark would miss the new branch.
	os.cp(backup, source)!
	room_edit(root, 'shop', id, 1, 'message', 'Restored branch')!
	assert matches(search(root, 'shop', 'restored', '', 0, 10)!).len == 1
	assert matches(search(root, 'shop', 'lost', id, 0, 1)!).len == 0
	os.cp(backup, source)!
	shorter := search(root, 'shop', 'branch', id, 0, 10)!
	assert field(shorter.as_map(), 'indexedThrough').int() == 1
	assert matches(shorter).len == 0
	room_edit(root, 'shop', id, 1, 'message', 'Survivor')!
	assert matches(search(root, 'shop', 'survivor', id, 0, 1)!).len == 1
	os.rm(storage.private_sqlite_path(root, database('shop'))!)!
	assert matches(search(root, 'shop', 'survivor', '', 0, 1)!).len == 1
	os.rm(source)!
	if _ := search(root, 'shop', 'survivor', id, 0, 1) {
		assert false, 'Found missing transcript'
	}
	assert matches(search(root, 'shop', 'survivor', '', 0, 1)!).len == 0
	assert !os.exists(source)
	mut db := storage.private_sqlite_reader(root, database('shop'))!
	defer { db.close() }
	for table in ['cursors', 'messages', 'message_search'] {
		assert db.query('SELECT count(*) FROM ' + table, [])! == [['0']]
	}
}

fn test_tampered_index_text_is_never_served_as_a_real_message() ! {
	root := search_root()
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	room_edit(root, 'shop', id, 0, 'create', 'Room')!
	room_edit(root, 'shop', id, 1, 'message', 'Original transcript')!
	assert matches(search(root, 'shop', 'original', '', 0, 10)!).len == 1
	mut db := storage.private_sqlite_writer(root, database('shop'))!
	defer { db.close() }
	db.exec("UPDATE message_search SET message='Not committed'")!
	if _ := search(root, 'shop', 'committed', '', 0, 10) {
		assert false, 'Returned a fabricated excerpt'
	}
	assert matches(search(root, 'shop', 'original', '', 0, 10)!).len == 1
	assert matches(search(root, 'shop', 'committed', '', 0, 10)!).len == 0
}
