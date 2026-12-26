module storage

import hashish.internal.contracts
import hashish.internal.nativefs
import hashish.internal.sqlite
import os

// A host-selected, private local directory. No path, database selection or
// access mode comes from an individual request. Never initialize a missing
// database during a read, write or migration.
pub fn open_pi_file(root string, name string, mode string) !&sqlite.Connection {
	denied := 'Invalid Durable SQLite store'
	if root == '' || root.contains('\x00') || name.len !in 8 .. 129 || !name.ends_with('.sqlite')
		|| !name[0].is_alnum() || !name.bytes().all(it.is_alnum() || it in [45, 46, 95])
		|| !windows_component(name) || mode !in ['create', 'read', 'write'] {
		return error(denied)
	}
	base := os.abs_path(root)
	if !os.is_dir(base) || os.is_link(base) { return error(denied) }
	$if !windows {
		if os.lstat(base)!.mode & 0o077 != 0 { return error(denied) }
	}
	path := private_sqlite_path(base, name)!
	if mode == 'create' {
		for suffix in ['-journal', '-wal', '-shm'] {
			if os.exists(path + suffix) { return error(denied) }
		}
		create := $if windows { nativefs.write_new } $else { nativefs.write_private }
		written, closed := create(path, '')!
		if !contracts.write_complete(0, written, closed) { return error(denied) }
	}
	access := if mode == 'read' { sqlite_read_only } else { sqlite_read_write }
	mut db := connect_sqlite(path, access)!
	mut ok := false
	defer { if !ok { db.close() } }
	db.limit_length(8 * 1024 * 1024)!
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA temp_store=MEMORY;')!
	if mode == 'read' {
		db.exec('PRAGMA query_only=ON;')!
	} else {
		// Pi's schema has no foreign keys. During the v2 tasks rebuild,
		// prevent an unrelated table from cascading a DROP into its rows.
		db.exec('PRAGMA synchronous=FULL; PRAGMA foreign_keys=OFF;')!
	}
	ok = true
	return db
}
