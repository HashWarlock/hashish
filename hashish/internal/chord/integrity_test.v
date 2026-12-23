module chord

import hashish.internal.model { sha }
import hashish.internal.storage { private_sqlite_writer }
import json2
import math
import os
import rand
import time

fn test_invalid_values_are_rejected_before_opening_store() ! {
	root := os.join_path(os.temp_dir(), 'chord-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	for name in ['', ' ', 'a\x00b', 'a\nb', 'x'.repeat(257)] {
		if _ := commit(root, 'p', 'r', 0, 'r1', sha('r1'), {name: json2.Any(true)}, []) {
			assert false
		}
		if _ := read(root, name, 'r') { assert false }
		if _ := read(root, 'p', name) { assert false }
	}
	mut deep := json2.Any(true)
	for _ in 0 .. 65 { deep = json2.Any([deep]) }
	for value in [json2.Any('x'.repeat(1048576)), json2.Any(math.nan()),
		json2.Any([json2.Any(math.inf(1))]), json2.Any(time.utc()), deep] {
		if _ := commit(root, 'p', 'r', 0, 'r1', sha('r1'), {'k': value}, []) {
			assert false, 'Invalid value was admitted'
		}
	}
	docs := {'k': json2.Any(true)}
	if _ := commit(root, 'p', 'r', 0, 'r1', sha('r1'), {}, []) { assert false }
	if _ := commit(root, 'p', 'r', 0, 'r1', sha('r1'), docs, ['k']) { assert false }
	if _ := commit(root, 'p', 'r', 0, 'r1', sha('r1'), docs, ['a', 'a']) { assert false }
	if _ := commit(root, 'p', 'r', 0, 'r1', 'bad', docs, []) { assert false }
	if _ := commit(root, 'p', 'r', -1, 'r1', sha('r1'), docs, []) { assert false }
	if _ := select_docs(root, 'p', 'r', []) { assert false }
	assert !os.exists(root)
}

fn test_rollback_includes_receipt_versions_heads_and_outbox() ! {
	root := os.join_path(os.temp_dir(), 'chord-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	original := {'a': json2.Any('initial')}
	commit(root, 'p', 'r', 0, 'r1', sha('r1'), original, [])!
	mut db := private_sqlite_writer(root, database)!
	db.exec("CREATE TRIGGER skip_head BEFORE INSERT ON chord_heads WHEN new.name='b'
		BEGIN SELECT RAISE(IGNORE); END;")!
	db.close()
	docs := {'a': json2.Any('changed'), 'b': json2.Any('later')}
	if _ := commit(root, 'p', 'r', 1, 'r2', sha('r2'), docs, []) {
		assert false
	} else {
		assert err.msg() == 'Missing Chord head'
	}
	assert !lookup(root, 'p', 'r', 'r2', sha('r2'))!.duplicate
	assert read(root, 'p', 'r')!.docs == original
	assert watch(root, 'p', 'r', 1, 10)!.len == 0
	mut repair := private_sqlite_writer(root, database)!
	repair.exec('DROP TRIGGER skip_head;')!
	repair.close()
	assert commit(root, 'p', 'r', 1, 'r2', sha('r2'), docs, [])! == Receipt{2, false}
	assert read(root, 'p', 'r')!.docs == docs
}

fn test_unsupported_schema_and_missing_watch_rows_fail_closed() ! {
	root := os.join_path(os.temp_dir(), 'chord-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	docs := {'a': json2.Any(1), 'b': json2.Any(2)}
	commit(root, 'p', 'r', 0, 'r1', sha('r1'), docs, [])!
	mut db := private_sqlite_writer(root, database)!
	db.exec("PRAGMA foreign_keys = OFF; DELETE FROM chord_versions WHERE name='a';")!
	db.close()
	if _ := watch(root, 'p', 'r', 0, 1) { assert false }
	if _ := read(root, 'p', 'r') { assert false }
	if _ := list(root, 'p', 'a') { assert false }
	if _ := metrics(root, 'p') { assert false }
	mut newer := private_sqlite_writer(root, database)!
	newer.exec('PRAGMA user_version=2;')!
	newer.close()
	if _ := read(root, 'p', 'r') { assert false }
	if _ := metrics(root, 'p') { assert false }
	if _ := commit(root, 'p', 'r', 1, 'r2', sha('r2'), docs, []) { assert false }
}

fn test_page_byte_limit_preserves_whole_commits() ! {
	root := os.join_path(os.temp_dir(), 'chord-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	docs := {
		'a': json2.Any('x'.repeat(1048565))
		'b': json2.Any('12345')
	}
	for n in 0 .. 5 {
		commit(root, 'p', 'r', n, n.str(), sha(n.str()), docs, [])!
	}
	page1 := watch(root, 'p', 'r', 0, 5)!
	assert page1.map(it.revision) == [1,2,3,4]
	assert page1.all(it.put.len == 2)
	page2 := watch(root, 'p', 'r', page1.last().revision, 5)!
	assert page2.map(it.revision) == [5]
	assert page2[0].put == docs
}
