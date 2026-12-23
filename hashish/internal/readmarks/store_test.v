module readmarks

import hashish.internal.model { sha }
import hashish.internal.storage
import os
import rand

const room_a = '3833768e-9509-40ab-a88b-9ed2909633b9'
const room_b = '2a7249cd-4c11-4a92-92df-58a9d12bac34'

fn fixture_root() string {
	return os.join_path(os.temp_dir(), 'hashish-readmarks-' + rand.uuid_v4())
}

fn test_marks_survive_reopen_and_are_private_by_viewer_product_and_room() ! {
	root := fixture_root()
	defer { os.rmdir_all(root) or {} }
	viewer := sha('first reviewer')
	other := sha('second reviewer')
	product := 'private-product'
	assert read(root, product, viewer)!.len == 0
	assert advance(root, product, viewer, room_a, 0)! == 0
	assert !os.exists(root)
	assert advance(root, product, viewer, room_a, 5)! == 5
	assert advance(root, product, viewer, room_a, 9)! == 9
	assert advance(root, product, viewer, room_b, 0)! == 0
	assert read(root, product, other)!.len == 0
	assert read(root, 'elsewhere', viewer)!.len == 0
	assert read(root, product, viewer)! == {room_a: 9}
	assert advance(root, product, other, room_a, 17)! == 17
	assert advance(root, 'elsewhere', viewer, room_a, 33)! == 33
	assert advance(root, product, viewer, room_b, 12)! == 12
	assert read(root, product, viewer)! == {room_a: 9, room_b: 12}
	assert read(root, product, other)! == {room_a: 17}
	assert read(root, 'elsewhere', viewer)! == {room_a: 33}
	path := storage.private_sqlite_path(root, database)!
	$if !windows {
		assert os.lstat(path)!.mode & 0o777 == 0o600
	}
	bytes := os.read_file(path)!
	assert !bytes.contains(viewer) && !bytes.contains(other) && !bytes.contains(product)
	assert !os.exists(os.join_path(root, '.hashstack', 'vroom.sqlite'))
	// Refreshes, stale tabs and missing answers leave the database untouched.
	for stale in [9, 5, 0, 8] {
		assert advance(root, product, viewer, room_a, stale)! == 9
	}
	assert os.read_file(path)! == bytes
	assert advance(root, product, viewer, room_a, 2147483647)! == 2147483647
	assert advance(root, product, viewer, room_a, 1)! == 2147483647
	assert read(root, product, viewer)! == {room_a: 2147483647, room_b: 12}
}

fn test_invalid_read_mark_inputs_never_create_state() {
	root := fixture_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('viewer')
	for bad in ['', 'user@example.com', user.to_upper(), user + 'a', 'sha256:' + 'g'.repeat(64)] {
		if _ := read(root, 'shop', bad) { assert false }
		if _ := advance(root, 'shop', bad, room_a, 1) { assert false }
	}
	for bad in ['', 'Upper', '-shop', 'shop-', 'a--b', ' ', 'shop/other', 'x'.repeat(129), 'x\x00'] {
		if _ := read(root, bad, user) { assert false }
		if _ := advance(root, bad, user, room_a, 1) { assert false }
	}
	for bad in ['', 'room', room_a.to_upper(), room_a + 'x', 'x'.repeat(36), room_a.replace('-', '0')] {
		if _ := advance(root, 'shop', user, bad, 1) { assert false }
		if _ := advance(root, 'shop', user, bad, 0) { assert false }
	}
	for bad in ['', root + '\x00suffix', root + '\xff'] {
		if _ := read(bad, 'shop', user) { assert false }
		if _ := advance(bad, 'shop', user, room_a, 1) { assert false }
	}
	if _ := advance(root, 'shop', user, room_a, -1) { assert false }
	assert !os.exists(root)
}

fn competing_mark(root string, answer int) int {
	return advance(root, 'shop', sha('viewer'), room_a, answer) or { -1 }
}

fn test_two_tabs_cannot_lose_the_later_observation() ! {
	root := fixture_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('viewer')
	assert advance(root, 'shop', user, room_a, 1)! == 1
	a := spawn competing_mark(root, 7)
	b := spawn competing_mark(root, 12)
	older := a.wait()
	newer := b.wait()
	assert older in [7, 12] && newer == 12
	assert read(root, 'shop', user)! == {room_a: 12}
}

fn test_failed_validation_rolls_back_both_initialization_and_insert() ! {
	root := fixture_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('viewer')
	scope := viewer_scope(root, 'shop', user)!
	// Bypass the API's room preflight to exercise post-write validation.
	// A string of 36 bytes fits the column but is not a canonical UUID.
	if _ := save(root, scope, 'x'.repeat(36), 3) { assert false }
	mut db := storage.private_sqlite_reader(root, database)!
	assert db.query('PRAGMA user_version', [])! == [['0']]
	assert db.query('PRAGMA application_id', [])! == [['0']]
	assert db.query('SELECT name FROM sqlite_master', [])!.len == 0
	db.close()
	assert read(root, 'shop', user)!.len == 0
	assert advance(root, 'shop', user, room_a, 4)! == 4
	if _ := save(root, scope, 'x'.repeat(36), 8) { assert false }
	assert read(root, 'shop', user)! == {room_a: 4}
}

fn expect_store_error(root string) {
	user := sha('viewer')
	if _ := read(root, 'shop', user) {
		assert false
	} else {
		assert err.msg() == storage_error
	}
	for answer in [0, 1, 50] {
		if _ := advance(root, 'shop', user, room_a, answer) {
			assert false
		} else {
			assert err.msg() == storage_error
		}
	}
}

fn test_invalid_stored_values_are_never_coerced_or_overwritten() ! {
	root := fixture_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('viewer')
	advance(root, 'shop', user, room_a, 3)!
	advance(root, 'shop', sha('peer'), room_b, 7)!
	path := storage.private_sqlite_path(root, database)!
	for bad in ['0', '-1', '2147483648', '1.5', 'unknown', 'abc\x00hidden'] {
		mut db := storage.private_sqlite_writer(root, database)!
		db.exec('PRAGMA ignore_check_constraints=ON; BEGIN IMMEDIATE;')!
		update := db.prepare('UPDATE read_marks SET answer=? WHERE room=?')!
		update.insert_one([bad, room_a], 'Fixture setup failed')!
		update.close()
		db.commit()!
		db.close()
		before := os.read_file(path)!
		expect_store_error(root)
		assert os.read_file(path)! == before
		assert read(root, 'shop', sha('peer'))! == {room_b: 7}
	}
	mut db := storage.private_sqlite_writer(root, database)!
	db.exec('PRAGMA ignore_check_constraints=ON; BEGIN IMMEDIATE;')!
	update := db.prepare('UPDATE read_marks SET answer=3,room=? WHERE room=?')!
	update.insert_one([room_a.to_upper(), room_a], 'Fixture setup failed')!
	update.close()
	db.commit()!
	db.close()
	if _ := read(root, 'shop', user) { assert false }
}

fn test_foreign_schema_triggers_and_corrupt_files_are_rejected() ! {
	for sql in ['PRAGMA user_version=2', 'PRAGMA application_id=0',
		'CREATE TRIGGER unexpected AFTER INSERT ON read_marks BEGIN DELETE FROM read_marks; END;'] {
		root := fixture_root()
		defer { os.rmdir_all(root) or {} }
		advance(root, 'shop', sha('viewer'), room_a, 1)!
		mut db := storage.private_sqlite_writer(root, database)!
		db.exec(sql)!
		db.close()
		expect_store_error(root)
	}
	root := fixture_root()
	defer { os.rmdir_all(root) or {} }
	mut db := storage.private_sqlite_writer(root, database)!
	db.exec("CREATE TABLE other(value TEXT); INSERT INTO other VALUES ('preserve')")!
	db.close()
	path := storage.private_sqlite_path(root, database)!
	before := os.read_file(path)!
	expect_store_error(root)
	assert os.read_file(path)! == before
	os.write_file(path, 'damaged database'.repeat(32))!
	damaged := os.read_file(path)!
	expect_store_error(root)
	assert os.read_file(path)! == damaged
}

fn test_links_cannot_redirect_read_marks_or_their_journals() ! {
	root := fixture_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('viewer')
	advance(root, 'shop', user, room_a, 7)!
	path := storage.private_sqlite_path(root, database)!
	target := os.join_path(root, 'protected')
	os.write_file(target, 'private')!
	for suffix in ['-wal', '-journal', '-shm'] {
		os.link(target, path + suffix)!
		expect_store_error(root)
		os.rm(path + suffix)!
	}
	assert os.read_file(target)! == 'private'
	assert read(root, 'shop', user)! == {room_a: 7}
	os.link(path, os.join_path(root, 'alias'))!
	expect_store_error(root)
}
