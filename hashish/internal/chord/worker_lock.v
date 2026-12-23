module chord

import hashish.internal.model { digest }
import hashish.internal.sqlite
import hashish.internal.storage { private_sqlite_writer }
import json2

// Adaptation of Chord's single-owner worker lock. Keep one RESERVED SQLite
// lock per address on a dedicated private file. Closing the handle or losing
// the process releases it without a PID check, a timer or a stale-file unlink.
// The transaction never writes. Keep the inode stable for competing openers.
pub struct WorkerLock {
mut:
	db &sqlite.Connection
}

fn worker_lock_path(product string, id string, actor string, user string) !string {
	parts := [product, id, actor, user]
	for part in parts { key(part)! }
	name := digest(json2.Any(parts.map(json2.Any(it))))[7..]
	return '.hashstack/worker-' + name + '.sqlite'
}

pub fn lock_worker(root string, product string, id string, actor string, user string) !WorkerLock {
	file := worker_lock_path(product, id, actor, user)!
	mut db := private_sqlite_writer(root, file)!
	db.exec('PRAGMA trusted_schema = OFF; PRAGMA busy_timeout = 0; BEGIN IMMEDIATE;') or {
		db.close()
		return error('Worker lock unavailable')
	}
	return WorkerLock{db}
}

pub fn (mut owner WorkerLock) release() {
	owner.db.close()
}
