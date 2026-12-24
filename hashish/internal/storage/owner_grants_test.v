module storage

import hashish.internal.model { sha }
import json2
import os
import rand
import time

fn grant_root() string {
	return os.join_path(os.temp_dir(), 'hashish-grants-' + rand.uuid_v4())
}

fn test_owner_grants_survive_reopens_and_isolate_policies_principals_products_and_roots() ! {
	root := grant_root()
	defer { os.rmdir_all(root) or {} }
	pin := sha('profile a')
	other := sha('profile b')
	user := sha('alice')
	peer := sha('bob')
	owner := sha('owner')
	assert owner_grants(root, 'shop', pin, user)!.len == 0
	assert !set_owner_grant(root, 'shop', pin, user, 'lookup', owner, false)!
	assert !os.exists(root)
	assert set_owner_grant(root, 'shop', pin, user, 'lookup', owner, true)!
	assert owner_grants(root, 'shop', pin, user)! == ['lookup']
	assert owner_grants(root, 'shop', pin, peer)!.len == 0
	assert owner_grants(root, 'other', pin, user)!.len == 0
	assert owner_grants(root, 'shop', other, user)!.len == 0
	assert owner_grants(os.join_path(root, 'new-root'), 'shop', pin, user)!.len == 0
	assert set_owner_grant(root, 'shop', pin, peer, 'lookup', owner, true)!
	assert set_owner_grant(root, 'other', pin, user, 'lookup', owner, true)!
	assert set_owner_grant(root, 'shop', other, user, 'lookup', owner, true)!
	assert set_owner_grant(root, 'shop', pin, user, 'a.read_2-1', owner, true)!
	assert owner_grants(root, 'shop', pin, user)! == ['a.read_2-1', 'lookup']
	assert set_owner_grant(root, 'shop', pin, user, 'lookup', owner, false)!
	assert owner_grants(root, 'shop', pin, user)! == ['a.read_2-1']
	assert owner_grants(root, 'shop', pin, peer)! == ['lookup']
	assert owner_grants(root, 'other', pin, user)! == ['lookup']
	assert owner_grants(root, 'shop', other, user)! == ['lookup']
	assert set_owner_grant(root, 'shop', pin, user, 'a.read_2-1', owner, false)!
	assert owner_grants(root, 'shop', pin, user)!.len == 0
	assert owner_grants(root, 'shop', other, user)! == ['lookup']
	assert !os.exists(os.join_path(root, '.hashstack', 'vroom.sqlite'))
	path := private_sqlite_path(root, grant_database)!
	$if !windows {
		assert os.lstat(path)!.mode & 0o777 == 0o600
	}
	assert os.read_file(os.join_path(root, '.hashstack', '.gitignore'))! == '*\n'
}

fn test_only_real_access_changes_append_owner_and_time() ! {
	root := grant_root()
	defer { os.rmdir_all(root) or {} }
	pin := sha('policy')
	user := sha('viewer')
	first := sha('first owner')
	second := sha('second owner')
	started := time.now().unix_milli()
	assert set_owner_grant(root, 'shop', pin, user, 'lookup', first, true)!
	path := private_sqlite_path(root, grant_database)!
	before := os.read_file(path)!
	assert !set_owner_grant(root, 'shop', pin, user, 'lookup', second, true)!
	assert !set_owner_grant(root, 'shop', pin, user, 'other', second, false)!
	assert owner_grants(root, 'shop', sha('other policy'), user)!.len == 0
	assert os.read_file(path)! == before
	assert set_owner_grant(root, 'shop', pin, user, 'lookup', second, false)!
	assert !set_owner_grant(root, 'shop', pin, user, 'lookup', first, false)!
	mut db := private_sqlite_reader(root, grant_database)!
	defer { db.close() }
	rows := db.query('SELECT revision,product,pin,principal,skill,granted,owner,aliases,changed_ms
		FROM owner_grants ORDER BY revision', [])!
	assert rows.len == 2
	assert rows[0][..8] == ['1', 'shop', pin, user, 'lookup', '1', first, 'lookup']
	assert rows[1][..8] == ['2', 'shop', pin, user, 'lookup', '0', second, '']
	for row in rows {
		assert row[8].i64() >= started && row[8].i64() <= time.now().unix_milli()
	}
}

fn test_owner_grants_reject_invalid_shapes_before_writing() {
	root := grant_root()
	defer { os.rmdir_all(root) or {} }
	pin := sha('policy')
	user := sha('viewer')
	owner := sha('owner')
	for bad in ['', root + '\x00suffix', root + '\xff'] {
		if _ := owner_grants(bad, 'shop', pin, user) { assert false }
		if _ := set_owner_grant(bad, 'shop', pin, user, 'lookup', owner, true) { assert false }
	}
	for bad in ['', 'Shop', 'a--b', '-shop', 'shop-', '../other', 'a'.repeat(129)] {
		if _ := owner_grants(root, bad, pin, user) { assert false }
		if _ := set_owner_grant(root, bad, pin, user, 'lookup', owner, true) { assert false }
	}
	for bad in ['', user.to_upper(), 'sha256:' + 'g'.repeat(64), 'user@example.com', pin + '\x00'] {
		if _ := owner_grants(root, 'shop', bad, user) { assert false }
		if _ := owner_grants(root, 'shop', pin, bad) { assert false }
		if _ := set_owner_grant(root, 'shop', pin, user, 'lookup', bad, true) { assert false }
		if _ := set_owner_grant(root, 'shop', pin, bad, 'lookup', owner, true) { assert false }
		if _ := set_owner_grant(root, 'shop', bad, user, 'lookup', owner, true) { assert false }
	}
	for bad in ['', 'a'.repeat(65), 'A', '1alias', 'one,two', '../other', 'abc\x00', 'read\nwrite'] {
		if _ := set_owner_grant(root, 'shop', pin, user, bad, owner, true) { assert false }
	}
	assert !os.exists(root)
}

fn test_grant_capacity_still_allows_idempotent_calls_and_revocation() ! {
	root := grant_root()
	defer { os.rmdir_all(root) or {} }
	pin := sha('policy')
	user := sha('viewer')
	owner := sha('owner')
	for i in 0 .. 128 {
		skill := 'a'.repeat(61) + '${i:03}'
		assert set_owner_grant(root, 'shop', pin, user, skill, owner, true)!
	}
	aliases := owner_grants(root, 'shop', pin, user)!
	assert aliases.len == 128 && aliases.join(',').len == 8319
	if os.getenv('HASHISH_GRANT_BENCH') == '1' {
		// Reopen the private store for every admission. Include the path,
		// schema and latest-record checks at the maximum supported size.
		warmup, samples := 10, 100
		mut ns := []i64{cap:samples}
		for i in 0 .. warmup + samples {
			timer := time.new_stopwatch()
			actual := owner_grants(root, 'shop', pin, user)!
			elapsed := timer.elapsed().nanoseconds()
			assert actual == aliases
			if i >= warmup { ns << elapsed }
		}
		assert ns.len == samples && ns.all(it > 0)
		mut sorted := ns.clone()
		sorted.sort()
		println(json2.encode({
			'grants': json2.Any(aliases.len)
			'bytes': aliases.join(',').len
			'warmup': warmup
			'samples': samples
			'ns': json2.Any(ns.map(json2.Any(it)))
			'p50Ns': sorted[49]
			'p95Ns': sorted[94]
			'p99Ns': sorted[98]
		}))
	}
	assert !set_owner_grant(root, 'shop', pin, user, aliases[0], owner, true)!
	if _ := set_owner_grant(root, 'shop', pin, user, 'extra', owner, true) { assert false }
	assert owner_grants(root, 'shop', pin, user)! == aliases
	assert set_owner_grant(root, 'shop', pin, user, aliases[0], owner, false)!
	assert set_owner_grant(root, 'shop', pin, user, 'extra', owner, true)!
	assert owner_grants(root, 'shop', pin, user)!.last() == 'extra'
}

fn competing_grant(root string, skill string) int {
	changed := set_owner_grant(root, 'shop', sha('policy'), sha('viewer'), skill, sha('owner'),
		true) or { return -1 }
	return int(changed)
}

fn test_competing_owners_compose_and_repeated_grants_commit_once() ! {
	root := grant_root()
	defer { os.rmdir_all(root) or {} }
	assert competing_grant(root, 'seed') == 1
	a := spawn competing_grant(root, 'alias')
	b := spawn competing_grant(root, 'other')
	c := spawn competing_grant(root, 'alias')
	first := a.wait()
	second := b.wait()
	third := c.wait()
	assert first + third == 1 && second == 1
	assert owner_grants(root, 'shop', sha('policy'), sha('viewer'))! == ['alias', 'other', 'seed']
}

fn test_uncommitted_owner_changes_are_invisible_and_rollback_on_close() ! {
	root := grant_root()
	defer { os.rmdir_all(root) or {} }
	pin := sha('policy')
	user := sha('viewer')
	assert competing_grant(root, 'seed') == 1
	for revoke in [true, false] {
		mut db := private_sqlite_writer(root, grant_database)!
		db.exec('BEGIN IMMEDIATE')!
		// Stage a valid revision but close the writer without committing.
		// Independent readers must see only the last durable decision.
		if revoke {
			db.exec("INSERT INTO owner_grants
				SELECT product,pin,principal,2,owner,changed_ms,skill,0,'' FROM owner_grants")!
		} else {
			db.exec("INSERT INTO owner_grants
				SELECT product,pin,principal,2,owner,changed_ms,'other',1,'other,seed' FROM owner_grants")!
		}
		assert grant_snapshot(db, 'shop', pin, user)!.revision == 2
		assert owner_grants(root, 'shop', pin, user)! == ['seed']
		db.close()
		assert owner_grants(root, 'shop', pin, user)! == ['seed']
	}
	assert set_owner_grant(root, 'shop', pin, user, 'seed', sha('owner'), false)!
	mut db := private_sqlite_reader(root, grant_database)!
	defer { db.close() }
	assert grant_snapshot(db, 'shop', pin, user)!.revision == 2
	assert db.query('SELECT count(*) FROM owner_grants', [])! == [['2']]
}

fn expect_grant_failure(root string) {
	if _ := owner_grants(root, 'shop', sha('policy'), sha('viewer')) { assert false }
	assert competing_grant(root, 'other') == -1
}

fn test_untrusted_grant_schema_or_bad_latest_row_cannot_revive_old_grant() ! {
	for sql in ['PRAGMA user_version=2', 'PRAGMA application_id=0',
		'CREATE TRIGGER unexpected AFTER INSERT ON owner_grants BEGIN DELETE FROM owner_grants; END;',
		"UPDATE owner_grants SET aliases='seed' WHERE revision=2",
		"UPDATE owner_grants SET aliases='a,a' WHERE revision=2",
		"UPDATE owner_grants SET aliases='b,a' WHERE revision=2",
		"UPDATE owner_grants SET owner='bad' WHERE revision=2",
		"UPDATE owner_grants SET aliases=x'61' WHERE revision=2"] {
		root := grant_root()
		defer { os.rmdir_all(root) or {} }
		assert competing_grant(root, 'seed') == 1
		assert set_owner_grant(root, 'shop', sha('policy'), sha('viewer'), 'seed', sha('owner'), false)!
		mut db := private_sqlite_writer(root, grant_database)!
		db.exec(sql)!
		db.close()
		path := private_sqlite_path(root, grant_database)!
		before := os.read_file(path)!
		expect_grant_failure(root)
		assert os.read_file(path)! == before
	}
}

fn test_owner_grants_refuse_linked_files_journals_and_unsafe_permissions() ! {
	root := grant_root()
	defer { os.rmdir_all(root) or {} }
	assert competing_grant(root, 'seed') == 1
	path := private_sqlite_path(root, grant_database)!
	target := os.join_path(root, 'target')
	os.write_file(target, 'private')!
	for suffix in ['-wal', '-journal', '-shm'] {
		os.link(target, path + suffix)!
		expect_grant_failure(root)
		os.rm(path + suffix)!
	}
	assert os.read_file(target)! == 'private'
	$if !windows {
		os.chmod(path, 0o644)!
		expect_grant_failure(root)
		assert os.lstat(path)!.mode & 0o777 == 0o644
		os.chmod(path, 0o600)!
		os.chmod(os.dir(path), 0o777)!
		expect_grant_failure(root)
		os.chmod(os.dir(path), 0o700)!
	}
	assert owner_grants(root, 'shop', sha('policy'), sha('viewer'))! == ['seed']
	os.link(path, os.join_path(root, 'alias'))!
	expect_grant_failure(root)
}
