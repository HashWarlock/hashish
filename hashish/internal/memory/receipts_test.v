module memory

import hashish.internal.storage { connect_sqlite, object_from }
import os
import rand

fn test_lifecycle_does_not_return_a_receipt_for_an_ignored_insert() ! {
	root := os.join_path(os.temp_dir(), 'hs-lifecycle-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	opening := object_from('{"id":"C","stage":"design","description":"Plan"}', 'test')!
	memory_tool(root, 'shop', 'team', 'case.open', opening)!
	mut db := connect_sqlite(lifecycle_path(root)!, storage.sqlite_read_write_create)!
	defer { db.close() }
	db.exec('CREATE TRIGGER suppress BEFORE INSERT ON events BEGIN SELECT RAISE(IGNORE); END')!
	msg := object_from('{"id":"C","message":"Dropped"}', 'test')!
	memory_tool(root, 'shop', 'team', 'case.message', msg) or {
		assert err.msg() == 'Lifecycle event was not recorded'
		assert db.query('SELECT action FROM events', [])! == [['case.open']]
		return
	}
	assert false, 'Returned a receipt for a suppressed message'
}
