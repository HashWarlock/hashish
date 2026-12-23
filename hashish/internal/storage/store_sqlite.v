module storage

import hashish.internal.sqlite
import os

pub const sqlite_read_only = 1
pub const sqlite_read_write = 2
pub const sqlite_read_write_create = sqlite_read_write | 4

pub fn connect_sqlite(path string, mode int) !&sqlite.Connection {
	return sqlite.open(path, mode)
}

// SQLite can open its sidecars even on reads. Apply the same protections to
// every file of a durable private store before handing its path to SQLite.
pub fn private_sqlite_path(root string, database string) !string {
	path := local(root, database)!
	name := os.file_name(database).all_before('.')
	$if !windows {
		dir := os.dir(path)
		if os.exists(dir) && os.lstat(dir)!.mode & 0o022 != 0 {
			return error(name.capitalize() + ' directory writable by other users')
		}
	}
	for suffix in ['', '-journal', '-wal', '-shm'] {
		file := local(root, database + suffix)!
		info := os.lstat(file) or {
			if os.is_not_exist(err) { continue }
			return err
		}
		if info.get_filetype() != .regular || info.nlink > 1 {
			return error('Unsafe ' + name + ' file')
		}
	}
	return path
}

// The first read after an interrupted commit may need to roll back a hot
// journal. Let SQLite recover existing files without granting CREATE. Keep
// application SQL read-only. Callers choose their snapshot transaction.
pub fn private_sqlite_reader(root string, database string) !&sqlite.Connection {
	path := private_sqlite_path(root, database)!
	mut db := connect_sqlite(path, sqlite_read_write)!
	db.exec('PRAGMA trusted_schema = OFF; PRAGMA busy_timeout = 5000; PRAGMA query_only = ON;') or {
		db.close()
		return err
	}
	return db
}

pub fn private_sqlite_writer(root string, database string) !&sqlite.Connection {
	path := private_sqlite_path(root, database)!
	os.mkdir_all(os.dir(path), mode: 0o700)!
	ignore := local(root, '.hashstack/.gitignore')!
	if !os.exists(ignore) {
		write_new(ignore, '*\n') or {
			if !os.is_file(ignore) { return err }
		}
	}
	mut db := connect_sqlite(path, sqlite_read_write_create)!
	$if !windows {
		os.chmod(path, 0o600) or {
			db.close()
			return err
		}
	}
	return db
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
