module chord

import hashish.internal.model { sha }
import hashish.internal.storage { connect_sqlite, private_sqlite_path, private_sqlite_writer }
import json2
import os
import rand

// Leave a genuine hot journal by exiting the child with a write transaction
// still open. A small cache forces SQLite to spill dirty pages before COMMIT.
fn testsuite_begin() {
	if os.args.len != 2 || os.args[1] != '--chord-interrupt-writer' { return }
	root := os.getwd()
	if !os.file_name(root).starts_with('chord-crash-') { exit(2) }
	db := private_sqlite_writer(root, database) or { exit(3) }
	db.exec("PRAGMA journal_mode=DELETE;
		PRAGMA synchronous=FULL;
		PRAGMA cache_size=3;
		PRAGMA cache_spill=ON;
		BEGIN IMMEDIATE;
		UPDATE chord_commits SET request_id='aborted';
		UPDATE chord_versions SET body=zeroblob(1048576);") or { exit(4) }
	exit(42)
}

fn test_lookup_recovers_a_hot_journal_before_a_retry() ! {
	root := os.join_path(os.temp_dir(), 'chord-crash-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	docs := {'summary': json2.Any('committed')}
	commit(root, 'product', 'room', 0, 'request', sha('first'), docs, [])!
	mut writer := os.new_process(os.executable())
	defer { writer.close() }
	writer.set_work_folder(root)
	writer.set_args(['--chord-interrupt-writer'])
	writer.wait()
	assert writer.code == 42, 'Writer did not reach the interrupted transaction'
	path := private_sqlite_path(root, database)!
	assert os.file_size(path + '-journal') > 512

	// Verify this scenario actually needs recovery. A clean journal or a
	// transaction that never spilled pages would let a read-only open work.
	mut probe := connect_sqlite(path, storage.sqlite_read_only)!
	if _ := probe.query('PRAGMA user_version', []) {
		probe.close()
		assert false, 'Expected a hot rollback journal'
	}
	probe.close()

	assert lookup(root, 'product', 'room', 'request', sha('first'))! == Receipt{1,true}
	assert !lookup(root, 'product', 'room', 'aborted', sha('first'))!.duplicate
	assert read(root, 'product', 'room')!.docs == docs
	assert commit(root, 'product', 'room', 0, 'request', sha('first'), docs, [])! == Receipt{1,true}
	assert commit(root, 'product', 'room', 1, 'second', sha('second'), docs, [])! == Receipt{2,false}
}

fn test_recovery_reader_keeps_queries_read_only_and_checks_sidecars() ! {
	root := os.join_path(os.temp_dir(), 'chord-reader-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	docs := {'summary': json2.Any('committed')}
	commit(root, 'product', 'room', 0, 'request', sha('first'), docs, [])!
	path := private_sqlite_path(root, database)!
	mut db, exists := reader(root)!
	defer { db.close() }
	assert exists
	assert db.query('PRAGMA query_only', [])! == [['1']]
	mut rejected := false
	db.exec('DELETE FROM chord_commits') or { rejected = true }
	assert rejected
	assert latest(db, 'product', 'room')! == 1
	db.close()
	$if !windows {
		target := os.join_path(root, 'other')
		os.write_file(target, 'must remain untouched')!
		os.symlink(target, path + '-journal')!
		if _ := lookup(root, 'product', 'room', 'request', sha('first')) {
			assert false, 'Accepted a symlink as a rollback journal'
		}
		assert os.read_file(target)! == 'must remain untouched'
	}
}
