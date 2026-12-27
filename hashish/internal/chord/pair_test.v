module chord

import hashish.internal.model { encode, sha }
import hashish.internal.storage { private_sqlite_writer }
import json2
import os
import rand

fn pair_part(name string) PairWrite {
	return PairWrite{name, sha(name), {
		'state': json2.Any(name)
		name:    json2.Any(true)
	}}
}

fn pair_allow() ! {}

fn pair_deny() ! {
	return error('Authorization expired')
}

fn test_pair_receipts_and_head_stay_on_one_snapshot_when_another_writer_commits() ! {
	root := os.join_path(os.temp_dir(), 'pair-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	a := pair_part('summary')
	b := pair_part('message')
	commit(root, 'p', 'r', 0, 'start', sha('start'), {
		'title': json2.Any('Room')
	}, [])!
	mut db := private_sqlite_writer(root, database)!
	db.exec('PRAGMA journal_mode=WAL')!
	db.close()
	mut before := read_view(root)!
	defer { before.close() }
	assert before.lookup('p', 'r', b.request_id, b.fingerprint)! == Receipt{}
	commit_pair(root, 'p', 'r', 1, a, b, pair_allow)!
	assert before.lookup('p', 'r', a.request_id, a.fingerprint)! == Receipt{}
	assert before.select_docs('p', 'r', ['state'])!.revision == 1
	mut after := read_view(root)!
	defer { after.close() }
	assert after.lookup('p', 'r', b.request_id, b.fingerprint)! == Receipt{3, true}
	assert after.lookup('p', 'r', a.request_id, a.fingerprint)! == Receipt{2, true}
	assert after.select_docs('p', 'r', ['state'])!.revision == 3
	if _ := after.lookup('p', 'r', b.request_id, sha('different')) {
		assert false
	}
}

fn test_pair_has_two_historical_cuts_receipts_and_generations() ! {
	root := os.join_path(os.temp_dir(), 'pair-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	first := pair_part('summary')
	second := pair_part('message')
	commit(root, 'p', 'r', 0, 'start', sha('start'), {
		'title': json2.Any('Room')
	}, [])!
	assert commit_pair(root, 'p', 'r', 1, first, second, pair_allow)! == Receipt{3, false}
	assert lookup(root, 'p', 'r', 'summary', sha('summary'))! == Receipt{2, true}
	assert lookup(root, 'p', 'r', 'message', sha('message'))! == Receipt{3, true}
	assert encode(at(root, 'p', 'r', 1)!.docs) == '{"title":"Room"}'
	assert encode(at(root, 'p', 'r', 2)!.docs) == '{"state":"summary","summary":true,"title":"Room"}'
	last := at(root, 'p', 'r', 3)!
	assert encode(last.docs) == '{"message":true,"state":"message","summary":true,"title":"Room"}'
	assert read(root, 'p', 'r')! == last
	records := watch(root, 'p', 'r', 1, 2)!
	assert records == [Change{2, first.put, []string{}}, Change{3, second.put, []string{}}]
	assert watch(root, 'p', 'r', 2, 1)! == [records[1]]
	mut view := read_view(root)!
	a := view.checkpoints('p', {
		'r': 2
	})!['r']
	b := view.checkpoints('p', {
		'r': 3
	})!['r']
	view.close()
	assert a.len == 32 && b.len == 32 && a != b
	commit(root, 'p', 'r', 3, 'edit', sha('edit'), {
		'state': json2.Any('edited')
	}, [])!
	if _ := commit_pair(root, 'p', 'r', 1, first, second, pair_deny) {
		assert false
	} else {
		assert err.msg() == 'Authorization expired'
	}
	assert commit_pair(root, 'p', 'r', 1, first, second, pair_allow)! == Receipt{3, true}
	assert read(root, 'p', 'r')!.docs['state']!.str() == 'edited'
	assert watch(root, 'p', 'r', 3, 10)!.len == 1
	mut replay := read_view(root)!
	defer { replay.close() }
	assert replay.checkpoints('p', {
		'r': 2
	})!['r'] == a
	assert replay.checkpoints('p', {
		'r': 3
	})!['r'] == b
}

fn test_pair_rejects_invalid_batches_and_ids_before_opening_store() ! {
	root := os.join_path(os.temp_dir(), 'pair-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	a := pair_part('summary')
	b := pair_part('message')
	for invalid in [PairWrite{'', sha('id'), b.put}, PairWrite{'bad', 'bad', b.put},
		PairWrite{'empty', sha('empty'), {}}, PairWrite{'invalid', sha('invalid'), {
			'': json2.Any(1)
		}}] {
		if _ := commit_pair(root, 'p', 'r', 0, invalid, b, pair_allow) {
			assert false
		}
		if _ := commit_pair(root, 'p', 'r', 0, a, invalid, pair_allow) {
			assert false
		}
	}
	if _ := commit_pair(root, 'p', 'r', 0, a, a, pair_allow) {
		assert false
	}
	for expected in [-1, 2147483646, 2147483647] {
		if _ := commit_pair(root, 'p', 'r', expected, a, b, pair_allow) {
			assert false
		}
	}
	assert !os.exists(root)
}

fn test_pair_conflicts_never_complete_a_partial_or_displaced_replay() ! {
	root := os.join_path(os.temp_dir(), 'pair-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	a := pair_part('summary')
	b := pair_part('message')
	c := pair_part('other')
	commit(root, 'p', 'r', 0, a.request_id, a.fingerprint, a.put, [])!
	// Both stale and current expectations must reject one-sided receipts.
	for expected in [0, 1] {
		if _ := commit_pair(root, 'p', 'r', expected, a, b, pair_allow) {
			assert false
		}
		if _ := commit_pair(root, 'p', 'r', expected, b, a, pair_allow) {
			assert false
		}
	}
	assert lookup(root, 'p', 'r', b.request_id, b.fingerprint)! == Receipt{}
	if _ := commit_pair(root, 'p', 'r', 0, b, c, pair_allow) {
		assert false
	}
	assert commit_pair(root, 'p', 'r', 1, b, c, pair_allow)! == Receipt{3, false}
	if _ := commit_pair(root, 'p', 'r', 0, a, c, pair_allow) {
		assert false
	}
	if _ := commit_pair(root, 'p', 'r', 0, b, c, pair_allow) {
		assert false
	}
	if _ := commit_pair(root, 'p', 'r', 1, c, b, pair_allow) {
		assert false
	}
	changed_b := PairWrite{b.request_id, sha('changed'), b.put}
	changed_c := PairWrite{c.request_id, sha('changed'), c.put}
	if _ := commit_pair(root, 'p', 'r', 1, changed_b, c, pair_allow) {
		assert false
	} else {
		assert err.msg() == 'Request ID already in use'
	}
	if _ := commit_pair(root, 'p', 'r', 1, b, changed_c, pair_allow) {
		assert false
	} else {
		assert err.msg() == 'Request ID already in use'
	}
	assert watch(root, 'p', 'r', 0, 10)!.len == 3
	assert commit_pair(root, 'other', 'r', 0, b, c, pair_allow)! == Receipt{2, false}
	assert commit_pair(root, 'p', 'other', 0, b, c, pair_allow)! == Receipt{2, false}
}

fn test_pair_rolls_back_both_writes_and_legacy_migration_on_guard_or_sql_failure() ! {
	root := os.join_path(os.temp_dir(), 'pair-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	a := pair_part('summary')
	b := pair_part('message')
	mut db := private_sqlite_writer(root, database)!
	db.exec(schema_v1.replace("  generation TEXT NOT NULL DEFAULT '',", ''))!
	db.exec("CREATE TRIGGER fail_second BEFORE INSERT ON chord_versions
		WHEN NEW.revision=2 BEGIN SELECT RAISE(ABORT,'second failed'); END;")!
	db.close()
	if _ := commit_pair(root, 'p', 'r', 0, a, b, pair_allow) {
		assert false
	}
	mut check := private_sqlite_writer(root, database)!
	assert !has_generations(check)!
	assert latest(check, 'p', 'r')! == 0
	check.exec('DROP TRIGGER fail_second')!
	check.close()
	if _ := commit_pair(root, 'p', 'r', 0, a, b, fn [root] () ! {
		// A separate reader in the guard still sees the pre-transaction state.
		assert read(root, 'p', 'r')!.revision == 0
		pair_deny()!
	}) {
		assert false
	} else {
		assert err.msg() == 'Authorization expired'
	}
	mut before := read_view(root)!
	assert !has_generations(before.db)!
	for table in ['chord_heads', 'chord_versions', 'chord_commits'] {
		assert before.db.query('SELECT 1 FROM ' + table, [])!.len == 0
	}
	before.close()
	assert commit_pair(root, 'p', 'r', 0, a, b, pair_allow)! == Receipt{2, false}
	mut after := read_view(root)!
	defer { after.close() }
	assert after.checkpoints('p', {
		'r': 1
	})!['r'].len == 32
	assert after.checkpoints('p', {
		'r': 2
	})!['r'].len == 32
}

fn pair_race(root string, writer string) string {
	result := commit_pair(root, 'p', 'r', 0, pair_part(writer + '1'), pair_part(writer + '2'),
		pair_allow) or { return err.msg() }
	return if result.duplicate { 'duplicate' } else { 'created' }
}

fn test_pair_concurrent_writers_never_interleave() ! {
	for other in ['a', 'b'] {
		root := os.join_path(os.temp_dir(), 'pair-' + rand.uuid_v4())
		defer { os.rmdir_all(root) or {} }
		one := spawn pair_race(root, 'a')
		two := spawn pair_race(root, other)
		result := [one.wait(), two.wait()]
		assert result.count(it == 'created') == 1
		assert (if other == 'a' { 'duplicate' } else { 'Revision conflict' }) in result
		records := watch(root, 'p', 'r', 0, 10)!
		assert records.len == 2
		winner := if result[0] == 'created' { 'a' } else { other }
		assert records[0].put == pair_part(winner + '1').put
		assert records[1].put == pair_part(winner + '2').put
	}
}

fn test_pair_retirement_is_atomic_at_the_second_revision() ! {
	root := os.join_path(os.temp_dir(), 'pair-retire-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	first := pair_part('answer')
	second := pair_part('reset')
	commit(root, 'p', 'r', 0, 'start', sha('start'), {
		'context-summary': json2.Any('Old range')
	}, [])!
	for remove in [['state'], ['context-summary', 'context-summary']] {
		if _ := commit_pair_retiring(root, 'p', 'r', 1, first, second, remove, pair_allow) { assert false }
	}
	keys := ['context-summary']
	if _ := commit_pair_retiring(root, 'p', 'r', 1, first, second, keys, pair_deny) { assert false }
	assert read(root, 'p', 'r')!.revision == 1
	assert watch(root, 'p', 'r', 1, 2)!.len == 0
	for item in [first, second] {
		assert !lookup(root, 'p', 'r', item.request_id, item.fingerprint)!.duplicate
	}
	assert commit_pair_retiring(root, 'p', 'r', 1, first, second, keys, pair_allow)! == Receipt{3, false}
	assert commit_pair_retiring(root, 'p', 'r', 1, first, second, keys, pair_allow)! == Receipt{3, true}
	assert 'context-summary' in at(root, 'p', 'r', 2)!.docs
	assert 'context-summary' !in read(root, 'p', 'r')!.docs
	assert watch(root, 'p', 'r', 1, 2)! == [Change{2, first.put, []string{}}, Change{3, second.put, keys}]
}
