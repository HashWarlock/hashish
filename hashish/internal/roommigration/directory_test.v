module roommigration

import hashish.internal.model { field, str_field }
import hashish.internal.nativefs
import hashish.internal.storage
import os
import rand

const saved_install = 'data.pre-reset-20261221-153012'

fn installation() !string {
	dir := os.join_path(os.real_path(os.temp_dir()), 'vroom-upgrade-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	make_store(os.join_path(dir, 'data', 'server'), 3)!
	return dir
}

fn make_store(path string, version int) ! {
	os.mkdir_all(path, mode: 0o700)!
	mut db := storage.open_pi_file(path, 'store.sqlite', 'create')!
	defer { db.close() }
	db.exec($embed_file('@VMODROOT/hashish/internal/durable/pi_documents.sql').to_string())!
	db.exec('INSERT INTO chord_store_schema VALUES(1,' + version.str() +
		'); INSERT INTO chord_meta VALUES(1,0,2,1,0);')!
}

fn refusal(root string, apply bool) !string {
	command(root, 'data', false, apply) or { return err.msg() }
	return error('Expected migration refusal')
}

fn installed_schema(data string) !int {
	mut db := storage.open_pi_file(os.join_path(data, 'server'), 'store.sqlite', 'read')!
	defer { db.close() }
	return db.query_limited('SELECT version FROM chord_store_schema', [], 1, 64)![0][0].int()
}

fn test_bad_worker_and_failed_preflight_preserve_all_originals() ! {
	root := installation()!
	defer { os.rmdir_all(root) or {} }
	data := os.join_path(root, 'data')
	make_store(os.join_path(data, 'workers', 'good'), 3)!
	make_store(os.join_path(data, 'workers', 'bad'), 4)!
	before := seal(data)!
	for apply in [false, true] {
		assert refusal(root, apply)! == wrong_schema
		assert os.ls(root)! == ['data']
		assert seal(data)! == before
	}
	for endpoint in ['server.sock', 'supervisor.sock', 'server.key', 'supervisor.key'] {
		file := os.join_path(data, endpoint)
		os.write_file(file, '')!
		assert refusal(root, true)! == busy
		os.rm(file)!
	}
	for name in ['', '..', 'data/sub', '/data', 'data\\path', 'a:b', 'con', 'data.'] {
		if _ := command(root, name, false, true) {
			assert false, name
		}
	}
	assert seal(data)! == before
}

fn test_untrusted_catalogs_are_refused_privately() ! {
	root := installation()!
	defer { os.rmdir_all(root) or {} }
	data := os.join_path(root, 'data')
	mut db := storage.open_pi_file(os.join_path(data, 'server'), 'store.sqlite', 'write')!
	db.exec('CREATE TRIGGER unwanted AFTER DELETE ON chord_outbox BEGIN DELETE FROM chord_meta; END')!
	db.close()
	assert refusal(root, true)! == invalid
	db = storage.open_pi_file(os.join_path(data, 'server'), 'store.sqlite', 'write')!
	db.exec('DROP TRIGGER unwanted; INSERT INTO chord_tables VALUES(\'hidden:secret\', \'{"table":"hidden:secret","table":"hidden:secret"}\')')!
	db.close()
	assert refusal(root, true)! == invalid
	assert installed_schema(data)! == 3
	assert os.ls(root)! == ['data']
}

fn test_ambiguous_stage_and_existing_backup_are_never_replaced() ! {
	root := installation()!
	defer { os.rmdir_all(root) or {} }
	stage := os.join_path(root, 'data.migrating')
	os.mkdir(stage, mode: 0o700)!
	assert refusal(root, true)! == conflict
	os.write_file(os.join_path(stage, mark), '')!
	assert refusal(root, true)! == conflict
	os.mkdir(os.join_path(root, saved_install), mode: 0o700)!
	mut rejected := false
	nativefs.move_recovery_directory(root, 'data', saved_install) or { rejected = true }
	assert rejected
	assert installed_schema(os.join_path(root, 'data'))! == 3
	assert os.ls(os.join_path(root, saved_install))!.len == 0
	assert present(os.join_path(stage, mark))
}

fn test_recover_each_interrupted_rename_only_with_verified_bytes_and_apply() ! {
	for pending in [true, false] {
		root := installation()!
		defer { os.rmdir_all(root) or {} }
		backup := os.join_path(root, saved_install)
		data := os.join_path(root, 'data')
		next := if pending { data + '.migrating' } else { data }
		os.mkdir(os.join_path(data, 'cache'), mode: 0o700)!
		os.write_file(os.join_path(data, 'cache', 'kept'), 'cached')!
		nativefs.move_recovery_directory(root, 'data', saved_install)!
		make_store(os.join_path(next, 'server'), 4)!
		marker := os.join_path(next, mark)
		private_copy(marker, saved_install + '\n' + seal(next)! + '\n' + seal(backup)!)!
		assert refusal(root, false)! == conflict
		for path in [next, backup] {
			file := os.join_path(path, 'changed')
			os.write_file(file, 'changed')!
			assert refusal(root, true)! == conflict
			assert present(marker)
			assert present(data) == !pending
			os.rm(file)!
		}
		assert field(command(root, 'data', false, true)!.as_map(), 'stores').as_array().len == 0
		assert installed_schema(data)! == 4 && installed_schema(backup)! == 3
		assert os.read_file(os.join_path(data, 'cache', 'kept'))! == 'cached'
		assert !present(os.join_path(data, mark))
		assert refusal(root, true)! == wrong_schema
	}
}

// Leave a WAL open in a separate fixture and transfer the committed
// bytes to a stopped installation. The original must not be checkpointed.
fn test_stopped_wal_is_folded_in_without_recovery_on_the_source() ! {
	root := installation()!
	defer { os.rmdir_all(root) or {} }
	source := os.join_path(root, 'fixture')
	make_store(source, 3)!
	mut db := storage.open_pi_file(source, 'store.sqlite', 'write')!
	defer { db.close() }
	db.exec('PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; UPDATE chord_meta SET last_seq=7;')!
	data := os.join_path(root, 'data')
	for file in ['store.sqlite', 'store.sqlite-wal'] {
		bytes := os.read_bytes(os.join_path(source, file))!
		assert bytes.len > 0
		os.write_file_array(os.join_path(data, 'server', file), bytes)!
	}
	before := seal(data)!
	assert field(command(root, 'data', false, false)!.as_map(), 'stores').as_array().len == 1
	assert seal(data)! == before
	report := command(root, 'data', false, true)!.as_map()
	backup := str_field(report, 'backup')
	assert backup_name('data', os.base(backup))
	assert seal(backup)! == before
	mut migrated := storage.open_pi_file(os.join_path(data, 'server'), 'store.sqlite', 'read')!
	defer { migrated.close() }
	assert migrated.query_limited('SELECT last_seq,outbox_floor FROM chord_meta', [], 1, 64)! == [[
		'7',
		'7',
	]]
}

fn test_links_are_not_traversed() ! {
	$if !windows {
		root := installation()!
		defer { os.rmdir_all(root) or {} }
		data := os.join_path(root, 'data')
		link := os.join_path(data, 'workers')
		outside := os.join_path(root, 'other')
		os.mkdir(outside, mode: 0o700)!
		os.write_file(os.join_path(outside, 'private'), 'untouched')!
		os.symlink(outside, link)!
		assert refusal(root, true)! == invalid
		assert os.read_file(os.join_path(outside, 'private'))! == 'untouched'
		assert installed_schema(data)! == 3
	}
}
