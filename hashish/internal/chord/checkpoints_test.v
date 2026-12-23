module chord

import hashish.internal.model { sha }
import hashish.internal.storage { private_sqlite_writer }
import json2
import os
import rand

fn test_checkpoint_batches_and_pinned_snapshot() ! {
	root := os.join_path(os.temp_dir(), 'checkpoint-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut missing := read_view(root)!
	assert missing.checkpoints('demo', {'a': 1})!.len == 0
	missing.close()
	assert !os.exists(root)
	mut cursors := {'missing': 9}
	for i in 0 .. 131 {
		id := 'room-' + i.str()
		cursors[id] = 1
		commit(root, 'demo', id, 0, 'add', sha(id), {'x': json2.Any(id)}, [])!
	}
	commit(root, 'other', 'room-0', 0, 'add', sha('other'), {'x':json2.Any('other')}, [])!
	// Allow a writer to commit while a projection is reading a snapshot.
	mut db := private_sqlite_writer(root, database)!
	db.exec('PRAGMA journal_mode=WAL')!
	db.close()
	mut view := read_view(root)!
	defer { view.close() }
	original := view.checkpoints('demo', cursors)!
	assert original.len == 131
	assert original['room-0'].len == 32
	assert original['room-0'] != view.checkpoints('other', cursors)!['room-0']
	commit(root, 'demo', 'room-1', 1, 'change', sha('c'), {'x':json2.Any('new')}, [])!
	assert view.checkpoints('demo', {'room-1':2})!.len == 0
	assert view.select_docs('demo', 'room-1', ['x'])!.revision == 1
	assert view.watch('demo', 'room-1', 0, 10)!.len == 1
	assert view.list('demo', 'x')!.all(it.revision == 1)
	mut latest_view := read_view(root)!
	defer { latest_view.close() }
	assert latest_view.checkpoints('demo', cursors)! == original
	assert latest_view.checkpoints('demo', {'room-1':2})!['room-1'].len == 32
	assert latest_view.watch('demo', 'room-1', 0, 10)!.len == 2
	if _ := view.checkpoints('demo', {'x': 0}) { assert false }
	if _ := view.checkpoints('demo', {'': 1}) { assert false }
}

fn test_v1_read_and_retry_do_not_migrate_and_new_commit_adds_generation() ! {
	root := os.join_path(os.temp_dir(), 'checkpoint-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut db := private_sqlite_writer(root, database)!
	db.exec(schema_v1.replace("  generation TEXT NOT NULL DEFAULT '',", ''))!
	assert !has_generations(db)!
	db.exec("INSERT INTO chord_commits VALUES('demo','a',1,'create','" + sha('one') + "',1,2);
		INSERT INTO chord_versions VALUES('demo','a',1,'x',0,'1');
		INSERT INTO chord_heads VALUES('demo','a','x',1);")!
	db.close()
	assert commit(root, 'demo', 'a', 0, 'create', sha('one'), {'x':json2.Any(1)}, [])!.duplicate
	mut old := read_view(root)!
	assert !has_generations(old.db)!
	assert old.select_docs('demo', 'a', ['x'])!.revision == 1
	assert old.checkpoints('demo', {'a':1})!.len == 0
	old.close()
	commit(root, 'demo', 'a', 1, 'update', sha('two'), {'x':json2.Any(2)}, [])!
	mut current := read_view(root)!
	defer { current.close() }
	assert current.checkpoints('demo', {'a':1})!.len == 0
	assert current.checkpoints('demo', {'a':2})!['a'].len == 32
	assert current.watch('demo', 'a', 0, 8)!.len == 2
}
