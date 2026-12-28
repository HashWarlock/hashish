module roomplugins

import hashish.internal.model { encode, field, sha }
import hashish.internal.storage
import json2
import os
import rand
import time

fn detail_save(root string, revision int, value int) !json2.Any {
	return personal_preference(root, sha('reader'), true, {
		'key':      json2.Any(detail_key)
		'version':  1
		'value':    value
		'revision': revision
	})!
}

fn detail_read(root string) !json2.Any {
	return personal_preference(root, sha('reader'), false, {
		'key': json2.Any(detail_key)
	})!
}

fn detail_race(root string, n int) int {
	detail_save(root, 1, n) or { return if err.msg() == personal_conflict { 0 } else { -1 } }
	return n
}

fn private_detail_root() string {
	return os.join_path(os.temp_dir(), 'hs-personal-storage-' + rand.uuid_v4())
}

fn test_concurrent_private_updates_produce_one_winner_and_a_stale_revision() ! {
	root := private_detail_root()
	defer { os.rmdir_all(root) or {} }
	assert field(detail_read(root)!.as_map(), 'revision').int() == 0
	assert !os.exists(root)
	detail_save(root, 0, 3)!
	a := spawn detail_race(root, 1)
	b := spawn detail_race(root, 4)
	results := [a.wait(), b.wait()]
	assert results.count(it == 0) == 1
	winner := results.filter(it != 0)[0]
	assert winner in [1, 4]
	saved := detail_read(root)!.as_map()
	assert field(saved, 'revision').int() == 2 && field(saved, 'value').int() == winner
	path := storage.private_sqlite_path(root, personal_database)!
	$if !windows {
		assert os.lstat(path)!.mode & 0o777 == 0o600
	}
	raw := os.read_file(path)!
	assert !raw.contains(sha('reader')) && !raw.contains(detail_key)
	assert !os.exists(os.join_path(root, preference_database))
	for user in ['', 'worker', 'anonymous', 'sha256:' + 'A'.repeat(64)] {
		if _ := personal_preference(root, user, false, { 'key': json2.Any(detail_key) }) {
			assert false
		}
	}
}

fn test_personal_rollback_and_future_schema_remain_intact() ! {
	root := private_detail_root()
	defer { os.rmdir_all(root) or {} }
	if _ := detail_save(root, 3, 1) { assert false }
	mut db := storage.private_sqlite_reader(root, personal_database)!
	assert db.query('SELECT 1 FROM sqlite_master', [])!.len == 0
	db.close()
	detail_save(root, 0, 4)!
	mut writer := storage.private_sqlite_writer(root, personal_database)!
	writer.exec("UPDATE personal_preferences SET version=2,payload='null'")!
	writer.close()
	row := detail_read(root)!.as_map()
	assert field(row, 'value').int() == 2
	assert field(row, 'revision').int() == 1
	if _ := detail_save(root, 1, 1) { assert false }
	db = storage.private_sqlite_reader(root, personal_database)!
	assert db.query('SELECT version,revision,payload FROM personal_preferences', [])! == [['2','1','null']]
	db.close()
	writer = storage.private_sqlite_writer(root, personal_database)!
	writer.exec("UPDATE personal_preferences SET version=1,payload='true'")!
	writer.close()
	assert field(detail_read(root)!.as_map(), 'value').int() == 2
	detail_save(root, 1, 3)!
}

fn test_personal_storage_refuses_malformed_rows_extra_schema_and_foreign_databases() ! {
	for sql in [
		"UPDATE personal_preferences SET payload='1  '",
		"UPDATE personal_preferences SET payload='4' || char(0) || '3'",
		'CREATE TRIGGER bad AFTER INSERT ON personal_preferences BEGIN DELETE FROM personal_preferences; END',
		'PRAGMA user_version=2',
		'PRAGMA application_id=1213419600',
		'DROP TABLE personal_preferences; CREATE TABLE foreign_rows(a TEXT)',
	] {
		root := private_detail_root()
		defer { os.rmdir_all(root) or {} }
		detail_save(root, 0, 1)!
		mut writer := storage.private_sqlite_writer(root, personal_database)!
		writer.exec(sql)!
		writer.close()
		path := storage.private_sqlite_path(root, personal_database)!
		before := os.read_file(path)!
		if _ := detail_read(root) { assert false, sql }
		if _ := detail_save(root, 1, 4) { assert false, sql }
		assert before == os.read_file(path)!, sql
	}
}

fn failed_upgrade(_ json2.Any, _ i64) !json2.Any {
	return error('previous value unavailable')
}

fn bad_upgrade(_ json2.Any, _ i64) !json2.Any {
	return json2.Any('4')
}

fn test_failed_migrations_and_bad_declarations_do_not_disable_the_registry() ! {
	def := PersonalDefinition{ key: detail_key, version: 2, fallback: 2, validate: detail_value, migrate: failed_upgrade }
	assert def.registered()
	row := PersonalRow{1, 1, json2.Any(4)}
	assert encode(def.effective(row)) == '2'
	assert encode(PersonalDefinition{ ...def, migrate: bad_upgrade }.effective(row)) == '2'
	for bad in [PersonalDefinition{ ...def, version: 1 }, PersonalDefinition{ ...def, version: 0 },
		PersonalDefinition{ ...def, migrate: none }, PersonalDefinition{ ...def, validate: none },
		PersonalDefinition{ ...def, version: 9007199254740992 }, PersonalDefinition{ ...def, fallback: 5 }] {
		assert !bad.registered()
		assert personal_lookup(detail_key, [bad, def])?.version == 2
	}
}

fn test_personal_read_and_save_cost_with_reopened_connections() ! {
	root := private_detail_root()
	defer { os.rmdir_all(root) or {} }
	mut reads := []i64{}
	mut writes := []i64{}
	for i in 0 .. 101 {
		mut clock := time.new_stopwatch()
		saved := detail_save(root, i, i % 4 + 1)!
		write := clock.elapsed().microseconds()
		clock.restart()
		same := detail_read(root)!
		read := clock.elapsed().microseconds()
		assert encode(saved) == encode(same)
		if i != 0 {
			reads << read
			writes << write
		}
	}
	reads.sort()
	writes.sort()
	println('100 private preference reads in us p50=${reads[49]} p95=${reads[94]} p99=${reads[98]}')
	println('100 private preference saves in us p50=${writes[49]} p95=${writes[94]} p99=${writes[98]}')
}
