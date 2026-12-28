module durable

import hashish.internal.chord
import hashish.internal.model { digest, encode, field, parse_json, sha, str_field, strings_any }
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
	// The matching manifest digest cannot excuse a damaged body, even
	// when both versions have the same number of bytes.
	refs := json2.Any([fs_ref(path, 3, 'correct')])
	if _ := resolve_attachments(root, 'shop', id, 3, refs) { assert false }
	if _ := generate(root, 'shop', 'mapper@' + sha('author'), fs_turn(id, 3, refs)) { assert false }
	assert current_revision(root, 'shop', id)! == 3
	// A replacement must not mint an anchor against an unverified prior body.
	fs_reject(root, fs_action(id, 3, 'put_file', path, 'Overwrite'))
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

// The caller nominates offsets. The durable writer supplies both the
// selected text and the authenticated author, even for lost replies.
fn document_request(id string, revision int, path string, hash string, action string, payload string) !map[string]json2.Any {
	mut op := fs_action(id, revision, action, '', '')
	op['path'] = path
	op['hash'] = hash
	op[if action == 'edit_file' { 'edits' } else { 'comments' }] = parse_json(payload)!
	return op
}

fn check_anchor(entry json2.Any, before int, source string, updated string, units int, after_units int,
	steps string) {
	change := field(entry.as_map(), 'anchorChange').as_map()
	assert change.len == 6
	assert field(change, 'before').int() == before
	assert str_field(change, 'fromHash') == sha(source)
	assert str_field(change, 'toHash') == sha(updated)
	assert field(change, 'units').int() == units
	assert field(change, 'afterUnits').int() == after_units
	assert encode(field(change, 'steps')) == steps
}

fn test_markdown_anchors_use_file_revisions_and_never_echo_edits() ! {
	root := os.join_path(os.temp_dir(), 'hs-anchors-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	path := 'plan/decision.md'
	plain := 'plan/other.txt'
	moved := 'verify/review.md'
	source := '📌\r\nalpha tail'
	extended := '📌\r\nalpha β🗺 tail'
	changed := '📌\r\n🚗'
	fs_apply(root, fs_action(id, 1, 'put_file', path, source))!
	fs_apply(root, fs_action(id, 2, 'put_file', plain, source))!
	// The prior file revision is 2, even though the room is at revision 3.
	put := fs_action(id, 3, 'put_file', path, extended)
	mut forged := put.clone()
	forged['anchorChange'] = parse_json('{"before":1,"steps":[]}')!
	fs_reject(root, forged)
	saved := fs_apply(root, put)!
	fs_apply(root, fs_action(id, 4, 'put_file', path, extended))!
	edit := document_request(id, 5, path, sha(extended), 'edit_file',
		'[{"old":"alpha","new":"Ω"},{"old":"Ω β🗺","new":"🚗"},{"old":" tail","new":""}]')!
	mut supplied := edit.clone()
	supplied['anchorChange'] = forged['anchorChange']!
	fs_reject(root, supplied)
	edited := fs_apply(root, edit)!
	fs_apply(root, fs_action(id, 6, 'move_file', path, moved))!
	fs_apply(root, fs_action(id, 7, 'remove_file', moved, ''))!
	fs_apply(root, fs_action(id, 8, 'put_file', path, source))!
	fs_apply(root, fs_action(id, 9, 'put_file', plain, changed))!
	assert fs_apply(root, put)! == saved
	assert fs_apply(root, edit)! == edited
	entries := watch(root, 'shop', id, 0, 20)!
	assert entries.len == 10
	for i in [0, 1, 2, 6, 7, 8, 9] {
		assert 'anchorChange' !in entries[i].as_map()
	}
	check_anchor(entries[3], 2, source, extended, 14, 18, '[[10,10,4]]')
	check_anchor(entries[4], 4, extended, extended, 18, 18, '[]')
	check_anchor(entries[5], 5, extended, changed, 18, 6, '[[4,9,1],[4,9,2],[6,11,0]]')
	assert str_field(file(root, 'shop', id, path, 6)!.as_map(), 'content') == changed
	assert field(read(root, 'shop', id)!.as_map(), 'entries').as_array() == entries
	for projection in [encode(entries), encode(read(root, 'shop', id)!)] {
		for forbidden in ['alpha', 'tail', 'Ω', '🚗', '"edits"', '"content"'] {
			assert !projection.contains(forbidden)
		}
	}
	for projection in [saved, edited, read_context(root, 'shop', id, 8192)!,
		files(root, 'shop', id, 6)!, file(root, 'shop', id, path, 6)!] {
		assert !encode(projection).contains('anchorChange')
	}
	child := rand.uuid_v4()
	fs_apply(root, fs_action(child, 0, 'fork', id, '6'))!
	fs_apply(root, fs_action(child, 1, 'put_file', path, changed + '!'))!
	child_entries := watch(root, 'shop', child, 0, 10)!
	assert child_entries.len == 2
	check_anchor(child_entries[1], 1, changed, changed + '!', 6, 7, '[[6,6,1]]')
}

fn test_reviews_are_atomic_bound_to_one_file_version_and_replayed_once() ! {
	root := os.join_path(os.temp_dir(), 'hs-review-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	path := 'plan/decision.md'
	body := '🔎\r\nA&B <x>\nPrivate remainder'
	fs_apply(root, fs_action(id, 1, 'put_file', path, body))!
	edit := document_request(id, 2, path, sha(body), 'edit_file',
		'[{"old":"remainder","new":"notes"},{"old":"Private notes","new":"Unquoted details"}]')!
	edited := fs_apply(root, edit)!
	changed := '🔎\r\nA&B <x>\nUnquoted details'
	assert str_field(file(root, 'shop', id, path, 3)!.as_map(), 'content') == changed
	assert str_field(file(root, 'shop', id, path, 2)!.as_map(), 'content') == body
	assert !encode(read(root, 'shop', id)!).contains('Unquoted details')
	assert !encode(read(root, 'shop', id)!).contains('Private')
	comments := '[{"start":4,"end":7,"text":"Confirm <scope> & owner."},{"start":8,"end":11,"text":"Are these final?"}]'
	op := document_request(id, 3, path, sha(changed), 'comment_file', comments)!
	sent := fs_apply(root, op)!
	assert str_field(sent.as_map(), 'action') == 'comment_file'
	assert field(sent.as_map(), 'revision').int() == 4
	assert !encode(sent).contains('Confirm')
	assert fs_apply(root, op)! == sent
	assert fs_apply(root, edit)! == edited
	entries := watch(root, 'shop', id, 2, 10)!
	assert entries.len == 2
	update := entries.first().as_map()
	assert str_field(update, 'action') == 'edit_file'
	assert 'edits' !in update && 'content' !in update
	assert str_field(update, 'editDigest') == sha(changed)
	review := entries.last().as_map()
	assert str_field(review, 'actor') == 'mapper@' + sha('author')
	assert str_field(review, 'action') == 'message'
	assert 'comments' !in review && 'hash' !in review && 'path' !in review && 'anchorChange' !in review
	document := field(review, 'document').as_map()
	assert str_field(document, 'path') == path && str_field(document, 'hash') == sha(changed)
	assert field(document, 'revision').int() == 3
	quotes := field(document, 'comments').as_array()
	assert quotes.len == 2
	assert str_field(quotes[0].as_map(), 'quote') == 'A&B'
	assert str_field(quotes[1].as_map(), 'quote') == '<x>'
	message := str_field(review, 'message')
	assert message.contains('vroom://shop/' + id + '/file/3/plan/decision.md')
	assert message.contains('<quote>A&amp;B</quote>')
	assert message.contains('<text>Confirm &lt;scope&gt; &amp; owner.</text>')
	assert !message.contains('Unquoted') && !encode(review).contains('Unquoted')
	assert reference_text(root, 'shop', id, 'entry', 4)! == message
	assert field(read(root, 'shop', id)!.as_map(), 'messageCount').int() == 1
	assert field(read_context_at(root, 'shop', id, 3, 8192)!.as_map(), 'entries').as_array().len == 0
	assert field(read_context_at(root, 'shop', id, 4, 8192)!.as_map(), 'entries').as_array().len == 1
	fs_apply(root, fs_action(id, 4, 'remove_file', path, ''))!
	assert fs_apply(root, op)! == sent
	mut tampered := op.clone()
	tampered['comments'] = parse_json('[{"start":0,"end":2,"text":"Altered"}]')!
	fs_reject(root, tampered)
	if _ := apply(root, 'shop', 'mapper@' + sha('someone else'), op) { assert false }
	assert reference_text(root, 'shop', id, 'entry', 4)! == message
	child := rand.uuid_v4()
	fs_apply(root, fs_action(child, 0, 'fork', id, '4'))!
	forked := field(read_context_at(root, 'shop', child, 1, 8192)!.as_map(), 'entries').as_array()
	assert forked.len == 1 && str_field(forked.first().as_map(), 'message') == message
	assert str_field(forked.first().as_map(), 'sourceId') == id
	fs_apply(root, fs_action(id, 5, 'reset', '', ''))!
	assert field(read_context_at(root, 'shop', id, 6, 8192)!.as_map(), 'entries').as_array().len == 0
}

fn test_comments_without_offsets_keep_the_note_without_republishing_deleted_text() ! {
	root := os.join_path(os.temp_dir(), 'hs-deleted-review-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	path := 'plan/route.md'
	body := '🧭 Route only'
	fs_apply(root, fs_action(id, 1, 'put_file', path, 'Removed passage\n' + body))!
	fs_apply(root, fs_action(id, 2, 'put_file', path, body))!
	mixed := '[{"text":"Keep <this> & that"},{"start":0,"end":2,"text":"Direction?"},{"text":"Last"}]'
	op := document_request(id, 3, path, sha(body), 'comment_file', mixed)!
	receipt := fs_apply(root, op)!
	assert !encode(receipt).contains('Keep')
	assert fs_apply(root, parse_json(encode(op))!.as_map())! == receipt
	entries := watch(root, 'shop', id, 3, 10)!
	assert entries.len == 1
	review := entries[0].as_map()
	assert str_field(review, 'action') == 'message'
	assert !encode(review).contains('Removed passage') && !encode(review).contains('Route only')
	doc := field(review, 'document').as_map()
	assert str_field(doc, 'hash') == sha(body) && field(doc, 'revision').int() == 3
	assert field(doc, 'comments') == parse_json('[{"text":"Keep <this> & that","quote":"","deleted":true},' +
		'{"start":0,"end":2,"text":"Direction?","quote":"🧭"},{"text":"Last","quote":"","deleted":true}]')!
	message := '<document-comments document="vroom://shop/' + id + '/file/3/' + path + '" name="' + path + '">\n' +
		'<comment deleted="true">\n<text>Keep &lt;this&gt; &amp; that</text>\n</comment>\n' +
		'<comment>\n<quote>🧭</quote>\n<text>Direction?</text>\n</comment>\n' +
		'<comment deleted="true">\n<text>Last</text>\n</comment>\n</document-comments>'
	assert str_field(review, 'message') == message
	assert reference_text(root, 'shop', id, 'entry', 4)! == message
	mut changed := op.clone()
	changed['comments'] = parse_json('[{"text":"Changed"}]')!
	fs_reject(root, changed)
	if _ := apply(root, 'shop', 'mapper@' + sha('other'), op) { assert false }
	all := '[{"text":"Keep one"},{"text":"Keep two"}]'
	fs_reject(root, document_request(id, 3, path, sha(body), 'comment_file', all)!)
	fs_reject(root, document_request(id, 4, path, sha('other'), 'comment_file', all)!)
	second := document_request(id, 4, path, sha(body), 'comment_file', all)!
	second_receipt := fs_apply(root, second)!
	posted := watch(root, 'shop', id, 4, 10)!
	assert posted.len == 1
	notes := field(posted[0].as_map(), 'document').as_map()
	assert field(notes, 'comments') == parse_json('[{"text":"Keep one","quote":"","deleted":true},' +
		'{"text":"Keep two","quote":"","deleted":true}]')!
	assert !encode(posted[0]).contains('🧭') && !encode(posted[0]).contains('<quote>')
	fs_apply(root, fs_action(id, 5, 'remove_file', path, ''))!
	assert fs_apply(root, second)! == second_receipt
	assert fs_apply(root, op)! == receipt
	assert field(read(root, 'shop', id)!.as_map(), 'messageCount').int() == 2
}

fn test_deleted_comments_use_the_escaped_message_byte_budget() ! {
	root := os.join_path(os.temp_dir(), 'hs-review-budget-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	path := 'plan/budget.md'
	fs_apply(root, fs_action(id, 1, 'put_file', path, 'Current'))!
	prefix := '<document-comments document="vroom://shop/' + id + '/file/2/' + path + '" name="' + path +
		'">\n<comment deleted="true">\n<text>🧭 &amp; '
	suffix := '</text>\n</comment>\n</document-comments>'
	padding := 'x'.repeat(4096 - prefix.len - suffix.len)
	for extra in ['x', ''] {
		payload := '[{"text":"🧭 & ' + padding + extra + '"}]'
		op := document_request(id, 2, path, sha('Current'), 'comment_file', payload)!
		if extra.len > 0 {
			fs_reject(root, op)
		} else {
			fs_apply(root, op)!
		}
	}
	actual := reference_text(root, 'shop', id, 'entry', 3)!
	assert actual.len == 4096 && actual == prefix + padding + suffix
}

fn test_markdown_review_failure_rolls_back_every_edit_and_message() ! {
	root := os.join_path(os.temp_dir(), 'hs-review-deny-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	path := 'build/release.md'
	body := '📦 Review banana'
	hash := sha(body)
	fs_apply(root, fs_action(id, 1, 'put_file', path, body))!
	fs_apply(root, fs_action(id, 2, 'put_file', 'build/release.txt', body))!
	before := read(root, 'shop', id)!
	for bad in ['null', '[]', '{}', '[null]', '[{"old":"Review"}]', '[{"old":1,"new":"one"}]',
		'[{"old":"Review","new":null}]', '[{"old":"Review","new":"A","ignored":false}]',
		'[{"old":"Review","new":"OK"},{"old":"ana","new":"one"}]',
		'[{"old":"Review","new":"ok"},{"old":"missing","new":"one"}]',
		'[{"old":"Review","new":"password=example-secret"}]',
		'[{"old":"📦 Review banana","new":" "}]', '[{"old":"Review","new":"\\u0000"}]',
		'[{"old":"Review","new":"' + 'a'.repeat(4096) + '"}]'] {
		fs_reject(root, document_request(id, 3, path, hash, 'edit_file', bad)!)
	}
	for bad in ['[]','{}','null','[null]', '[{"start":1,"end":3,"text":"Split emoji"}]',
		'[{}]', '[{"text":null}]', '[{"text":7}]', '[{"text":"   "}]', '[{"text":"Bearer sampletoken"}]',
		'[{"text":"Note","start":0}]', '[{"text":"Note","end":2}]', '[{"text":"Note","quote":""}]',
		'[{"text":"Note","deleted":true}]', '[{"text":"Note","quote":"","deleted":true}]',
		'[{"text":"Note","start":null,"end":null}]', '[{"text":"Note","start":0,"end":0}]',
		'[{"text":"Note","start":0,"end":2,"deleted":true}]',
		'[{"text":"Good"},{"text":"Note","start":0,"quote":"Forged"}]',
		'[{"text":"Good"},{"text":"Note","actor":"other","end":2}]',
		'[{"text":"' + '&'.repeat(1000) + '"}]', '[{"text":"' + 'a'.repeat(4001) + '"}]',
		'[' + '{"text":"x"},'.repeat(50) + '{"text":"x"}]',
		'[{"start":-1,"end":2,"text":"Negative"}]', '[{"start":0.5,"end":3,"text":"Fraction"}]',
		'[{"start":1,"end":500,"text":"Too far"}]', '[{"start":2,"end":2,"text":"Empty"}]',
		'[{"start":0,"end":2,"text":"  "}]', '[{"start":0,"end":2,"text":"Bearer sampletoken"}]',
		'[{"start":0,"end":2,"text":"a"},{"start":4,"end":3,"text":"Reversed"}]',
		'[{"start":0,"end":2,"text":"a","quote":"Forged"}]', '[{"start":0,"end":2,"text":true}]',
		'[{"start":0,"end":2,"text":"' + '&'.repeat(1000) + '"}]'] {
		fs_reject(root, document_request(id, 3, path, hash, 'comment_file', bad)!)
	}
	for pasted in [r'{"pass\u0077ord":"private"}', r'{"value":"Be\u0061rer aaa.bbb.ccc"}'] {
		bad := '[{"start":0,"end":2,"text":' + encode(pasted) + '}]'
		fs_reject(root, document_request(id, 3, path, hash, 'comment_file', bad)!)
		fs_reject(root, document_request(id, 3, path, hash, 'comment_file', '[{"text":' + encode(pasted) + '}]')!)
		mut message := fs_action(id, 3, 'message', '', '')
		message['message'] = pasted
		fs_reject(root, message)
	}
	assert text_ok('null', 4096, true)
	assert text_ok('{"description":"Review this document"}', 4096, true)
	for action in ['edit_file', 'comment_file'] {
		payload := if action == 'edit_file' { '[{"old":"Review","new":"Check"}]' }
			else { '[{"start":0,"end":2,"text":"Check"}]' }
		fs_reject(root, document_request(id, 2, path, hash, action, payload)!)
		fs_reject(root, document_request(id, 3, path, sha('other'), action, payload)!)
		fs_reject(root, document_request(id, 3, 'build/release.txt', hash, action, payload)!)
		fs_reject(root, document_request(id, 3, 'build/missing.md', hash, action, payload)!)
		mut extra := document_request(id, 3, path, hash, action, payload)!
		extra['message'] = 'Forged'
		fs_reject(root, extra)
	}
	assert read(root, 'shop', id)! == before
	assert str_field(file(root, 'shop', id, path, 0)!.as_map(), 'content') == body
	fs_apply(root, fs_action(id, 3, 'archive', '', ''))!
	fs_reject(root, document_request(id, 4, path, hash, 'edit_file', '[{"old":"Review","new":"Check"}]')!)
	fs_reject(root, document_request(id, 4, path, hash, 'comment_file', '[{"start":0,"end":2,"text":"Check"}]')!)
	fs_reject(root, document_request(id, 4, path, hash, 'comment_file', '[{"text":"Check"}]')!)
}

fn fs_ref(path string, revision int, content string) json2.Any {
	return {
		'path':     json2.Any(path)
		'revision': revision
		'digest':   sha(content)
	}
}

fn fs_turn(id string, revision int, refs json2.Any) map[string]json2.Any {
	mut args := fs_action(id, revision, 'generate', '', '')
	args['provider'] = 'local_reply'
	args['contextDigest'] = sha('context')
	args['policyDigest'] = sha('policy')
	args['prompt'] = 'Review these documents'
	args['attachments'] = refs
	return args
}

fn test_attachments_preserve_order_and_reopen_immutable_room_files_without_copying_text() ! {
	root := os.join_path(os.temp_dir(), 'hs-attachments-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	actor := 'mapper@' + sha('author')
	paths := ['plan/brief.md', 'operate/notes.txt', 'verify/results.json', 'design/flow.md']
	bodies := ['Original notes 🔒\r\n', 'line\n'.repeat(120) + 'Omitted tail', '{"status":"open"}',
		'\xef\xbb\xbfDesign note']
	for i, path in paths {
		fs_apply(root, fs_action(id, i + 1, 'put_file', path, bodies[i]))!
	}
	order := [3, 1, 0, 2]
	refs := json2.Any(order.map(fs_ref(paths[it], 5, bodies[it])))
	resolved := resolve_attachments(root, 'shop', id, 5, refs)!
	assert resolved.len == 4
	for i, index in order {
		row := resolved[i].as_map()
		assert row.len == 8 && str_field(row, 'path') == paths[index]
		assert field(row, 'revision').int() == 5 && field(row, 'bytes').int() == bodies[index].len
		assert str_field(row, 'digest') == sha(bodies[index])
		assert str_field(row, 'trust') == 'untrusted'
		assert field(row, 'truncated') == json2.Any(index == 1)
	}
	assert str_field(resolved[0].as_map(), 'content') == 'Design note'
	assert str_field(resolved[1].as_map(), 'content') == 'line\n'.repeat(119) + 'line'
	assert field(resolved[1].as_map(), 'lines').int() == 120
	assert str_field(resolved[2].as_map(), 'content') == bodies[0]
	assert field(resolved[2].as_map(), 'lines').int() == 2
	assert str_field(resolved[3].as_map(), 'content') == bodies[2]
	args := fs_turn(id, 5, refs)
	receipt := generate(root, 'shop', actor, args)!
	task_id := str_field(receipt.as_map(), 'taskId')
	assert 'attachments' !in receipt.as_map()
	fs_apply(root, fs_action(id, 6, 'put_file', paths[0], 'Edited'))!
	fs_apply(root, fs_action(id, 7, 'move_file', paths[1], 'release/moved.txt'))!
	fs_apply(root, fs_action(id, 8, 'remove_file', paths[2], ''))!
	fs_apply(root, fs_action(id, 9, 'put_file', paths[2], '{"status":"reused"}'))!
	assert generate(root, 'shop', actor, parse_json(encode(args))!.as_map())! == receipt
	mut altered := fs_turn(id, 5, json2.Any(refs.as_array().reverse()))
	altered['requestId'] = task_id
	if _ := generate(root, 'shop', actor, altered) { assert false }
	altered['attachments'] = [fs_ref(paths[3], 5, bodies[3])]
	if _ := generate(root, 'shop', actor, altered) { assert false }
	altered.delete('attachments')
	if _ := generate(root, 'shop', actor, altered) { assert false }
	altered['requestId'] = rand.uuid_v4()
	altered['attachments'] = refs
	if _ := generate(root, 'shop', actor, altered) { assert false }
	assert current_revision(root, 'shop', id)! == 10
	if _ := resolve_attachments(root, 'shop', id, 10, refs) { assert false }
	if _ := resolve_attachments(root, 'elsewhere', id, 5, refs) { assert false }
	if _ := resolve_attachments(root, 'shop', rand.uuid_v4(), 5, refs) { assert false }
	assert pending(root, 'shop', actor, 10)!.len == 1
	job := claim(root, 'shop', actor, id, task_id)!.as_map()
	assert digest(field(job, 'attachments')) == digest(refs)
	fail(root, 'shop', actor, id, task_id, str_field(job, 'lease'), true)!
	again := claim(root, 'shop', actor, id, task_id)!.as_map()
	assert field(again, 'attempt').int() == 2 && digest(field(again, 'attachments')) == digest(refs)
	respond(root, 'shop', actor, id, task_id, str_field(again, 'lease'), {
		'model': json2.Any('local.model')
		'text': 'Reviewed'
		'inputTokens': 12
		'outputTokens': 1
	})!
	assert generate(root, 'shop', actor, args)! == receipt
	assert current_revision(root, 'shop', id)! == 14
	saved := task_info(root, 'shop', id, task_id)!.as_map()
	assert digest(field(saved, 'attachments')) == digest(refs)
	assert resolve_attachments(root, 'shop', id, 5, field(saved, 'attachments'))! == resolved
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'tasks').as_array().len == 1
	assert digest(field(field(room, 'tasks').as_array()[0].as_map(), 'attachments')) == digest(refs)
	for event in watch(root, 'shop', id, 0, 30)! {
		assert 'attachments' !in event.as_map()
	}
	for view in [encode(room), encode(saved), encode(receipt), encode(read_context(root, 'shop', id, 4096)!)] {
		assert !view.contains('Original notes') && !view.contains('Omitted tail')
		assert !view.contains('Design note') && !view.contains('"content"')
	}
}

fn test_attachments_reject_wrong_snapshots_forged_shapes_and_oversized_batches_atomically() ! {
	root := os.join_path(os.temp_dir(), 'hs-attachment-shape-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	actor := 'mapper@' + sha('author')
	path := 'plan/brief.md'
	body := 'Saved file'
	mut five := []json2.Any{}
	for i in 0 .. 5 {
		name := if i == 0 { path } else { 'build/note-${i}.md' }
		fs_apply(root, fs_action(id, i + 1, 'put_file', name, body))!
		five << fs_ref(name, 6, body)
	}
	good := five[0]
	mut malformed := [json2.Any(json2.null), json2.Any(false), json2.Any([]json2.Any{}), good,
		json2.Any(five), json2.Any([good, good]), json2.Any([good, json2.Any(json2.null)]),
		json2.Any([good, fs_ref(path, 6, 'Other')]), json2.Any([good, fs_ref('build/unknown.txt', 6, body)]),
		json2.Any([good, fs_ref('build/note-1.md', 5, body)]),
		json2.Any([fs_ref(path, 2, body)]), json2.Any([fs_ref(path, 6, 'Wrong body')])]
	for key in ['path', 'revision', 'digest'] {
		mut missing := good.as_map().clone()
		missing.delete(key)
		malformed << json2.Any([json2.Any(missing)])
		for other in [json2.Any(json2.null), json2.Any(6.25), json2.Any(false), json2.Any('6'),
			json2.Any(0), json2.Any(-1), json2.Any(7), json2.Any(6.5), json2.Any(i64(2147483648)),
			json2.Any('../brief.md'), json2.Any(sha(body).to_upper())] {
			mut changed := good.as_map().clone()
			changed[key] = other
			malformed << json2.Any([json2.Any(changed)])
		}
	}
	for key in ['content', 'bytes', 'trust', 'room', 'product'] {
		mut extra := good.as_map().clone()
		extra[key] = 'forged'
		malformed << json2.Any([json2.Any(extra)])
	}
	for refs in malformed {
		if _ := resolve_attachments(root, 'shop', id, 6, refs) { assert false }
		if _ := generate(root, 'shop', actor, fs_turn(id, 6, refs)) { assert false }
	}
	for version in [-1, 0, 7] {
		if _ := resolve_attachments(root, 'shop', id, version, json2.Any([fs_ref(path, version, body)])) {
			assert false
		}
	}
	mut note := fs_action(id, 6, 'message', '', '')
	note['message'] = 'No attachment'
	note['attachments'] = [good]
	fs_reject(root, note)
	assert current_revision(root, 'shop', id)! == 6
	assert pending(root, 'shop', actor, 10)!.len == 0
}

fn test_attachment_permissions_are_checked_on_fresh_commits_and_both_replay_paths() ! {
	root := os.join_path(os.temp_dir(), 'hs-attachment-guard-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	actor := 'mapper@' + sha('author')
	path := 'plan/brief.md'
	fs_apply(root, fs_action(id, 1, 'put_file', path, 'Brief'))!
	args := fs_turn(id, 2, json2.Any([fs_ref(path, 2, 'Brief')]))
	deny := fn () ! { return error('Access withdrawn') }
	if _ := generate_checked(root, 'shop', actor, args, deny) { assert false }
	assert current_revision(root, 'shop', id)! == 2
	if _ := generate_checked(root, 'shop', actor, args, fn [root, actor, id, args] () ! {
		if current_revision(root, 'shop', id)! != 2 { return error('Access withdrawn') }
		generate(root, 'shop', actor, args)!
	}) {
		assert false
	} else {
		assert err.msg() == 'Access withdrawn'
	}
	assert current_revision(root, 'shop', id)! == 3
	if _ := generate_checked(root, 'shop', actor, args, deny) { assert false }
	receipt := generate_checked(root, 'shop', actor, args, fn () ! {})!
	assert field(receipt.as_map(), 'revision').int() == 3
	assert current_revision(root, 'shop', id)! == 3
	assert pending(root, 'shop', actor, 10)!.len == 1
}

fn test_corrupt_attachment_envelopes_block_reopen_discovery_and_claim() ! {
	root := os.join_path(os.temp_dir(), 'hs-attachment-corrupt-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('author')
	path := 'plan/brief.md'
	ref := fs_ref(path, 2, 'Brief')
	mut extra := ref.as_map().clone()
	extra['content'] = 'Injected'
	for broken in [json2.Any([]json2.Any{}), json2.Any([ref, ref]), json2.Any([fs_ref(path, 1, 'Brief')]),
		json2.Any([fs_ref(path, 3, 'Brief')]), json2.Any([json2.Any(extra)]), json2.Any(json2.null)] {
		id := fs_create(root)!
		fs_apply(root, fs_action(id, 1, 'put_file', path, 'Brief'))!
		receipt := generate(root, 'shop', actor, fs_turn(id, 2, json2.Any([ref])))!
		task_id := str_field(receipt.as_map(), 'taskId')
		mut task := task_info(root, 'shop', id, task_id)!.as_map()
		task['attachments'] = broken
		mut summary := checked_summary(chord.read(root, 'shop', id)!, 'shop')!
		mut entry := fs_action(id, 3, 'rename', '', '')
		entry['title'] = 'Damaged record'
		entry['at'] = timestamp()
		entry['actor'] = actor
		mut put := {'task-' + task_id: json2.Any(task)}
		commit_entry(root, 'shop', sha('fixture'), 3, mut summary, mut entry, mut put)!
		if _ := task_info(root, 'shop', id, task_id) { assert false }
		if _ := read(root, 'shop', id) { assert false }
		if _ := pending_in_room(root, 'shop', actor, id, 1, ['local_reply']) { assert false }
		if _ := claim(root, 'shop', actor, id, task_id) { assert false }
		assert current_revision(root, 'shop', id)! == 4
	}
}

fn test_prompt_upload_is_create_only_and_reauthorizes_lost_receipts() ! {
	root := os.join_path(os.temp_dir(), 'hs-upload-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := fs_create(root)!
	user := 'mapper@' + sha('author')
	deny := fn () ! { return error('Revoked before commit') }
	allow := fn () ! {}
	path := 'design/notes.md'
	create := fs_action(id, 1, 'put_file', path, 'Design 🎨')
	if _ := upload(root, 'shop', user, create, deny) { assert false }
	assert field(files(root, 'shop', id, 0)!.as_map(), 'revision').int() == 1
	saved := upload(root, 'shop', user, create, allow)!
	assert field(saved.as_map(), 'revision').int() == 2
	if _ := fs_apply(root, create) { assert false, 'Replayed across write intents' }
	if _ := upload(root, 'shop', user, create, deny) { assert false, 'Replayed after revocation' }
	if _ := upload(root, 'shop', 'mapper@' + sha('other'), create, allow) { assert false }
	mut altered := create.clone()
	altered['content'] = 'Changed'
	if _ := upload(root, 'shop', user, altered, allow) { assert false }
	overwrite := fs_action(id, 2, 'put_file', path, 'Edit by the author')
	if _ := upload(root, 'shop', user, overwrite, allow) { assert false }
	if _ := upload(root, 'shop', user, fs_action(id, 1, 'put_file', 'plan/next.txt', 'Stale'), allow) {
		assert false
	}
	assert field(file(root, 'shop', id, path, 0)!.as_map(), 'content').str() == 'Design 🎨'
	fs_apply(root, overwrite)!
	if _ := upload(root, 'shop', user, overwrite, allow) { assert false }
	assert encode(upload(root, 'shop', user, create, allow)!) == encode(saved)
	assert field(files(root, 'shop', id, 0)!.as_map(), 'revision').int() == 3
	assert field(file(root, 'shop', id, path, 0)!.as_map(), 'content').str() == 'Edit by the author'
}
