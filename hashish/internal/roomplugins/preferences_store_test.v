module roomplugins

import hashish.internal.model { sha }
import hashish.internal.storage
import os
import rand

fn preference_test_root() string {
	return os.join_path(os.temp_dir(), 'hashish-plugin-preferences-' + rand.uuid_v4())
}

fn test_private_switches_survive_reopen_and_reset_without_crossing_scopes() ! {
	root := preference_test_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('signed-in reviewer')
	product := 'delivery-pipeline-private'
	assert read_preferences(root, product, user)! == PreferenceRecord{}
	assert !os.exists(root)
	all := {
		'pi.markdown-documents': true
		'pi.search':             false
		'pi.context':            false
	}
	first := write_preferences(root, product, user, 0, all)!
	assert first == PreferenceRecord{ revision: 1, switches: all }
	assert read_preferences(root, product, user)! == first
	path := storage.private_sqlite_path(root, preference_database)!
	$if !windows {
		assert os.lstat(path)!.mode & 0o777 == 0o600
	}
	bytes := os.read_file(path)!
	assert !bytes.contains(user) && !bytes.contains(product)
	other := sha('other user')
	assert read_preferences(root, product, other)! == PreferenceRecord{}
	assert read_preferences(root, 'second', user)! == PreferenceRecord{}
	personal := write_preferences(root, product, other, 0, {
		'pi.context': false
	})!
	separate := write_preferences(root, 'second', user, 0, {
		'pi.markdown-documents': false
	})!
	// Replacement drops earlier overrides. A reset retains the new revision.
	replaced := write_preferences(root, product, user, 1, {
		'pi.search': true
	})!
	assert replaced.switches == {
		'pi.search': true
	}
	reset := write_preferences(root, product, user, 2, map[string]bool{})!
	assert reset.revision == 3 && reset.switches.len == 0
	for stale in [0, 1, 2, 4] {
		if _ := write_preferences(root, product, user, stale, all) {
			assert false
		} else {
			assert err.msg() == preference_conflict
		}
	}
	assert read_preferences(root, product, user)! == reset
	assert read_preferences(root, product, other)! == personal
	assert read_preferences(root, 'second', user)! == separate
}

fn test_plugin_preference_input_refusal_precedes_database_creation() {
	root := preference_test_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('reviewer')
	for product in ['', ' \ufeff\u3000', 'a'.repeat(129), 'ab\x00cd', '\n', 'a\x7f',
		[u8(0xff)].bytestr()] {
		if _ := read_preferences(root, product, user) {
			assert false
		}
		if _ := write_preferences(root, product, user, 0, map[string]bool{}) {
			assert false
		}
	}
	for invalid in ['', 'anonymous', user.to_upper(), user + 'a'] {
		if _ := read_preferences(root, 'demo', invalid) {
			assert false
		}
		if _ := write_preferences(root, 'demo', invalid, 0, map[string]bool{}) {
			assert false
		}
	}
	for invalid in [{
		'pi.auth': true
	}, {
		'secret text': false
	}, {
		'pi.search': false
	}, {
		'pi.search':  false
		'pi.context': true
	}] {
		if _ := write_preferences(root, 'demo', user, 0, invalid) {
			assert false
		} else {
			assert err.msg() == preference_invalid
		}
	}
	for invalid in [-1, 2147483647, max_int] {
		if _ := write_preferences(root, 'demo', user, invalid, map[string]bool{}) {
			assert false
		} else {
			assert err.msg() == preference_conflict
		}
	}
	assert !os.exists(root)
}

fn competing_preference_write(root string, plugin string) string {
	write_preferences(root, 'demo', sha('reviewer'), 1, {
		plugin: false
	}) or { return err.msg() }
	return plugin
}

fn test_two_tabs_competing_for_one_revision_have_exactly_one_winner() ! {
	root := preference_test_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('reviewer')
	write_preferences(root, 'demo', user, 0, map[string]bool{})!
	a := spawn competing_preference_write(root, 'pi.context')
	b := spawn competing_preference_write(root, 'pi.markdown-documents')
	results := [a.wait(), b.wait()]
	assert results.count(it == preference_conflict) == 1
	winner := results.filter(it != preference_conflict)[0]
	assert winner in ['pi.context', 'pi.markdown-documents']
	stored := read_preferences(root, 'demo', user)!
	assert stored.revision == 2
	assert stored.switches == {
		winner: false
	}
}

fn test_plugin_preference_failed_initialization_and_bad_readback_roll_back() ! {
	root := preference_test_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('reviewer')
	if _ := write_preferences(root, 'demo', user, 7, {
		'pi.context': false
	}) {
		assert false
	} else {
		assert err.msg() == preference_conflict
	}
	mut db := storage.private_sqlite_reader(root, preference_database)!
	assert db.query('PRAGMA user_version', [])! == [['0']]
	assert db.query('PRAGMA application_id', [])! == [['0']]
	assert db.query('SELECT 1 FROM sqlite_master', [])!.len == 0
	db.close()
	assert read_preferences(root, 'demo', user)! == PreferenceRecord{}
	original := write_preferences(root, 'demo', user, 0, {
		'pi.context': false
	})!
	// Exercise the post-insert validation directly, bypassing only the
	// public write's preflight to simulate a malformed serialized row.
	scope := preference_scope(root, 'demo', user)!
	if _ := replace_preferences(root, scope, 1, '{"pi.search":false}') {
		assert false
	}
	assert read_preferences(root, 'demo', user)! == original
}

fn assert_preference_store_refused(root string, expected int) {
	user := sha('reviewer')
	if _ := read_preferences(root, 'demo', user) {
		assert false
	} else {
		assert err.msg() == preference_storage_error
	}
	if _ := write_preferences(root, 'demo', user, expected, {
		'pi.context': true
	}) {
		assert false
	} else {
		assert err.msg() == preference_storage_error
	}
}

fn test_plugin_preferences_reject_invalid_data_without_overwriting_it() ! {
	root := preference_test_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('reviewer')
	write_preferences(root, 'demo', user, 0, {
		'pi.context': false
	})!
	for invalid in ['{} ', '[]', 'null', 'not JSON', '{"pi.search":false}', '{"pi.context":null}',
		'{"pi.context":"false"}', '{"pi.context":0}', '{"pi.context":true,"pi.context":false}',
		r'{"pi.conte\u0078t":true}', '{"other":true}', '{}\x00', 'x'.repeat(129)] {
		mut db := storage.private_sqlite_writer(root, preference_database)!
		db.exec('PRAGMA ignore_check_constraints=ON; BEGIN IMMEDIATE;')!
		update := db.prepare('UPDATE plugin_preferences SET switches=?')!
		update.insert_one([invalid], 'Test setup failed')!
		update.close()
		db.commit()!
		db.close()
		assert_preference_store_refused(root, 1)
		mut check := storage.private_sqlite_reader(root, preference_database)!
		assert check.query('SELECT switches,revision FROM plugin_preferences', [])! == [[
			invalid,
			'1',
		]]
		check.close()
	}
	for revision in ['0', '-1', '2147483648', '2147483649', '1.5', 'invalid'] {
		mut db := storage.private_sqlite_writer(root, preference_database)!
		db.exec('PRAGMA ignore_check_constraints=ON; BEGIN IMMEDIATE;')!
		update := db.prepare('UPDATE plugin_preferences SET switches=?,revision=?')!
		update.insert_one(['{}', revision], 'Test setup failed')!
		update.close()
		db.commit()!
		db.close()
		assert_preference_store_refused(root, 0)
	}
}

fn test_plugin_preferences_reject_exhausted_revision_or_modified_schema() ! {
	root := preference_test_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('reviewer')
	write_preferences(root, 'demo', user, 0, {
		'pi.context': false
	})!
	mut db := storage.private_sqlite_writer(root, preference_database)!
	db.exec('UPDATE plugin_preferences SET revision=2147483646')!
	db.close()
	assert read_preferences(root, 'demo', user)!.revision == 2147483646
	last := write_preferences(root, 'demo', user, 2147483646, map[string]bool{})!
	assert last.revision == 2147483647
	if _ := write_preferences(root, 'demo', user, 2147483647, {
		'pi.context': false
	}) {
		assert false
	} else {
		assert err.msg() == preference_conflict
	}
	assert read_preferences(root, 'demo', user)! == last
	for sql in ['PRAGMA user_version=2', 'PRAGMA user_version=1; PRAGMA application_id=0',
		'PRAGMA application_id=1213419600; CREATE TRIGGER unexpected AFTER INSERT ON plugin_preferences BEGIN DELETE FROM plugin_preferences; END;'] {
		mut corrupt := storage.private_sqlite_writer(root, preference_database)!
		corrupt.exec(sql)!
		corrupt.close()
		assert_preference_store_refused(root, 1)
	}
}

fn test_plugin_preferences_refuse_linked_sidecars_and_database() ! {
	root := preference_test_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('reviewer')
	row := write_preferences(root, 'demo', user, 0, {
		'pi.context': false
	})!
	path := storage.private_sqlite_path(root, preference_database)!
	target := os.join_path(root, 'protected')
	os.write_file(target, 'private')!
	for suffix in ['-wal', '-journal', '-shm'] {
		os.link(target, path + suffix)!
		assert_preference_store_refused(root, 1)
		os.rm(path + suffix)!
	}
	assert os.read_file(target)! == 'private'
	assert read_preferences(root, 'demo', user)! == row
	os.link(path, os.join_path(root, 'copy'))!
	assert_preference_store_refused(root, 1)
}

fn test_plugin_preferences_leave_foreign_and_damaged_stores_intact() ! {
	root := preference_test_root()
	defer { os.rmdir_all(root) or {} }
	mut db := storage.private_sqlite_writer(root, preference_database)!
	db.exec("CREATE TABLE other_data(value TEXT); INSERT INTO other_data VALUES ('untouched')")!
	db.close()
	path := storage.private_sqlite_path(root, preference_database)!
	before := os.read_file(path)!
	assert_preference_store_refused(root, 0)
	assert os.read_file(path)! == before
	os.write_file(path, 'not a SQLite database'.repeat(32))!
	damaged := os.read_file(path)!
	assert_preference_store_refused(root, 0)
	assert os.read_file(path)! == damaged
}
