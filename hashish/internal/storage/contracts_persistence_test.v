module storage

import hashish.internal.contracts
import os
import rand

fn test_sqlite_native_limits_and_status_codes() {
	for size in [-1, 0, 1, 2147483647, max_int] {
		n := contracts.sqlite_bytes(size)
		if size >= 0 && size <= 2147483647 {
			assert n == size
		} else {
			assert n == -1
		}
	}
	assert contracts.sqlite_parameter(0) == 1
	assert contracts.sqlite_parameter(2147483646) == 2147483647
	for status in [i32(-1), 0, 5, 19, 100, 101, 102] {
		read, complete := contracts.sqlite_query_step(status)
		assert read == (status == 100)
		assert complete == (status == 101)
		assert contracts.sqlite_completed(status, 0) == complete
		assert !contracts.sqlite_completed(status, 5)
		assert contracts.sqlite_inserted(status, 0, 1, false) == complete
		assert !contracts.sqlite_inserted(status, 0, 2, false)
		assert !contracts.sqlite_inserted(status, 0, 1, true)
		assert !contracts.sqlite_inserted(status, 5, 1, false)
		assert contracts.sqlite_committed(true, status, true) == (status == 0)
		assert !contracts.sqlite_committed(false, status, true)
		assert !contracts.sqlite_committed(true, status, false)
	}
}

fn test_sqlite_rejects_invalid_open_before_creating_a_file() ! {
	path := os.join_path(os.temp_dir(), 'hs-sqlite-' + rand.uuid_v4())
	defer { os.rm(path) or {} }
	for mode in [-1, 0, 3, 4, 5, 7, max_int] {
		assert contracts.sqlite_open_flags(mode, path.len, false) == 0
		if mut db := connect_sqlite(path, mode) {
			db.close()
			assert false, 'Opened database with mode ${mode}'
		}
	}
	for name in ['', path + '\x00hidden'] {
		if mut db := connect_sqlite(name, sqlite_read_write_create) {
			db.close()
			assert false, 'Opened an empty or truncated database name'
		}
	}
	assert !os.exists(path)
}

fn test_sqlite_read_write_requires_an_existing_file() ! {
	path := os.join_path(os.temp_dir(), 'hs-sqlite-' + rand.uuid_v4())
	defer { os.rm(path) or {} }
	assert contracts.sqlite_open_flags(sqlite_read_write, path.len, false) == 2
	assert contracts.sqlite_open_flags(sqlite_read_write, 0, false) == 0
	assert contracts.sqlite_open_flags(sqlite_read_write, path.len, true) == 0
	if mut db := connect_sqlite(path, sqlite_read_write) {
		db.close()
		assert false, 'Opened a missing file without SQLITE_OPEN_CREATE'
	}
	assert !os.exists(path)
	mut created := connect_sqlite(path, sqlite_read_write_create)!
	created.exec('PRAGMA user_version=1')!
	created.close()
	mut existing := connect_sqlite(path, sqlite_read_write)!
	defer { existing.close() }
	assert existing.query('PRAGMA user_version', [])! == [['1']]
	existing.exec('PRAGMA user_version=2')!
	assert existing.query('PRAGMA user_version', [])! == [['2']]
}

fn test_sqlite_requires_complete_bindings_and_explicit_writes() ! {
	mut db := connect_sqlite(':memory:', sqlite_read_write_create)!
	defer { db.close() }
	db.exec('CREATE TABLE t (a TEXT NOT NULL, b TEXT NOT NULL)')!
	stmt := db.prepare('INSERT INTO t VALUES (?, ?)')!
	defer { stmt.close() }
	mut rejected := false
	stmt.insert_one(['auto', 'commit'], 'Missing row') or { rejected = true }
	assert rejected
	db.exec('BEGIN')!
	stmt.insert_one(['first', 'with\x00nul'], 'Missing row')!
	// sqlite3_reset keeps bindings. Omitting the second parameter would
	// otherwise copy the previous value into another row.
	rejected = false
	stmt.insert_one(['second'], 'Missing row') or { rejected = true }
	assert rejected
	if _ := db.query('DELETE FROM t', []) {
		assert false, 'Query API accepted a write'
	}
	db.commit()!
	assert db.query('SELECT * FROM t', [])! == [['first', 'with\x00nul']]
}

fn test_sqlite_rejects_failed_commit_even_after_completed_insert() ! {
	mut db := connect_sqlite(':memory:', sqlite_read_write_create)!
	defer { db.close() }
	db.exec('PRAGMA foreign_keys = ON;
		CREATE TABLE parent (id INTEGER PRIMARY KEY);
		CREATE TABLE child (ref INTEGER REFERENCES parent(id) DEFERRABLE INITIALLY DEFERRED);
		BEGIN')!
	stmt := db.prepare('INSERT INTO child VALUES (?)')!
	defer { stmt.close() }
	stmt.insert_one(['7'], 'Missing row')!
	db.commit() or {
		assert err.msg().to_lower().contains('foreign key')
		db.exec('ROLLBACK')!
		assert db.query('SELECT count(*) FROM child', [])! == [['0']]
		return
	}
	assert false, 'Commit accepted a deferred foreign key violation'
}
