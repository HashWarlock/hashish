module roomboard

import hashish.internal.dashboard
import hashish.internal.model { field, parse_json, sha, str_field }
import hashish.internal.storage
import json2
import os
import rand
import time

struct Rights {
mut:
	level     string = 'admin'
	epoch     i64    = 1
	reads     int
	rotate_at int
	revoke_at int
}

fn (mut r Rights) grant(_ Scope) Grant {
	r.reads++
	if r.reads == r.rotate_at { r.epoch++ }
	if r.reads == r.revoke_at { r.level = 'none' }
	return Grant{
		generation: r.epoch
		read:       r.level != 'none'
		draw:       r.level in ['participant', 'editor', 'admin']
		wipe:       r.level == 'admin'
		make:       r.level in ['editor', 'admin']
		retire:     r.level == 'admin'
	}
}

fn (mut r Rights) board(root string, s Scope, make bool) !Board {
	return open(root, s, make, fn [mut r] (scope Scope) Grant { return r.grant(scope) })!
}

fn temporary_board_root() !string {
	root := os.join_path(os.temp_dir(), 'board-scope-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn person_scope() Scope {
	return Scope{ product: 'billing', board: rand.uuid_v4(), room: rand.uuid_v4(), kind: 'person', principal: sha('owner') }
}

fn sample_rectangle(id string, x int) json2.Any {
	return {
		'id':       json2.Any(id)
		'x':        x
		'y':        10
		'w':        20
		'h':        25
		'rotation': 0
		'style':    {
			'color':  json2.Any('ink')
			'stroke': 'medium'
			'fill':   'none'
		}
		'body':     {
			'kind': json2.Any('rect')
		}
	}
}

fn change(id string, key string, val json2.Any) json2.Any {
	return {
		'item': json2.Any(id)
		key:    val
	}
}

fn expect_denied(b Board, op string, items []json2.Any) ! {
	if _ := b.edit(op, items, -1) {
		assert false
	} else {
		assert err.msg() == unavailable
	}
}

fn test_competing_editors_patch_rebase_and_recovery() ! {
	root := temporary_board_root()!
	defer { os.rmdir_all(root) or {} }
	scope := person_scope()
	mut owner := &Rights{}
	mut viewer := &Rights{ level: 'viewer' }
	mut robot := &Rights{}
	b := owner.board(root, scope, true)!
	defer { b.close() }
	second := Scope{ ...scope, principal: sha('second') }
	h := viewer.board(root, second, false)!
	defer { h.close() }
	a := robot.board(root, Scope{ ...scope, kind: 'agent', principal: sha('agent'), session: rand.uuid_v4() }, false)!
	defer { a.close() }
	expect_denied(h, 'add', [sample_rectangle('red', 22)])!
	expect_denied(h, 'clear', [])!
	expect_denied(a, 'clear', [])!
	expect_denied(a, 'retire', [])!
	assert b.edit('add', [sample_rectangle('red', 22), sample_rectangle('green', 99),
		sample_rectangle('blue', 55)], 0)!.revision == 1
	assert h.read(Read{})!.items.len == 3
	assert a.edit('add', [sample_rectangle('red', 499)], 1)! == Receipt{1, ['red'], false}
	viewer.level = 'participant'
	viewer.epoch++
	move := h.edit('change', [change('green', 'x', 3), change('gone', 'w', 11)], 1)!
	assert move == Receipt{2, ['green'], true}
	if _ := b.edit('change', [change('green', 'color', 'blue')], 1) {
		assert false
	} else {
		assert err.msg() == conflict
	}
	assert b.edit('change', [change('green', 'color', 'blue')], -1)!.revision == 3
	green := a.read(Read{ after: 0, region: dashboard.BoardRect{ x: 0, y: 0, w: 20, h: 40 } })!
	assert green.items.len == 1 && green.more == 0
	assert field(green.items[0].as_map(), 'x').int() == 3
	assert str_field(field(green.items[0].as_map(), 'style').as_map(), 'color') == 'blue'
	assert h.undo(3)!.revision == 4
	assert h.redo(4)!.revision == 5
	assert b.edit('change', [change('green', 'x', 64)], 5)!.revision == 6
	assert !h.undo(6)!.modified
	assert field(h.read(Read{ after: 0 })!.items[0].as_map(), 'x').int() == 64
	assert a.edit('erase', [json2.Any('red')], 6)!.revision == 7
	assert b.edit('restore', [json2.Any('red')], 7)!.revision == 8
	assert h.read(Read{ first: 1 })!.more == 2
	assert h.read(Read{ first: 1, after: 0 })!.more == 1
	viewer.level = 'none'
	if _ := h.read(Read{}) {
		assert false
	}
	expect_denied(h, 'erase', [json2.Any('blue')])!
	expect_denied(h, 'restore', [json2.Any('red')])!
	for wrong in [Scope{ ...scope, product: 'other' }, Scope{ ...scope, room: rand.uuid_v4() },
		Scope{ ...scope, board: rand.uuid_v4() }] {
		if _ := owner.board(root, wrong, false) {
			assert false
		}
	}
	assert b.edit('retire', [], 8)!.revision == 9
	if _ := owner.board(root, scope, true) {
		assert false
	}
	if _ := a.read(Read{}) {
		assert false
	}
	expect_denied(a, 'add', [sample_rectangle('late', 9)])!
}

fn test_revocation_generation_and_sqlite_failure_never_publish_partial_edits() ! {
	root := temporary_board_root()!
	defer { os.rmdir_all(root) or {} }
	scope := person_scope()
	mut auth := &Rights{}
	b := auth.board(root, scope, true)!
	defer { b.close() }
	before := b.edit('add', [sample_rectangle('old', 9)], 0)!
	auth.rotate_at = auth.reads + 2
	expect_denied(b, 'add', [sample_rectangle('refused', 11)])!
	assert b.read(Read{})!.revision == before.revision
	auth.revoke_at = auth.reads + 2
	expect_denied(b, 'erase', [json2.Any('old')])!
	auth.level = 'admin'
	auth.epoch++
	assert b.read(Read{})!.items.len == 1
	auth.rotate_at = auth.reads + 2
	if _ := b.read(Read{}) {
		assert false
	}
	mut fault := storage.private_sqlite_writer(root, scope.file())!
	fault.exec("CREATE TRIGGER fail BEFORE INSERT ON items WHEN NEW.item='blocked' BEGIN SELECT RAISE(ABORT,'private'); END")!
	fault.close()
	expect_denied(b, 'add', [sample_rectangle('fresh', 9), sample_rectangle('blocked', 10)])!
	mut restore := storage.private_sqlite_writer(root, scope.file())!
	restore.exec('DROP TRIGGER fail')!
	restore.close()
	reopened := auth.board(root, scope, false)!
	defer { reopened.close() }
	saved := reopened.read(Read{})!
	assert saved.items.len == 1 && saved.revision == before.revision
	assert b.undo(before.revision)!.ids == ['old']
	assert reopened.read(Read{})!.items.len == 0
	assert b.redo(-1)!.ids == ['old']
	assert b.edit('clear', [], -1)!.modified
	if _ := b.undo(-1) {
		assert false
	}
	assert !b.edit('clear', [], -1)!.modified
	assert b.edit('add', [sample_rectangle('new', 0)], -1)!.modified
	assert field(b.read(Read{})!.items[0].as_map(), 'z').int() == 1
}

fn test_only_original_incarnations_and_applied_fields_can_be_undone() ! {
	root := temporary_board_root()!
	defer { os.rmdir_all(root) or {} }
	s := person_scope()
	mut auth := &Rights{}
	a := auth.board(root, s, true)!
	b := auth.board(root, Scope{ ...s, principal: sha('other') }, false)!
	defer {
		a.close()
		b.close()
	}
	a.edit('add', [sample_rectangle('kept', 1), sample_rectangle('reuse', 2)], 0)!
	b.edit('erase', [json2.Any('reuse')], -1)!
	b.edit('add', [sample_rectangle('reuse', 3)], -1)!
	assert a.undo(-1)!.ids == ['kept']
	assert a.redo(-1)!.ids == ['kept']
	a.edit('change', [change('kept', 'x', 3), change('kept', 'x', 4), change('absent', 'w', 8)], -1)!
	assert a.undo(-1)!.modified
	assert field(b.read(Read{})!.items[0].as_map(), 'x').int() == 1
	assert a.redo(-1)!.modified
	assert field(b.read(Read{})!.items[0].as_map(), 'x').int() == 4
	a.edit('erase', [json2.Any('kept')], -1)!
	b.edit('clear', [], -1)!
	assert !a.undo(-1)!.modified
	assert a.read(Read{})!.items.len == 0
	if _ := a.redo(-1) {
		assert false
	}
}

fn test_bad_inputs_and_per_page_history_limits() ! {
	root := temporary_board_root()!
	defer { os.rmdir_all(root) or {} }
	mut auth := &Rights{}
	s := person_scope()
	b := auth.board(root, s, true)!
	defer { b.close() }
	sample := sample_rectangle('a', 0)
	for key in ['z', 'author', 'board', 'who', 'session', 'unexpected'] {
		mut forged := sample.as_map().clone()
		forged[key] = 'private'
		if _ := b.edit('add', [json2.Any(forged)], -1) {
			assert false
		}
	}
	for key in ['x', 'rotation', 'fill', 'item', 'author', 'stroke', 'text', 'color'] {
		if _ := b.edit('change', [change('a', key, '')], -1) {
			assert false
		}
	}
	for id in ['', 'a'.repeat(65), 'N\x00UL'] {
		if _ := b.edit('add', [sample_rectangle(id, 0)], -1) {
			assert false
		}
	}
	if _ := b.edit('add', []json2.Any{len: 501, init: sample}, -1) {
		assert false
	}
	assert b.read(Read{})!.revision == 0
	assert b.edit('add', [sample], 0)!.revision == 1
	if _ := b.edit('change', [change('a', 'x', 22), change('a', 'text', 'words')], 1) {
		assert false
	}
	assert b.read(Read{})!.revision == 1
	assert b.edit('change', [change('a', 'x', 2)], 1)!.revision == 2
	mut entries := []Gesture{}
	for i in 0 .. 101 { append_entry(mut entries, gesture(1, [Part{'item', i, '{}', ''}])) }
	assert entries.len == 100 && entries[0].parts[0].z == 1
	append_entry(mut entries, gesture(3, [Part{'big', 5, 'a'.repeat(524288), ''}]))
	assert entries.len == 100
	assert field(parse_json(b.state.history.done.last().parts[0].before)!.as_map(), 'x').int() == 0
}

fn distribution(ns []i64) json2.Any {
	mut sorted := ns.clone()
	sorted.sort()
	return {
		'ns':  json2.Any(ns.map(json2.Any(it)))
		'p50': sorted[49]
		'p95': sorted[94]
		'p99': sorted[98]
	}
}

fn test_measure_board_operations() ! {
	if os.getenv('HASHISH_BOARD_BENCH') != '1' { return }
	root := temporary_board_root()!
	defer { os.rmdir_all(root) or {} }
	mut auth := &Rights{}
	scope := person_scope()
	board := auth.board(root, scope, true)!
	reader := auth.board(root, Scope{ ...scope, principal: sha('reader') }, false)!
	defer {
		board.close()
		reader.close()
	}
	mut seed := []json2.Any{}
	for i in 0 .. 500 { seed << sample_rectangle('s' + i.str(), i) }
	board.edit('add', seed, 0)!
	mut edits := []i64{}
	mut reads := []i64{}
	mut undos := []i64{}
	mut timer := time.new_stopwatch()
	for i in 0 .. 110 {
		timer.restart()
		rec := board.edit('change', [change('s480', 'x', i)], -1)!
		edit_ns := timer.elapsed().nanoseconds()
		timer.restart()
		page := reader.read(Read{ after: 467, first: 20 })!
		read_ns := timer.elapsed().nanoseconds()
		assert page.revision == rec.revision && page.items.len == 20 && page.more == 12
		assert field(page.items[12].as_map(), 'x').int() == i
		timer.restart()
		undone := board.undo(rec.revision)!
		undo_ns := timer.elapsed().nanoseconds()
		assert undone.modified
		if i >= 10 {
			edits << edit_ns
			reads << read_ns
			undos << undo_ns
		}
	}
	println(json2.encode(json2.Any({
		'items':  json2.Any(500)
		'warmup': 10
		'edit':   distribution(edits)
		'read':   distribution(reads)
		'undo':   distribution(undos)
	})))
}
