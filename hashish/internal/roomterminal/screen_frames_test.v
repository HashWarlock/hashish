module roomterminal

import json2
import math
import os
import time

struct DisplayChange {
	y       int
	wrapped bool
	replace bool
}

struct DisplayExpected {
	changes       []DisplayChange
	grid          ScreenGrid
	hits          []string
	text          []string
	scale         f64
	inline_width  f64
	visible       bool
	style         string
	color         string
	left          f64
	top           f64
	scrolling     bool
	scroll_top    f64
	scroll_height f64
}

struct DisplayTrace {
	clear    bool
	frame    ScreenFrame
	expected DisplayExpected
}

struct DisplayCopy {
	frame int
	first int
	start int
	last  int
	end   int
	text  string
}

struct DisplayTimer {
	at     i64
	action string
	ready  bool
}

struct DisplayVisit {
	at       i64
	shown    string
	windows  []ToolWindow
	screens  []PaneScreen
	expected ScreenList
}

struct DisplayFixture {
	revision string
	draws    []DisplayTrace
	copies   []DisplayCopy
	visits   []DisplayVisit
	timers   []DisplayTimer
}

fn display_fixture() !DisplayFixture {
	text := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-terminal-display.json').to_string()
	fixture := json2.decode[DisplayFixture](text)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return fixture
}

fn display_start(mut p TerminalPane) !TerminalDisplay {
	p.visit_terminal('a')!
	v := p.screen_visit()!
	p.observe_screens(v, 1, [ToolWindow{ terminal: 'a' }], [], 0)!
	return p.bind_display(v, 'a')!
}

fn test_pi_terminal_rows_and_selection() ! {
	fixture := display_fixture()!
	assert fixture.draws.len == 21 && fixture.copies.len == 5 && fixture.timers.len == 10
	mut p := TerminalPane{}
	mut display := display_start(mut p)!
	mut paints := []ScreenPaint{}
	mut hits := 0
	mut replaced := 0
	mut copied := 0
	for i, t in fixture.draws {
		if t.clear {
			old := display
			display = p.bind_display(p.screen_visit()!, 'a')!
			assert !old.live() && old.stream() != display.stream()
		}
		f := t.frame
		out := display.draw(f, i)!
		e := t.expected
		assert out.stream == display.stream() && out.base == f.sequence - 1
		assert !out.deferred && out.rows == f.rows && out.sequence == f.sequence
		assert out.grid == e.grid && out.scale == e.scale && out.inline_width == e.inline_width
		assert out.cursor.visible == e.visible && out.cursor_color == e.color
		if e.visible {
			assert out.cursor.style == e.style
		}
		assert out.left == e.left && out.top == e.top
		assert out.scrolling == e.scrolling
		assert math.abs(out.scroll_top - e.scroll_top) < 0.001
		assert math.abs(out.scroll_height - e.scroll_height) < 0.001
		assert out.patches.len == e.changes.len, i.str()
		for n, patch in out.patches {
			assert DisplayChange{patch.y, patch.wrapped, patch.replace} == e.changes[n]
			if patch.replace {
				replaced++
			} else {
				assert patch.spans.len == 0
			}
		}
		for y, line in e.text {
			assert display.state.drawn[y].text == line
			assert e.hits[y].len == f.cols
			for x in 0 .. f.cols {
				matched := display.text_at((x + 0.5) * out.scale * f.box.cell_width, (y + 0.5) * out.scale * f.box.cell_height)
				assert matched == (e.hits[y][x] == 49), 'frame @{i}, row @{y}, column @{x}'
				hits++
			}
		}
		for part in fixture.copies {
			if part.frame == i {
				assert display.copy_text(part.first, part.start, part.last, part.end)! == part.text
				copied++
			}
		}
		paints << out
	}
	assert copied == 5 && hits == 566 && replaced == 26
	println('PASS 21 Pi frames, 26 row replacements, 566 hit tests and five text selections')
	if os.getenv('HASHISH_TERMINAL_FRAMES') == '1' { println('FRAMES ' + json2.encode(paints)) }
	display = p.bind_display(p.screen_visit()!, 'a')!
	for timer in fixture.timers {
		match timer.action {
			'select' { display.selection(timer.at, true)! }
			'release', 'end' { display.selection(timer.at, false)! }
			'poll' {}
			else {
				assert false
			}
		}
		assert display.ready(timer.at)! == timer.ready
	}
	println('PASS ten selection events including renewal, release and the exact 15-second deadline')
}

fn test_pi_terminal_titles_reachability_and_unread() ! {
	f := display_fixture()!
	assert f.visits.len == 13
	mut p := TerminalPane{}
	for i, v in f.visits {
		if i == 0 || p.shown != v.shown { p.visit_terminal(v.shown)! }
		result := p.observe_screens(p.screen_visit()!, i + 1, v.windows, v.screens, v.at)!
		assert result == v.expected, i.str()
	}
	println('PASS 13 React pane updates, title and unread identity, reachability and removal')
}

fn small_display_frame() ScreenFrame {
	return ScreenFrame{
		sequence: 1
		full:     true
		cols:     4
		rows:     2
		box:      ScreenBox{ width: 32, height: 32 }
		changed:  [
			ScreenRow{ y: 0, cells: [ScreenCell{ text: 'a' }, ScreenCell{ text: 'b' }] },
			ScreenRow{ y: 1, cells: [ScreenCell{ text: '🚀', width: 2 }, ScreenCell{ width: 0 }] },
		]
	}
}

fn test_terminal_delta_recovery_and_grant_retirement() ! {
	mut p := TerminalPane{}
	screen := display_start(mut p)!
	f := small_display_frame()
	if _ := screen.draw(ScreenFrame{ ...f, full: false }, 0) {
		assert false
	}
	assert screen.draw(f, 0)!.patches.len == 2
	if _ := screen.draw(f, 1) {
		assert false
	}
	if _ := screen.draw(ScreenFrame{ ...f, sequence: 3, full: false }, 1) {
		assert false
	}
	screen.selection(1, true)!
	delta := ScreenFrame{ ...f, sequence: 2, full: false, changed: [ScreenRow{ cells: [ScreenCell{ text: 'x' }] }] }
	held := screen.draw(delta, 22)!
	assert held.deferred && held.sequence == 1 && held.patches.len == 0
	assert screen.copy_text(0, 0, 1, -1)! == 'ab\n🚀'
	if _ := screen.copy_text(1, 1, 1, 2) {
		assert false
	}
	if _ := screen.copy_text(0, 0, 2, -1) {
		assert false
	}
	if _ := screen.ready(21) {
		assert false
	}
	screen.selection(23, false)!
	assert screen.draw(delta, 23)!.patches.len == 1
	assert screen.copy_text(0, 0, 1, -1)! == 'x\n🚀'
	assert screen.draw(ScreenFrame{ ...f, sequence: 7 }, 30)!.patches.len == 1
	if _ := screen.draw(ScreenFrame{ ...f, sequence: 6 }, 31) {
		assert false
	}
	if _ := screen.draw(ScreenFrame{ ...f, sequence: 8 }, 29) {
		assert false
	}
	pan := ScreenBox{ width: 8, height: 8, pan: true }
	assert screen.draw(ScreenFrame{ ...f, sequence: 8, box: pan }, 32)!.scale == 1
	assert screen.text_at(12, 18)
	assert !screen.text_at(-1, 0) && !screen.text_at(70, 0) && !screen.text_at(0, 70)
	visit := p.screen_visit()!
	if _ := p.bind_display(visit, 'b') {
		assert false
	}
	assert screen.live()
	p.observe_screens(visit, 2, [], [], 34)!
	assert !screen.live() && !screen.text_at(0, 0)
	if _ := screen.ready(35) {
		assert false
	}
	if _ := screen.copy_text(0, 0, 0, -1) {
		assert false
	}
	if _ := screen.draw(ScreenFrame{ ...f, sequence: 9 }, 36) {
		assert false
	}
	if _ := p.bind_display(visit, 'a') {
		assert false
	}
	if _ := p.observe_screens(visit, 1, [ToolWindow{ terminal: 'a' }], [], 40) {
		assert false
	}
	p.visit_terminal('b')!
	p.visit_terminal('a')!
	if _ := p.observe_screens(visit, 3, [ToolWindow{ terminal: 'a' }], [], 50) {
		assert false
	}
	println('PASS missed delta, refresh, held repaint, pan, revoked handles and stale A-B-A visits')
}

fn test_terminal_malformed_frames_are_atomic() ! {
	mut p := TerminalPane{}
	display := display_start(mut p)!
	first := small_display_frame()
	display.draw(first, 3)!
	replacement := ScreenRow{ y: 0, cells: [ScreenCell{ text: 'new' }] }
	bad_rows := [[ScreenCell{ width: 0 }], [ScreenCell{ width: 2 }],
		[ScreenCell{ width: 2 }, ScreenCell{ width: 1 }], [ScreenCell{ text: '\x1b[2J' }],
		[ScreenCell{ text: '\u009b' }], [ScreenCell{ text: '\xff' }], [ScreenCell{ flags: 512 }],
		[ScreenCell{ width: -1 }], [ScreenCell{ fg: 0x1000000 }], [ScreenCell{ bg: -2 }],
		[ScreenCell{ text: 'a'.repeat(257) }], []ScreenCell{len: 5}]
	for cells in bad_rows {
		invalid := ScreenFrame{
			...first
			sequence: 2
			changed:  [replacement, ScreenRow{ y: 1, cells: cells }]
		}
		if _ := display.draw(invalid, 4) {
			assert false
		}
		assert display.copy_text(0, 0, 0, -1)! == 'ab'
	}
	for invalid in [ScreenFrame{ ...first, sequence: 2, rows: 1001 },
		ScreenFrame{ ...first, sequence: 2, cols: 0 },
		ScreenFrame{ ...first, sequence: 2, box: ScreenBox{ width: math.nan(), height: 10 } },
		ScreenFrame{ ...first, sequence: 2, box: ScreenBox{ width: 10, height: 10, cell_width: 0 } },
		ScreenFrame{ ...first, sequence: 2, changed: [replacement] },
		ScreenFrame{ ...first, sequence: 2, changed: [replacement, replacement] },
		ScreenFrame{ ...first, sequence: 2, changed: [replacement, ScreenRow{ y: 2 }] },
		ScreenFrame{ ...first, sequence: 2, scroll: ScreenScroll{ total: 15, offset: 11, length: 5 } },
		ScreenFrame{ ...first, sequence: 2, cursor: ScreenCursor{ visible: true, style: 'bad' } }] {
		if _ := display.draw(invalid, 5) {
			assert false
		}
		assert display.state.sequence == 1
	}
	mut input := [ScreenCell{ text: '<img onerror="x">' }, ScreenCell{ text: 'secret', flags: 64 }]
	changed := ScreenFrame{ ...first, sequence: 2, full: false, changed: [ScreenRow{ cells: input }] }
	patch := display.draw(changed, 6)!.patches[0]
	input[0] = ScreenCell{ text: 'tamper' }
	assert display.state.drawn[0].cells[0].text == '<img onerror="x">'
	assert patch.spans.len == 2
	assert patch.spans[0].text == '<img onerror="x">' && patch.spans[1].text == ' '
	assert !json2.encode(patch).contains('secret')
	assert display.copy_text(0, 0, 0, -1)! == '<img onerror="x">'
	println('PASS rejected invalid frame and cell data atomically, literal text and invisible text')
}

fn test_terminal_screen_index_lifetime() ! {
	mut p := TerminalPane{}
	p.visit_terminal('')!
	v := p.screen_visit()!
	rows := [ToolWindow{ terminal: 'a' }, ToolWindow{ terminal: 'b' }]
	a := PaneScreen{ terminal: 'a', title: 'work', output_at: 3 }
	b := PaneScreen{ terminal: 'b', reachable: false, output_at: 4 }
	mut out := p.observe_screens(v, 1, rows, [a, b, PaneScreen{ terminal: 'orphan', title: 'foreign' }], 2)!
	assert out.shown == 'b' && out.unavailable == ['b'] && out.titles.len == 1
	old := p.bind_display(v, 'b')!
	for invalid in [[a, a], [PaneScreen{ ...a, title: 'bad\nline' }],
		[PaneScreen{ ...a, output_at: -2 }]] {
		if _ := p.observe_screens(v, 2, rows, invalid, 4) {
			assert false
		}
	}
	if _ := p.observe_screens(v, 2, [rows[0], rows[0]], [a], 5) {
		assert false
	}
	out = p.observe_screens(v, 2, rows, [a, b], 5)!
	assert old.live() && !out.titles_changed && !out.unseen_changed
	new := p.observe_screens(v, 3, [rows[0]], [a, b], 6)!
	assert new.shown == 'a' && !old.live() && new.unavailable.len == 0
	fresh := p.bind_display(v, 'a')!
	p.retire()
	assert !fresh.live()
	if _ := p.observe_screens(v, 4, rows, [a, b], 7) {
		assert false
	}
	println('PASS no orphan titles, invalid snapshots rejected, default target replacement and retirement')
}

fn test_terminal_display_timing() ! {
	if os.getenv('HASHISH_SCREEN_BENCH') != '1' { return }
	mut pane := TerminalPane{}
	d := display_start(mut pane)!
	mut samples := []i64{}
	mut frames := [][]ScreenRow{}
	for c in ['a', 'b'] {
		mut rows := []ScreenRow{}
		for y in 0 .. 24 {
			rows << ScreenRow{ y: y, cells: []ScreenCell{len: 80, init: ScreenCell{ text: c }} }
		}
		frames << rows
	}
	mut sequence := i64(0)
	for pair in 0 .. 210 {
		rows := frames[pair % 2]
		for n in 0 .. 2 {
			sequence++
			f := ScreenFrame{ sequence: sequence, full: true, cols: 80, rows: 24, box: ScreenBox{ width: 640, height: 384 }, changed: rows }
			sw := time.new_stopwatch()
			result := d.draw(f, sequence)!
			ns := sw.elapsed().nanoseconds()
			assert result.patches.len == if n == 0 { 24 } else { 0 }
			if pair >= 10 { samples << ns }
		}
	}
	assert samples.len == 400
	println('TIMES ' + json2.encode(samples))
}
