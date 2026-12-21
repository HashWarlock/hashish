module storage

import hashish.internal.sqlite

pub const sqlite_read_only = 1
pub const sqlite_read_write_create = 2 | 4

pub fn connect_sqlite(path string, mode int) !&sqlite.Connection {
	return sqlite.open(path, mode)
}

// Windows SQLite handles prevent replacing an open index. Release the file
// after copying its committed pages, preserving the reader's old snapshot
// across sync. Never use this for writable state.
fn detached_snapshot(path string) !&sqlite.Connection {
	mut file := connect_sqlite(path, sqlite_read_only)!
	defer { file.close() }
	mut snapshot := connect_sqlite(':memory:', sqlite_read_write_create)!
	mut opened := false
	defer {
		if !opened { snapshot.close() }
	}
	snapshot.backup_from(file)!
	snapshot.exec('PRAGMA query_only = ON')!
	opened = true
	return snapshot
}
