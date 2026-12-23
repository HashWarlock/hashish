module durable

import hashish.internal.chord
import hashish.internal.model { encode, field, parse_json, sha, str_field, strings_any }
import hashish.internal.roomfs
import json2
import os
import rand

fn fs_action(id string, revision int, action string, path string, value string) map[string]json2.Any {
	mut args := {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  revision
		'action':    action
	}
	match action {
		'create' { args['title'] = 'Lifecycle' }
		'fork' {
			args['title'] = 'Independent branch'
			args['sourceId'] = path
			args['sourceRevision'] = value.int()
		}
		'put_file', 'move_file', 'remove_file' {
			args['path'] = path
			if action == 'put_file' { args['content'] = value }
			if action == 'move_file' { args['destination'] = value }
		}
		else {}
	}
	return args
}

fn fs_apply(root string, args map[string]json2.Any) !json2.Any {
	return apply(root, 'shop', 'mapper@' + sha('author'), args)!
}

fn fs_reject(root string, args map[string]json2.Any) {
	if _ := fs_apply(root, args) {
		assert false, 'Accepted invalid file operation'
	}
}

fn fs_create(root string) !string {
	id := rand.uuid_v4()
	fs_apply(root, fs_action(id, 0, 'create', '', ''))!
	return id
}

fn test_lifecycle_files_use_room_revisions_and_never_publish_bodies_as_messages() ! {
	root := os.join_path(os.temp_dir(), 'hs-fs-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	if _ := files(root, 'shop', rand.uuid_v4(), 0) {
		assert false
	}
	assert !os.exists(root)
	id := fs_create(root)!
	empty := files(root, 'shop', id, 1)!.as_map()
	assert empty.len == 6
	assert field(empty, 'directories').as_array() == strings_any(['plan', 'design', 'build', 'verify',
		'release', 'operate', 'respond', 'retire'])
	assert field(empty, 'files').as_array().len == 0
	path := 'plan/outcome.md'
	destination := 'design/architecture.txt'
	body := 'Private file body ✈\r\n'
	op := fs_action(id, 1, 'put_file', path, body)
	receipt := fs_apply(root, op)!
	assert !encode(receipt).contains('Private file')
	first := file(root, 'shop', id, path, 0)!.as_map()
	assert first.len == 8
	assert str_field(first, 'product') == 'shop' && str_field(first, 'id') == id
	assert str_field(first, 'content') == body && str_field(first, 'path') == path
	assert field(first, 'bytes').int() == body.len && str_field(first, 'digest') == sha(body)
	assert field(first, 'revision').int() == 2 && !field(first, 'archived').bool()
	fs_apply(root, fs_action(id, 2, 'put_file', path, body + 'Updated'))!
	assert fs_apply(root, parse_json(encode(op))!.as_map())! == receipt
	mut changed := op.clone()
	changed['content'] = 'Different'
	fs_reject(root, changed)
	fs_reject(root, fs_action(id, 1, 'put_file', path, 'Stale'))
	if _ := apply(root, 'shop', 'mapper@' + sha('another'), op) {
		assert false
	}
	move := fs_action(id, 3, 'move_file', path, destination)
	moved := fs_apply(root, move)!
	assert file(root, 'shop', id, path, 2)!.as_map() == first
	assert str_field(file(root, 'shop', id, path, 3)!.as_map(), 'content') == body + 'Updated'
	if _ := file(root, 'shop', id, path, 0) {
		assert false
	}
	if _ := file(root, 'other', id, destination, 0) {
		assert false
	}
	for bad in [-1, 5] {
		if _ := file(root, 'shop', id, destination, bad) {
			assert false
		}
		if _ := files(root, 'shop', id, bad) {
			assert false
		}
	}
	fs_apply(root, fs_action(id, 4, 'reset', '', ''))!
	assert fs_apply(root, move)! == moved
	fs_apply(root, fs_action(id, 5, 'archive', '', ''))!
	listing := files(root, 'shop', id, 0)!.as_map()
	assert field(listing, 'revision').int() == 6 && field(listing, 'archived').bool()
	items := field(listing, 'files').as_array()
	assert items.len == 1 && items[0].as_map().len == 4
	assert str_field(items[0].as_map(), 'path') == destination
	assert field(items[0].as_map(), 'revision').int() == 4
	current := file(root, 'shop', id, destination, 0)!.as_map()
	assert field(current, 'revision').int() == 6 && field(current, 'archived').bool()
	assert str_field(current, 'content') == body + 'Updated'
	for action in ['put_file', 'move_file', 'remove_file'] {
		fs_reject(root, fs_action(id, 6, action, destination, path))
	}
	fs_apply(root, fs_action(id, 6, 'restore', '', ''))!
	remove := fs_action(id, 7, 'remove_file', destination, '')
	removed := fs_apply(root, remove)!
	assert fs_apply(root, remove)! == removed
	assert field(files(root, 'shop', id, 0)!.as_map(), 'files').as_array().len == 0
	assert file(root, 'shop', id, destination, 6)!.as_map() == current
	if _ := file(root, 'shop', id, destination, 0) {
		assert false
	}
	assert chord.select_docs(root, 'shop', id, [file_key(path), file_key(destination)])!.docs.len == 0
	entries := watch(root, 'shop', id, 0, 10)!
	assert str_field(entries[1].as_map(), 'action') == 'put_file'
	assert str_field(entries[3].as_map(), 'destination') == destination
	for projection in [encode(entries), encode(read(root, 'shop', id)!), encode(list(root, 'shop')!),
		encode(read_context(root, 'shop', id, 4096)!), encode(listing)] {
		assert !projection.contains('Private file') && !projection.contains('"content"')
	}
}

fn test_file_paths_content_and_json_are_checked_even_on_move() ! {
	root := os.join_path(os.temp_dir(), 'hs-fs-deny-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	path := 'plan/brief.md'
	json_path := 'build/config.json'
	for bad in ['', '  \t\n', 'a\x00b', 'a\x7fb', 'é'.repeat(2049), [u8(0xff)].bytestr(),
		'Bearer aaa.bbb.ccc', 'password=never-store', r'{"pass\u0077ord":"private"}'] {
		fs_reject(root, fs_action(id, 1, 'put_file', path, bad))
	}
	for bad in ['abc', '{', '{"a":1} trailing', '{"nested":[{"token":"private"}]}',
		r'{"pass\u0077ord":"private"}', r'{"value":"Be\u0061rer aaa.bbb.ccc"}'] {
		fs_reject(root, fs_action(id, 1, 'put_file', json_path, bad))
	}
	for invalid in ['', 'plan/one/two.md', '../a.md', '/plan/file.txt', 'plan/../a.md', 'plan/nul.md',
		'development/brief.md', 'build/executable.exe', 'plan/ghp_abcdefghijklmnopqrstuvwxyz.txt'] {
		fs_reject(root, fs_action(id, 1, 'put_file', invalid, 'Example'))
		if _ := file(root, 'shop', id, invalid, 0) {
			assert false
		}
	}
	mut extra := fs_action(id, 1, 'put_file', path, 'Example')
	extra['author'] = 'untrusted'
	fs_reject(root, extra)
	fs_apply(root, fs_action(id, 1, 'put_file', path, 'not JSON'))!
	for bad in [json_path, path, '../a.md'] {
		fs_reject(root, fs_action(id, 2, 'move_file', path, bad))
	}
	for action in ['move_file', 'remove_file'] {
		fs_reject(root, fs_action(id, 2, action, json_path, path))
	}
	body := '{ "items": [true, 3, null] }\n'
	fs_apply(root, fs_action(id, 2, 'put_file', json_path, body))!
	fs_reject(root, fs_action(id, 3, 'move_file', json_path, path))
	assert str_field(file(root, 'shop', id, json_path, 0)!.as_map(), 'content') == body
}

fn test_full_filesystem_forks_exact_snapshot_with_independent_file_revisions() ! {
	root := os.join_path(os.temp_dir(), 'hs-fs-fork-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	body := '"'.repeat(4096)
	for i in 0 .. 64 {
		stage := roomfs.stages[7 - i % 8]
		path := stage + '/note-' + (7 - i / 8).str() + '.txt'
		fs_apply(root, fs_action(id, i + 1, 'put_file', path, body))!
	}
	path := 'plan/note-0.txt'
	next := 'retire/different.md'
	fs_reject(root, fs_action(id, 65, 'put_file', next, 'Above limit'))
	fs_apply(root, fs_action(id, 65, 'put_file', path, 'Later'))!
	fs_apply(root, fs_action(id, 66, 'move_file', path, next))!
	child := rand.uuid_v4()
	fs_apply(root, fs_action(child, 0, 'fork', id, '65'))!
	items := field(files(root, 'shop', child, 0)!.as_map(), 'files').as_array()
	assert items.len == 64
	for i, record in items {
		entry := record.as_map()
		assert str_field(entry, 'path') == roomfs.stages[i / 8] + '/note-' + (i % 8).str() + '.txt'
		assert field(entry, 'revision').int() == 1
		assert field(entry, 'bytes').int() == 4096 && str_field(entry, 'digest') == sha(body)
	}
	assert str_field(file(root, 'shop', child, path, 1)!.as_map(), 'content') == body
	if _ := file(root, 'shop', child, next, 0) {
		assert false
	}
	fs_apply(root, fs_action(child, 1, 'remove_file', path, ''))!
	fs_apply(root, fs_action(child, 2, 'put_file', next, 'Child only'))!
	assert str_field(file(root, 'shop', id, next, 0)!.as_map(), 'content') == 'Later'
	assert str_field(file(root, 'shop', child, next, 0)!.as_map(), 'content') == 'Child only'
}

fn test_corrupt_file_cannot_be_read_or_forked() ! {
	root := os.join_path(os.temp_dir(), 'hs-fs-integrity-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	path := 'plan/brief.md'
	fs_apply(root, fs_action(id, 1, 'put_file', path, 'correct'))!
	snapshot := chord.select_docs(root, 'shop', id, ['summary', manifest_key])!
	mut summary := checked_summary(snapshot, 'shop')!
	summary['revision'] = 3
	chord.commit(root, 'shop', id, 2, rand.uuid_v4(), sha('test-corruption'), {
		'summary':      json2.Any(summary)
		file_key(path): 'changed'
	}, [])!
	if _ := file(root, 'shop', id, path, 3) {
		assert false
	}
	fs_reject(root, fs_action(rand.uuid_v4(), 0, 'fork', id, '3'))
	mut manifest := file_manifest(snapshot)!
	manifest[path] = file_metadata(5, 'changed')
	summary['revision'] = 4
	chord.commit(root, 'shop', id, 3, rand.uuid_v4(), sha('test-manifest'), {
		'summary':    json2.Any(summary)
		manifest_key: manifest
	}, [])!
	if _ := files(root, 'shop', id, 0) {
		assert false
	}
}
