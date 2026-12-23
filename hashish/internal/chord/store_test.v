module chord

import hashish.internal.model { encode, sha }
import json2
import os
import rand

fn test_point_reads_and_replay() ! {
	root := os.join_path(os.temp_dir(), 'chord-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	assert read(root, 'product', 'room')!.revision == 0
	assert !os.exists(root)
	one := commit(root, 'product', 'room', 0, 'request', sha('one'), {
		'summary': json2.Any('Project')
		'detail': json2.Any(json2.null)
	}, [])!
	assert one == Receipt{1, false}
	assert commit(root, 'product', 'room', 1, 'next', sha('two'), {
		'notes': json2.Any('New')
	}, ['detail'])! == Receipt{2,false}
	previous := at(root, 'product', 'room', 1)!
	assert encode(previous.docs) == '{"detail":null,"summary":"Project"}'
	current := read(root, 'product', 'room')!
	assert current.revision == 2
	assert encode(current.docs) == '{"notes":"New","summary":"Project"}'
	partial := select_docs(root, 'product', 'room', ['summary', 'detail'])!
	assert encode(partial.docs) == '{"summary":"Project"}'
	assert list(root, 'product', 'summary')! == [partial]
	old := select_at(root, 'product', 'room', 1, ['notes','summary'])!
	assert old.revision == 1 && old.docs == partial.docs
	assert select_at(root, 'product', 'room', 2, ['summary'])! == partial
	if _ := select_at(root, 'product', 'room', -1, ['summary']) { assert false }
	assert list(root, 'product', 'detail')!.len == 0
	assert lookup(root, 'product', 'room', 'request', sha('one'))! == Receipt{1,true}
	replay := commit(root, 'product', 'room', 0, 'request', sha('one'), {
		'summary': json2.Any('Changed')
	}, [])!
	assert replay == Receipt{1,true}
	assert read(root, 'product', 'room')! == current
	changes := watch(root, 'product', 'room', 0, 100)!
	assert changes.len == 2
	assert changes[0].put == previous.docs
	assert changes[1].remove == ['detail']
	assert changes[1].put['notes']!.str() == 'New'
	assert watch(root, 'product', 'room', 1, 1)! == [changes[1]]
	assert watch(root, 'product', 'room', 2, 1)!.len == 0
}

fn test_retire_and_recreate_preserves_revision_boundaries_and_scope() ! {
	root := os.join_path(os.temp_dir(), 'chord-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	assert metrics(root, 'project')!.as_map()['objects']!.i64() == 0
	assert !os.exists(root)
	for scope in ['project', 'other'] {
		for room in ['z', 'a'] {
			commit(root, scope, room, 0, 'create', sha(scope + room), {
				'π': json2.Any('é')
			}, [])!
		}
	}
	commit(root, 'project', 'a', 1, 'clear', sha('clear'), {}, ['π'])!
	assert select_docs(root, 'project', 'a', ['π'])!.docs.len == 0
	assert list(root, 'project', 'π')!.map(it.id) == ['z']
	assert list(root, 'other', 'π')!.map(it.id) == ['a', 'z']
	assert watch(root, 'other', 'a', 1, 5)!.len == 0
	assert !lookup(root, 'other', 'a', 'clear', sha('clear'))!.duplicate
	stats := metrics(root, 'project')!.as_map()
	assert stats['objects']!.i64() == 2
	assert stats['commits']!.i64() == 3
	assert stats['versions']!.i64() == 3
	assert stats['storedBytes']!.i64() == 14
	assert stats['liveBytes']!.i64() == 6
	assert stats['liveDocuments']!.i64() == 1
	assert stats['retiredDocuments']!.i64() == 1
	commit(root, 'project', 'a', 2, 'recreate', sha('recreate'), {
		'π': json2.Any('back')
	}, [])!
	assert at(root, 'project', 'a', 0)!.docs.len == 0
	assert at(root, 'project', 'a', 1)!.docs['π']!.str() == 'é'
	assert at(root, 'project', 'a', 2)!.docs.len == 0
	assert at(root, 'project', 'a', 3)!.docs['π']!.str() == 'back'
	assert metrics(root, 'project')!.as_map()['retiredDocuments']!.i64() == 0
	assert metrics(root, 'other')!.as_map()['commits']!.i64() == 2
	if _ := at(root, 'project', 'a', 4) { assert false }
	if _ := at(root, 'project', 'a', -1) { assert false }
	if _ := watch(root, 'project', 'a', 4, 1) { assert false }
	if _ := watch(root, 'project', 'a', -1, 1) { assert false }
	if _ := watch(root, 'project', 'a', 0, 0) { assert false }
	if _ := watch(root, 'project', 'a', 0, 101) { assert false }
}

fn test_retry_id_collision_and_stale_revision_are_distinct() ! {
	root := os.join_path(os.temp_dir(), 'chord-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	k := "' OR 1=1 --"
	docs := {k: json2.Any(4)}
	commit(root, 'project', 'a', 0, 'create', sha('original'), docs, [])!
	assert select_docs(root, 'project', 'a', [k])!.docs[k]!.int() == 4
	assert select_docs(root, 'project', k, [k])!.revision == 0
	if _ := commit(root, 'project', 'a', 1, 'create', sha('different'), docs, []) {
		assert false
	} else {
		assert err.msg() == 'Request ID already in use'
	}
	if _ := lookup(root, 'project', 'a', 'create', sha('different')) {
		assert false
	} else {
		assert err.msg() == 'Request ID already in use'
	}
	if _ := commit(root, 'project', 'a', 0, 'new', sha('original'), docs, []) {
		assert false
	} else {
		assert err.msg() == 'Revision conflict'
	}
	assert !lookup(root, 'project', 'a', 'new', sha('original'))!.duplicate
	assert watch(root, 'project', 'a', 0, 10)!.len == 1
}

fn race_writer(root string, request_id string) string {
	receipt := commit(root, 'p', 'r', 0, request_id, sha(request_id), {
		'a': json2.Any(request_id)
		'b': json2.Any(request_id)
	}, []) or { return err.msg() }
	return if receipt.duplicate { 'duplicate' } else { 'created' }
}

fn test_concurrent_writers_serialize_compare_exchange_and_replay() ! {
	for other in ['first', 'second'] {
		root := os.join_path(os.temp_dir(), 'chord-' + rand.uuid_v4())
		defer { os.rmdir_all(root) or {} }
		first := spawn race_writer(root, 'first')
		second := spawn race_writer(root, other)
		result := [first.wait(), second.wait()]
		assert result.count(it == 'created') == 1
		assert (if other == 'first' { 'duplicate' } else { 'Revision conflict' }) in result
		snapshot := read(root, 'p', 'r')!
		assert snapshot.revision == 1
		assert snapshot.docs['a']! == snapshot.docs['b']!
		assert watch(root, 'p', 'r', 0, 5)!.len == 1
	}
}
