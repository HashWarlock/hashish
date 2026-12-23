module roomterminal

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode }
import json2
import os
import time

const first_id = '12345678-0000-7000-8000-000000000001'
const other_id = '12345678-0000-7000-8000-000000000002'

struct Feed {
mut:
	point    int = 46
	flipped  bool
	denied   bool
	broken   bool
	changed  bool
	bad_more bool
	calls    int
}

fn (mut feed Feed) read(id string, revision int, last int) !json2.Any {
	feed.calls++
	if feed.denied { return error('private message') }
	if id == '' {
		first := json2.Any({
			'id':       json2.Any(first_id)
			'title':    'One'
			'archived': false
		})
		second := json2.Any({
			'id':       json2.Any(other_id)
			'title':    '\x1b]0;evil\x07Two'
			'archived': true
		})
		return {
			'vrooms': json2.Any(if feed.flipped { [second, first] } else { [first, second] })
		}
	}
	point := if revision == 0 { feed.point } else { revision }
	total := point - 1
	end := if last == 0 { total } else { last }
	mut rows := []json2.Any{}
	start := if end > 20 { end - 20 } else { 0 }
	prefix := if feed.changed { 'Replacement ' } else { 'Entry ' }
	for i in start .. end {
		rows << json2.Any({
			'id':      json2.Any(i + 1)
			'role':    'user'
			'message': prefix + (i + 1).str() + '  ' + '配送と品質 ✓ '.repeat(45) + 'end'
			'actor':   'private'
		})
	}
	return {
		'id':       json2.Any(id)
		'revision': if feed.broken { point + 1 } else { point }
		'total':    total
		'items':    rows
		'more':     (end > rows.len) != feed.bad_more
	}
}

fn start_browser(mut feed Feed, id string) !Browser {
	return open(id, fn [mut feed] (room string, point int, last int) !json2.Any {
		return feed.read(room, point, last)!
	})
}

fn test_anchored_pages_survive_append_and_resume_following_at_end() ! {
	mut feed := &Feed{}
	mut b := start_browser(mut feed, first_id)!
	assert b.rows.len == 20 && b.index == 19 && b.last == 45
	assert b.follows()
	feed.point = 47
	b.handle('poll', 80, 24)!
	assert b.last == 46 && b.revision == 47 && b.rows.first().id == '27'
	b.handle('left', 80, 24)!
	assert b.rows.first().id == '7' && b.rows.last().id == '26'
	b.handle('left', 80, 24)!
	assert b.rows.len == 6 && b.last == 6 && b.rows.first().id == '1'
	feed.point = 2
	b.handle('poll', 80, 24)!
	assert b.last == 6 && b.revision == 47 && !b.follows()
	b.handle('right', 80, 24)!
	assert b.rows[b.index].id == '7'
	b.handle('right', 80, 24)!
	assert b.rows[b.index].id == '27' && !b.follows()
	b.handle('end', 80, 24)!
	assert b.follows()
	b.handle('poll', 80, 24)!
	assert b.revision == 2 && b.last == 1
	b.handle('r', 80, 24)!
	assert b.rows.len == 1 && b.rows.first().id == '1'
}

fn test_directory_identity_reordering_detail_reflow_and_exit() ! {
	mut feed := &Feed{}
	mut b := start_browser(mut feed, '')!
	b.handle('down', 80, 24)!
	feed.flipped = true
	b.handle('poll', 80, 24)!
	plain := b.screen(80, 24, false, false)!
	assert plain.contains('> [Archived] Two') && !plain.contains('evil')
	assert b.index == 0
	b.handle('enter', 80, 24)!
	assert b.room == other_id
	b.handle('enter', 80, 24)!
	assert b.detail && !b.follows()
	b.handle('end', 36, 7)!
	assert b.offset > 0
	feed.point = 55
	b.handle('poll', 36, 7)!
	assert b.detail && b.offset > 0 && b.revision == 46
	for width in [30, 36, 58, 80, 160, 241, 10000] {
		screen := b.screen(width, 10, true, false)!
		assert chord.sanitize_output(screen).contains('end') && !screen.contains('private')
		assert chord.filter_output(screen)! == screen
	}
	assert b.screen(20, 5, false, false)!.contains('Resize')
	b.handle('escape', 80, 24)!
	assert !b.detail
	b.handle('escape', 80, 24)!
	assert b.room == '' && b.rows[b.index].id == other_id
	assert !b.handle('escape', 80, 24)!
	assert b.closed && b.rows.len == 0
}

fn test_denial_or_changed_pinned_revision_drops_every_row() ! {
	for denied in [false, true] {
		mut feed := &Feed{}
		mut b := start_browser(mut feed, first_id)!
		b.handle('up', 70, 16)!
		feed.denied = denied
		feed.broken = !denied
		if _ := b.handle('poll', 70, 16) {
			assert false
		} else {
			assert !err.msg().contains('private')
		}
		assert b.closed && b.rows.len == 0 && b.room == ''
		if _ := b.screen(70, 16, true, true) {
			assert false
		}
		if _ := b.handle('r', 70, 16) {
			assert false
		}
		assert feed.calls == 2
	}
}

fn test_empty_to_first_message_and_bounded_unicode_width() ! {
	mut feed := &Feed{ point: 1 }
	mut b := start_browser(mut feed, first_id)!
	assert b.screen(70, 14, false, false)!.contains('No messages')
	b.handle('enter', 70, 14)!
	assert !b.detail
	feed.point = 2
	b.handle('poll', 70, 14)!
	assert b.last == 1 && b.rows.len == 1
	assert clip('a界bc', 4) == 'a界>'
	assert wrap_text('ab界cd', 4) == ['ab界', 'cd']
	assert contracts.terminal_page(2147483647, 2147483645, true) == 2147483647
	assert contracts.terminal_page(2147483647, 2147483647, false) == 2147483627
	assert contracts.terminal_jump(2147483647, 2147483644, 100, true) == 2147483647
	assert contracts.terminal_jump(2147483647, 2147483647, 100, false) == 2147483627
	assert contracts.terminal_jump(1, 1, 1, false) == 1
}

fn test_page_keys_cross_boundaries_and_limit_history_to_two_authorized_pages() ! {
	mut feed := &Feed{ point: 106 }
	mut b := start_browser(mut feed, first_id)!
	for i, ordinal in [85, 65, 45, 25, 5, 1, 1] {
		b.handle('pageup', 100, 120)!
		assert b.rows[b.index].id == ordinal.str()
		assert b.rows.len <= 20
		items := b.history.snapshot()!.items
		assert items.len <= 41
		assert items[0].kind == if i < 4 { 'earlier' } else { 'entry' }
		assert items.last().entry.id == if i < 4 { ordinal + 20 } else { 25 }
	}
	assert feed.calls == 6
	b.handle('pagedown', 80, 12)!
	assert b.rows[b.index].id == '9' && feed.calls == 7
	b.handle('pageup', 80, 12)!
	assert b.rows[b.index].id == '1' && feed.calls == 8
	b.handle('r', 80, 12)!
	assert b.rows[b.index].id == '105' && feed.calls == 9 && b.follows()
	assert b.history.snapshot()!.items.len == 21
	b.handle('escape', 80, 12)!
	assert b.history.item_version() == none && b.adjacent == 0
}

fn test_pinned_overlap_compares_fresh_rows_and_clears_history_on_failure() ! {
	for fault in ['denied', 'changed', 'more', 'detail'] {
		mut feed := &Feed{}
		mut b := start_browser(mut feed, first_id)!
		b.handle('left', 80, 24)!
		assert b.history.snapshot()!.items.len == 41
		if fault == 'detail' {
			b.handle('enter', 80, 24)!
			b.handle('end', 36, 7)!
			offset := b.offset
			b.handle('poll', 48, 10)!
			assert b.detail && b.offset == offset && offset > 0 && b.rows[b.index].id == '25'
		}
		feed.denied = fault == 'denied'
		feed.bad_more = fault == 'more'
		feed.changed = fault in ['changed', 'detail']
		before := feed.calls
		key := if fault == 'detail' { 'poll' } else if fault == 'more' { 'left' } else { 'right' }
		if _ := b.handle(key, 80, 24) {
			assert false, fault
		} else {
			assert err.msg() == 'Terminal read unavailable'
		}
		assert feed.calls == before + 1
		assert b.closed && b.history.item_version() == none && b.rows.len == 0 && b.adjacent == 0
		assert b.room == '' && b.last == 0 && b.total == 0 && b.revision == 0
	}
}

fn test_readers_of_the_same_revision_have_separate_histories() ! {
	mut original := &Feed{}
	mut alternate := &Feed{ changed: true }
	mut first := start_browser(mut original, first_id)!
	mut other := start_browser(mut alternate, first_id)!
	first.handle('left', 80, 24)!
	other.handle('left', 80, 24)!
	first.handle('q', 80, 24)!
	other.handle('right', 80, 24)!
	assert other.rows[0].text.starts_with('Replacement 26 ')
	assert first.history.item_version() == none
	assert other.history.snapshot()!.items.len == 41
}

fn test_terminal_view_benchmark() ! {
	mode := os.getenv('HASHISH_TERMINAL_BENCH')
	if mode !in ['1', 'pages'] { return }
	pages := mode == 'pages'
	mut feed := &Feed{}
	if pages { feed.point = 2221 }
	mut browser := start_browser(mut feed, first_id)!
	mut ns := []i64{cap: 100}
	for i in 0 .. 110 {
		key := if pages { 'pageup' } else if i % 2 == 0 { 'up' } else { 'down' }
		selected := if pages { 2200 - 20 * i } else if i % 2 == 0 { 44 } else { 45 }
		timer := time.new_stopwatch()
		browser.handle(key, 100, 24)!
		paint := browser.screen(100, 24, true, true)!
		elapsed := timer.elapsed().nanoseconds()
		assert paint.contains('> ' + selected.str() + '  user')
		assert !paint.contains('private')
		if i >= 10 { ns << elapsed }
	}
	assert feed.calls == if pages { 111 } else { 1 }
	mut ordered := ns.clone()
	ordered.sort()
	println(encode(json2.Any({
		'columns':  json2.Any(100)
		'readCalls': feed.calls
		'rows':     24
		'messages': browser.rows.len
		'warmup':   10
		'samples':  ns.len
		'ns':       json2.Any(ns.map(json2.Any(it)))
		'p50Ns':    ordered[49]
		'p95Ns':    ordered[94]
		'p99Ns':    ordered[98]
	})))
}

fn test_reader_translation_catalogs_leave_product_text_alone() ! {
	mut feed := &Feed{}
	mut b := start_browser(mut feed, '')!
	baseline := b.screen(110, 24, true, true)!
	assert captions.len == 8
	for catalog in captions {
		assert catalog.messages.len == 21
		assert b.localize(catalog.locale, [])! == catalog.locale
		for id, _ in captions[0].messages {
			text := catalog.messages[id]
			assert text.len > 0 && !text.contains('\x1b')
			assert b.label(id) == text
		}
		visible := b.screen(110, 24, true, true)!
		assert visible.contains(catalog.messages['rooms']) && visible.contains('> One')
		assert !visible.contains('evil') && !visible.contains('{n}')
		if catalog.locale == 'en' {
			assert visible == baseline
		}
		b.handle('enter', 110, 24)!
		assert b.screen(110, 24, false, false)!.contains(catalog.messages['messages'])
		b.handle('enter', 110, 24)!
		for width in [30, 42, 80, 120] {
			pinned := b.screen(width, 10, false, false)!
			assert pinned.contains(catalog.messages['pinned'])
			assert pinned.contains('Entry 45 ') && !pinned.contains('private')
			assert chord.filter_output(pinned)! == pinned
		}
		b.handle('escape', 110, 24)!
		b.handle('escape', 110, 24)!
	}
	assert b.localize('fr-CA', ['de-DE'])! == 'fr'
	assert b.localize('', ['es-MX'])! == 'es'
	assert b.localize('\x1b[1m', [])! == 'en'
	assert b.screen(110, 24, true, true)! == baseline
}
