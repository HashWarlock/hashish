module roomreviews

import hashish.internal.contracts
import hashish.internal.model { sha }
import hashish.internal.storage
import os
import rand
import time

struct ReaderGate {
mut:
	read        bool = true
	write       bool = true
	send        bool = true
	epoch       i64  = 1
	write_epoch i64  = 1
	read_calls  int
	revoke_at   int
}

fn reader_scope() !Scope {
	root := os.join_path(os.temp_dir(), 'vroom-reader-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return Scope{root, 'dispatch', rand.uuid_v4(), rand.uuid_v4(), 'person', sha('anna')}
}

fn for_reader(s Scope, mut gate ReaderGate) !Editor {
	return open(s, fn [mut gate] (r Check) Grant {
		if r.action == 'read' {
			gate.read_calls++
			if gate.read_calls == gate.revoke_at { gate.read = false }
		}
		write := r.action == 'type'
		return Grant{gate.read, (!write || gate.write) && (r.action != 'send' || gate.send), true,
			if write { gate.write_epoch } else { gate.epoch }, 4102444800000}
	})!
}

fn test_remembered_mode_is_personal_and_cannot_grant_access() ! {
	s := reader_scope()!
	defer { os.rmdir_all(s.root) or {} }
	mut gate := &ReaderGate{}
	w := for_reader(s, mut gate)!
	w.create('Plan', '# Plan')!
	other := for_reader(Scope{...s, principal: sha('other')}, mut gate)!
	page2 := for_reader(Scope{...s, document: rand.uuid_v4()}, mut gate)!
	page2.create('Plan two', 'Text')!
	agent := for_reader(Scope{...s, kind: 'agent', principal: sha('worker')}, mut gate)!
	initial := w.reader(0, ReadingPlace{})!
	assert initial.writable && !initial.editing && initial.redraw && initial.blocks.len == 1
	assert initial.may_send
	gate.send = false
	assert !w.reader(1, ReadingPlace{})!.may_send
	gate.send = true
	assert w.reader(-1, ReadingPlace{}) == none
	assert w.reader(0, ReadingPlace{heading: 'x'.repeat(97)}) == none
	assert agent.reader(1, ReadingPlace{}) == none
	assert agent.set_editing(1, true) == none
	assert w.set_editing(0, true) == none
	w.set_editing(1, true)!
	assert w.set_editing(1, true) == none
	fresh := for_reader(s, mut gate)!
	opened := fresh.reader(1, ReadingPlace{})!
	assert opened.editing && opened.writable && !opened.redraw && opened.blocks.len == 0
	assert !other.reader(1, ReadingPlace{})!.editing
	assert !page2.reader(1, ReadingPlace{})!.editing
	other.type_at(1, 6, 6, ' B')!
	assert fresh.set_editing(1, false) == none
	assert w.reader(1, ReadingPlace{})!.editing
	gate.write = false
	locked := w.reader(2, ReadingPlace{})!
	assert !locked.writable && !locked.editing && locked.view.markdown == '# Plan B'
	assert w.set_editing(2, false) == none
	gate.write = true
	gate.write_epoch++
	assert !w.reader(0, ReadingPlace{})!.writable
	assert w.set_editing(2, false) == none
	gate.epoch++
	fresh.set_editing(2, false)!
	assert !w.reader(2, ReadingPlace{})!.editing
	gate.revoke_at = gate.read_calls + 2
	assert w.reader(0, ReadingPlace{}) == none
	assert w.set_editing(2, true) == none
}

fn test_revision_and_live_reader_bound_the_v2_upgrade() ! {
	s := reader_scope()!
	defer { os.rmdir_all(s.root) or {} }
	mut gate := &ReaderGate{}
	w := for_reader(s, mut gate)!
	mut db := storage.private_sqlite_writer(s.root, w.path)!
	db.exec('BEGIN IMMEDIATE')!
	db.exec(schema)!
	change(db, "INSERT INTO page VALUES(?,'Legacy','one',?,3,1,1)", [w.key, sha('one')])!
	db.commit()!
	db.close()
	assert !w.reader(0, ReadingPlace{})!.editing
	assert w.set_editing(2, true) == none
	gate.revoke_at = gate.read_calls + 2
	assert w.set_editing(1, true) == none
	assert !gate.read
	mut legacy := storage.private_sqlite_reader(s.root, w.path)!
	assert read_rows(legacy, 'PRAGMA user_version', [], 1)! == [['2']]
	assert read_rows(legacy, "SELECT 1 FROM sqlite_master WHERE name='editing'", [], 1)!.len == 0
	legacy.close()
	gate.read = true
	w.set_editing(1, true)!
	assert for_reader(s, mut gate)!.reader(0, ReadingPlace{})!.editing
	mut current := storage.private_sqlite_reader(s.root, w.path)!
	assert read_rows(current, 'PRAGMA user_version', [], 1)! == [['3']]
	assert read_rows(current, 'SELECT * FROM editing', [], 1)! == [[s.principal]]
	current.close()
}

fn test_stable_reading_place_and_heading_fallback() {
	list := render_document('## Plan\n\nRepeated\n\nRepeated')
	assert list.len == 3 && list[1].key != list[2].key
	place := ReadingPlace{top: list[2].key, heading: list[0].key}
	shifted := render_document('Text\n\n## Plan\n\n**Repeated**\n\nRepeated')
	exact, at := place.resolve(shifted)
	assert exact == 1 && at == 3
	fallback, heading := place.resolve(render_document('Text\n\n## Plan\n\nRepeated\n\nChanged'))
	assert fallback == 2 && heading == 1
	missing, none_left := place.resolve(render_document('Plan\n\nRepeated'))
	assert missing == 0 && none_left == -1
	kind, _ := ReadingPlace{heading: list[1].key}.resolve(list)
	assert kind == 0
}

fn test_reader_limits_and_safe_runs() {
	for n in 0 .. 32 {
		person, read := n & 1 != 0, n & 2 != 0
		write, same, edit := n & 4 != 0, n & 8 != 0, n & 16 != 0
		mode := contracts.document_mode(person, read, write, same, edit)
		assert (mode > 0) == (person && read)
		assert (mode > 1) == (person && read && write && same)
		assert (mode == 3) == (n == 31)
		assert contracts.document_mode_change(mode, 1, 1, true) == (n == 15)
		assert contracts.document_mode_change(mode, 1, 1, false) == (n == 31)
		assert !contracts.document_mode_change(mode, 1, 2, !edit)
	}
	assert render_document('').len == 0
	blocks := render_document('# Plan\n\n- **one**\n1. two\n> ~~retired~~\n\n```v\n<b>literal</b>\n```\n\n| Step | Owner |\n| --- | --- |\n| Draft | Ann |')
	assert blocks.map(it.kind) == ['h1','li','li','blockquote','pre','table']
	assert blocks[1].list == 'ul' && blocks[2].list == 'ol'
	assert blocks[1].runs[0].kind == 'strong' && blocks[3].runs[0].kind == 'del'
	assert blocks[4].visible() == '<b>literal</b>'
	assert blocks[5].rows == [['Step','Owner'],['Draft','Ann']]
	for url in ['javascript:run', 'data:image/png,', '//host', 'https:///missing',
		'mailTO:x@host', 'mailto:a@b?bcc=team', 'https://user:pw@host', 'https://x\\y',
		'https://x y', 'https://site/' + 'a'.repeat(2050)] {
		assert !link_ok(url)
		assert reader_runs('[label](' + url + ')').all(it.kind == 'text' && it.url == '')
	}
	assert reader_runs('[site](https://example.com/x)')[0].kind == 'link'
	assert reader_runs('![hidden](https://example.com/x)').all(it.kind == 'text')
	assert reader_runs('<script>run()</script>') == [ReaderRun{'text','<script>run()</script>',''}]
	assert reader_runs('['.repeat(65536)).len == 1
	for text in ['x'.repeat(1048577), '\n'.repeat(16384), '- **a** **b**\n'.repeat(8500)] {
		literal := render_document(text)
		assert literal.len == 1 && literal[0].kind == 'pre' && literal[0].visible() == text
	}
}

fn test_crlf_and_astral_prefix_of_a_late_private_highlight() ! {
	s := reader_scope()!
	defer { os.rmdir_all(s.root) or {} }
	mut gate := &ReaderGate{}
	w := for_reader(s, mut gate)!
	prefix := 'first 🧭\r\n\r\n' + 'a'.repeat(21000) + '\r\n\r\n'
	w.create('Plan', prefix + '- ship **first** today')!
	display := w.reader(0, ReadingPlace{})!
	assert display.blocks.len == 3
	last := display.blocks[2]
	assert last.start == units(prefix.replace('\r\n', '\n'))
	anchor := w.rendered_selection(1, last.start, last.end, 'first', 'ship ', 'ship first')!
	assert anchor.exact && anchor.start == units(prefix + '- ship **')
	request := w.note_selection('', 1, anchor, 'Verify')!
	begin := units('first 🧭') + 21000 + 5
	assert w.reader_marks(1, request)! == [Highlight{begin, begin + 5}]
	assert w.reader_marks(1, request + 'x') == none
	other := for_reader(Scope{...s, principal: sha('peer')}, mut gate)!
	assert other.reader_marks(1, request) == none
	other.type_at(1, 0, 0, 'first ')!
	assert w.reader_marks(1, request) == none
	assert w.reader_marks(2, request)! == [Highlight{begin + 6, begin + 11}]
}

fn test_document_reader_benchmark() ! {
	if os.getenv('HASHISH_DOCUMENT_READER_BENCH') != '1' { return }
	s := reader_scope()!
	defer { os.rmdir_all(s.root) or {} }
	mut gate := &ReaderGate{}
	w := for_reader(s, mut gate)!
	body := '# Plan\n\n' + 'Ship the **first** step.\n\n'.repeat(500)
	w.create('Plan', body)!
	mut changed := []i64{}
	mut unchanged := []i64{}
	mut place := ReadingPlace{}
	for i in 0 .. 110 {
		mut watch := time.new_stopwatch()
		screen := w.reader(0, place)!
		full := watch.elapsed().nanoseconds()
		watch.restart()
		same := w.reader(1, place)!
		poll := watch.elapsed().nanoseconds()
		assert screen.blocks.len == 501 && screen.view.markdown == body
		assert !same.redraw && same.blocks.len == 0 && same.view.markdown == body
		if i == 0 { place = ReadingPlace{top: screen.blocks[400].key, heading: screen.blocks[0].key} }
		else { assert screen.restore == 1 && screen.target == 400 }
		if i >= 10 {
			changed << full
			unchanged << poll
		}
	}
	for name, values in {'render': changed, 'poll': unchanged} {
		order := values.sorted()
		println('reader ' + name + ' ns p50=${order[49]} p95=${order[94]} p99=${order[98]}')
	}
}
