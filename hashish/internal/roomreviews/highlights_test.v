module roomreviews

import encoding.utf16
import hashish.internal.model { sha }
import hashish.internal.storage
import json2
import os
import rand

struct RangeCall {
	kind       string
	source     string
	repeat     int
	words      string
	n          int
	found      bool
	start      int
	end        int
	occurrence int
	count      int
	kept       string
}

struct Projection {
	source   string
	markdown string
	live     []int
	rendered []int
}

struct MarkCase {
	source   string
	visible  string
	selected string
	start    int
	end      int
	lo       int
	hi       int
}

struct RangeTape {
	marks       []MarkCase
	revision    string
	cases       int
	calls       []RangeCall
	projections []Projection
}

fn test_pinned_source_ranges_and_line_breaks() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomreviews/pi-ranges.json').to_string()
	tape := json2.decode[RangeTape](data, strict: true)!
	assert tape.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert tape.cases == 12 && tape.calls.len == 26 && tape.projections.len == 4
	assert tape.marks.len == 9
	for row in tape.marks {
		m := line_map(row.source)
		src := utf16.encode(m.markdown)
		sel := Selection{row.start, row.end, row.selected, true}
		if result := mark_in(m, src, 0, src.len, sel, row.visible) {
			assert result.start == row.lo && result.end == row.hi
		} else {
			assert row.lo == -1 && row.hi == -1
		}
	}
	for step in tape.calls {
		src := utf16.encode('*'.repeat(step.repeat) + step.source)
		words := utf16.encode(step.words)
		match step.kind {
			'words' {
				first, last := words_in(src, words, step.n)
				assert first == step.start && last == step.end && (first >= 0) == step.found
			}
			'match' {
				first, last, ordinal := find_words(src, words, -1, step.n)
				assert (first >= 0) == step.found && last == step.end && ordinal == step.occurrence
			}
			'cut' { assert cut_words(src, step.n) == step.kept }
			'count' { assert count_before(src, words, step.n) == step.count }
			else { assert false }
		}
	}
	for row in tape.projections {
		m := line_map(row.source)
		assert m.markdown == row.markdown
		assert row.live.len == units(row.markdown) + 1 && row.rendered.len == units(row.source) + 1
		for i, value in row.live {
			assert m.live(i) == value && m.rendered(value) == i
		}
		for i, value in row.rendered {
			assert m.rendered(i) == value
		}
	}
}

fn test_visible_highlights_use_current_live_anchor() ! {
	root := os.join_path(os.temp_dir(), 'vroom-marks-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	actor := open(Scope{root, 'dispatch', rand.uuid_v4(), rand.uuid_v4(), 'person', sha('ann')},
		fn (_ Check) Grant { return Grant{true, true, true, 1, 4102444800000} })!
	live := '# 😀\r\n\r\nfirst **first** one first'
	last := units(live) - 2
	visible := 'first  first\t  one first'
	actor.create('Planning', live)!
	range := actor.rendered_selection(1, 6, last, 'first', 'first  ', 'first  first')!
	assert range.exact && range.start == 16 && range.end == 21
	assert actor.highlight(1, 6, last, range, visible)! == Highlight{7, 12}
	assert actor.highlight(1, 6, last, range, 'first one') == none
	assert actor.highlight(1, 6, last, Selection{...range, end: 20}, visible) == none
	assert actor.highlight(1, 6, last, Selection{...range, end: 22}, visible) == none
	assert actor.highlight(1, 6, last, Selection{...range, exact: false}, visible) == none
	assert actor.highlight(1, 6, last, Selection{...range, start: 3}, visible) == none
	assert actor.highlight(1, -1, last, range, visible) == none
	assert actor.highlight(1, 6, last + 1, range, visible) == none
	joined := actor.rendered_selection(1, 6, last, 'first one', 'first ', 'first first one')!
	assert actor.highlight(1, 6, last, joined, visible)! == Highlight{7, 18}
	actor.note('', 1, range.start, range.end, 'Check dispatch')!
	assert actor.view()!.notes[0].quote == 'first'
	actor.type_at(1, range.start, range.end, 'other')!
	assert actor.highlight(1, 6, last, range, visible) == none
	assert actor.highlight(2, 6, last, range, visible) == none
	assert actor.rendered_selection(2, 3, last, 'first', '', 'first') == none
}

fn test_overlapping_highlights_and_truncated_quote() ! {
	root := os.join_path(os.temp_dir(), 'vroom-label-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	actor := open(Scope{root, 'dispatch', rand.uuid_v4(), rand.uuid_v4(), 'person', sha('ben')},
		fn (_ Check) Grant { return Grant{true, true, true, 1, 4102444800000} })!
	actor.create('Overlaps', 'banana')!
	a := actor.rendered_selection(1, 0, 6, 'ana', 'ban', 'banana')!
	assert actor.highlight(1, 0, 6, a, 'banana')! == Highlight{3, 6}
	long := 'x'.repeat(1999) + '😀end'
	revision := actor.write(1, long)!
	b := actor.rendered_selection(revision, 0, units(long), long, '', long)!
	assert b.exact && b.selected == 'x'.repeat(1999)
	assert actor.highlight(revision, 0, units(long), b, long)! == Highlight{0, 1999}
}

fn highlight_actor(scope Scope) !Editor {
	return open(scope, fn (_ Check) Grant { return Grant{true, true, true, 1, 4102444800000} })!
}

fn test_draft_marks_survive_restart_and_clear_one_at_a_time() ! {
	root := os.join_path(os.temp_dir(), 'vroom-draft-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	scope := Scope{root, 'dispatch', rand.uuid_v4(), rand.uuid_v4(), 'person', sha('anna')}
	author := highlight_actor(scope)!
	other := highlight_actor(Scope{...scope, principal: sha('ben')})!
	agent := highlight_actor(Scope{...scope, principal: sha('session'), kind: 'agent'})!
	body := 'first **first** one first'
	visible := 'first first one first'
	author.create('Review', body)!
	mut key := ''
	for i, start in [0,8,20] {
		key = author.note_selection(key, 1, Selection{start, start + 5, 'first', true}, 'Check ' + i.str())!
	}
	assert author.saved_highlights(1, key, visible)! == [Highlight{0,5}, Highlight{6,11}, Highlight{16,21}]
	assert other.saved_highlights(1, key, visible) == none
	assert agent.saved_highlights(1, key, visible) == none
	assert author.remove_note(key, 3) == none
	assert other.remove_note(key, 0) == none
	assert author.note_selection(key, 1, Selection{8,13,'other',true}, 'Invalid') == none
	first := author.remove_note(key, 0)!
	assert first != key && author.remove_note(key, 1) == none
	assert author.saved_highlights(1, key, visible) == none
	next := author.remove_note(first, 1)!
	assert author.view()!.notes[0].text == 'Check 1'
	other.type_at(1, 0, 0, 'first ')!
	author.fold()!
	fresh := highlight_actor(scope)!
	assert fresh.saved_highlights(2, next, 'first ' + visible)! == [Highlight{12,17}]
	assert fresh.saved_highlights(1, next, visible) == none
	other.type_at(2, 16, 19, '')!
	assert fresh.saved_highlights(3, next, 'first ' + visible)!.len == 0
	other.type_at(3, 14, 16, '')!
	fresh.fold()!
	other.type_at(4, 14, 14, 'first')!
	assert fresh.saved_highlights(5, next, 'first ' + visible)!.len == 0
	assert fresh.view()!.notes[0].deleted
	assert fresh.remove_note(next, 0)! == ''
	assert fresh.view()!.request == '' && fresh.view()!.notes.len == 0
	key = fresh.note_selection('', 5, Selection{0,5,'first',true}, 'Verify')!
	fresh.prepare(key)!
	assert fresh.remove_note(key, 0) == none
	assert fresh.view()!.pending
}

fn test_legacy_note_migration_is_transactional() ! {
	root := os.join_path(os.temp_dir(), 'vroom-legacy-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	scope := Scope{root, 'dispatch', rand.uuid_v4(), rand.uuid_v4(), 'person', sha('anna')}
	w := highlight_actor(scope)!
	mut db := storage.private_sqlite_writer(root, w.path)!
	legacy := schema.replace(', selected TEXT NOT NULL', '').replace('user_version=2', 'user_version=1')
	db.exec('BEGIN IMMEDIATE')!
	db.exec(legacy)!
	change(db, "INSERT INTO page VALUES(?,'Legacy','one',?,3,1,1)", [w.key, sha('one')])!
	id := rand.uuid_v4()
	change(db, "INSERT INTO drafts VALUES(?,?,'')", [scope.principal,id])!
	change(db, "INSERT INTO notes VALUES(?,0,0,3,0,'Check')", [scope.principal])!
	db.commit()!
	db.close()
	assert w.saved_highlights(1, id, 'one')!.len == 0
	assert w.view()!.notes[0].quote == 'one'
	assert w.remove_note(id, 1) == none
	mut check := storage.private_sqlite_reader(root, w.path)!
	assert read_rows(check, 'PRAGMA user_version', [], 1)! == [['1']]
	check.close()
	next := w.note_selection(id, 1, Selection{0, 3, 'one', true}, 'Also')!
	fresh := highlight_actor(scope)!
	assert fresh.saved_highlights(1, next, 'one')! == [Highlight{0,3}]
	assert fresh.view()!.notes.map(it.text) == ['Check', 'Also']
}
