module roomterminal

import encoding.hex
import json2
import os
import rand
import hashish.internal.model

struct CallText {
	bytes string
	text  string
}

struct CallRoute {
	parts []string
	ok    bool
	id    string
}

struct CallWait {
	fallback string
	wait     string
	seconds  f64
	pattern  string
	ignore   bool
	ok       bool
	until    string
	ms       int
	compiled string
	fold     bool
}

struct CallReport {
	front   string
	unknown bool
	exit    int
	screen  bool
	skipped i64
	waited  string
	output  string
	text    string
	capture string
	listing string
}

struct CallVisit {
	now    i64
	shown  string
	a      i64
	b      i64
	c      i64
	end    i64
	unseen []string
	count  int
}

struct CallEdit {
	before string
	after  string
	bytes  string
}

struct CallAddress {
	secure  bool
	address string
	url     string
}

struct RangeTrace {
	measured int
	whole    int
	least    int
	now      int
	min      int
	max      int
}

struct ChoiceTrace {
	mask int
	id   string
}

struct RetryTrace {
	code    int
	refusal string
	retry   bool
}

struct MachineChoice {
	own    string
	access string
	here   bool
	others []string
}

struct ToolTraces {
	ranges    []RangeTrace
	choices   []ChoiceTrace
	retries   []RetryTrace
	machines  []MachineChoice
	revision  string
	texts     []CallText
	routes    []CallRoute
	waits     []CallWait
	reports   []CallReport
	visits    []CallVisit
	activity  []CallVisit
	edits     []CallEdit
	addresses []CallAddress
}

fn test_terminal_pi_tool_traces() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-tool-calls.json').to_string()
	p := json2.decode[ToolTraces](data)!
	assert p.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert [p.texts.len, p.routes.len, p.waits.len, p.reports.len, p.visits.len, p.edits.len,
		p.addresses.len] == [85, 10, 22, 32, 12, 6, 8]
	for t in p.texts {
		assert terminal_plain(hex.decode(t.bytes)!) == t.text, t.bytes
	}
	for route in p.routes {
		id := terminal_route(route.parts) or {
			assert !route.ok
			continue
		}
		assert route.ok && id == route.id && terminal_parts(id)! == route.parts
	}
	for w in p.waits {
		// The adapter owns regexp compilation. In this replay simulate
		// the Pi engine rejecting an unfinished group and a flag group.
		r := terminal_wait(w.wait, w.fallback, w.seconds, w.pattern, w.ignore, fn (s string, _ bool) bool {
			return s.count('(') == s.count(')') && !s.starts_with('(?s)')
		}) or {
			assert !w.ok
			continue
		}
		assert w.ok && r.until == w.until && r.timeout_ms == w.ms
		assert r.pattern == w.compiled && r.ignore_case == w.fold
	}
	for r in p.reports {
		mut code := ?int(none)
		if r.exit >= 0 { code = r.exit }
		w := ToolWindow{
			terminal: 'a'
			number:   1
			name:     'dev'
			machine:  'dev'
			folder:   '/w'
			agent:    true
			ended:    if r.exit >= 0 { i64(1) } else { i64(-1) }
			code:     code
		}
		mut screen := ?string(none)
		if r.screen { screen = r.output }
		sample := TerminalSample{ foreground: r.front, foreground_unknown: r.unknown, screen: screen, waited: r.waited }
		assert terminal_answer(w, false, sample, r.output, r.skipped).text == r.text
		assert w.capture_text(r.front, r.unknown, r.output)! == r.capture
		assert terminal_list([w.description(r.front, r.unknown)!]) == r.listing
	}
	assert terminal_list([]) == 'No terminals.'
	mut pane := TerminalActivity{}
	for v in p.visits {
		mut rows := [ToolWindow{ terminal: 'a' }]
		if v.b != -2 { rows << ToolWindow{ terminal: 'b', ended: v.end } }
		mut clocks := {
			'a': v.a
		}
		if v.b >= 0 { clocks['b'] = v.b }
		assert pane.update(rows, clocks, v.shown, v.now)! == v.unseen
		assert pane.seen.len == v.count
	}
	// A hidden output and exit can appear in either order relative to
	// navigation. Use the exact observations from Pi with separate clocks.
	assert p.activity.len == 14
	for v in p.activity {
		if v.now == 0 { pane = TerminalActivity{} }
		mut rows := [ToolWindow{ terminal: 'a' }]
		mut clocks := {
			'a': v.a
		}
		if v.b >= 0 {
			rows << ToolWindow{ terminal: 'b', ended: v.end }
			clocks['b'] = v.b
		}
		if v.c >= 0 {
			rows << ToolWindow{ terminal: 'c' }
			clocks['c'] = v.c
		}
		assert pane.update(rows, clocks, v.shown, v.now)! == v.unseen
		assert pane.seen.len == v.count
	}
	for e in p.edits {
		mut keyboard := TerminalKeyboard{ typed: e.before }
		assert keyboard.change(e.after)!.data.hex() == e.bytes
	}
	for a in p.addresses {
		assert terminal_socket(a.address, 'pi.example:8443', a.secure)! == a.url
	}
	assert [p.ranges.len, p.choices.len, p.retries.len, p.machines.len] == [6, 8, 35, 9]
	for r in p.ranges {
		assert list_range(r.measured, r.whole, r.least)! == ListRange{r.now, r.min, r.max}
	}
	for c in p.choices {
		rows := ['a', 'b', 'c']
		mut windows := []ToolWindow{}
		for i, name in rows {
			windows << ToolWindow{
				terminal: name
				ended:    if (c.mask & (1 << i)) != 0 {
					i64(4)
				} else {
					i64(-1)
				}
			}
		}
		assert shown_terminal(windows, '')! == c.id
		assert shown_terminal(windows, 'b')! == 'b'
		if _ := shown_terminal(windows, 'missing') {
			assert false
		}
	}
	for t in p.retries {
		mut link := TerminalLink{}
		token := link.start()!
		assert link.disconnected(token, t.refusal, t.code) == t.retry
		if t.retry {
			next := link.start()!
			assert !link.opened(token) && !link.disconnected(token, 'gone', 4404)
			assert link.opened(next) && link.status() == 'connected'
			link.stop()
			assert !link.disconnected(next, '', 1012)
		} else if _ := link.start() {
			assert false
		}
	}
	for m in p.machines {
		r := terminal_choices(m.own, [TerminalAccess{'a', m.access}, TerminalAccess{'b', 'use'},
			TerminalAccess{'c', 'read'}])!
		assert r.here == m.here && r.others == m.others
	}
	println('PASS 247 Pi cases for output, routes, wait options, tool text, pane activity, typed edits, addresses, splitter ranges, machine access and reconnects')
}

fn test_terminal_output_limits_and_wait_precedence() ! {
	for address in ['//other', 'http://person@host/', 'bad', '/x#fragment', '/x\n'] {
		if _ := terminal_socket(address, 'pi.example', true) {
			assert false
		}
	}
	assert terminal_wait_result('match', true, false, true, false, true)! == 'match'
	assert terminal_wait_result('exit', false, false, true, false, false)! == 'exit'
	assert terminal_wait_result('quiet', false, false, false, true, false)! == 'quiet'
	assert terminal_wait_result('quiet', false, false, false, false, false)! == ''
	assert terminal_wait_result('match', false, true, false, false, false)! == 'closed'
	assert terminal_wait_result('exit', false, false, false, false, true)! == 'timeout'
	bytes := ('👋' + 'a'.repeat(16383)).bytes()
	text, cut := terminal_output(TerminalSample{ history: TerminalHistory{bytes, 4, i64(bytes.len) + 4} }, 0)!
	assert text.len == 16383 && cut == 6 && text[0] == 97
	if _ := terminal_wait('', 'none', 121, '', false, fn (_ string, _ bool) bool { return true }) {
		assert false
	}
	assert terminal_plain('x\x1b]8;;https://host\x1b\\y'.bytes()) == 'xy'
	println('PASS UTF-16 boundary, invalid routes, control data, match before exit and timeout handling')
}

struct BookItem {
	id     string
	number int
	name   string
	folder string
	kept   string
	cursor i64
	ended  bool
	code   int
}

struct BookStep {
	label string
	rows  []BookItem
}

struct BookTrace {
	events []BookStep
	calls  []string
}

fn book_snapshot(s TerminalStore, label string) !BookStep {
	mut db := s.database(false, false)!
	defer { db.close() }
	mut rows := []BookItem{}
	mut latest := i64(-1)
	for raw in window_rows(db, 'SELECT ' + window_fields + window_order, [s.scope.room], 10)! {
		w := stored_window(raw)!
		assert w.row.opened > latest
		latest = w.row.opened
		rows << BookItem{w.row.terminal, w.row.number, w.row.name, w.row.folder, w.kept, w.cursor, w.row.ended >= 0, w.row.code or { -1 }}
	}
	return BookStep{label, rows}
}

fn insert_person(s TerminalStore, id string, folder string) ! {
	mut db := s.database(false, true)!
	defer { db.close() }
	s.insert(db, id, 'm1', folder, '', false, false)!
	db.commit()!
}

fn test_pi_terminal_sqlite_trace() ! {
	expected := json2.decode[BookTrace]($embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-terminal-sqlite.json').to_string(),
		strict: true
	)!
	root := os.join_path(os.temp_dir(), 'vroom-store-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	grant := fn (_ TerminalCheck) TerminalApproval {
		return TerminalApproval{true, true, true, true, true, 1, 9007199254740991}
	}
	s := terminal_store(TerminalScope{root, 'catalog', '11111111-1111-4111-8111-111111111111', model.sha('worker')}, grant)!
	other := terminal_store(TerminalScope{root, 'catalog', '11111111-1111-4111-8111-111111111112', model.sha('worker')}, grant)!
	insert_person(s, 'a', '/w')!
	insert_person(s, 'b', r'C:\Users\ann')!
	insert_person(other, 'd', '/w')!
	assert book_snapshot(s, 'opened')! == expected.events[0]
	mut db := s.database(false, true)!
	defer { db.close() }
	window_write(db, 'UPDATE windows SET kept=? WHERE room=? AND id=?', ['device-42', s.scope.room,
		'a'])!
	db.commit()!
	s.rename_window('a', 'build')!
	read := s.reserve(TerminalCall{ kind: 'read', task: 'read', terminal: 'a' })!
	s.deliver(read, 20)!
	s.deliver(read, 10)!
	s.record_end('a', 3)!
	s.record_end('a', 9)!
	assert book_snapshot(s, 'edited')! == expected.events[1]
	c := TerminalCall{ kind: 'close', terminal: 'a', task: 'task-1' }
	t := s.reserve(c)!
	assert !t.done && !t.replay && expected.calls[0] == 'new'
	if _ := s.reserve(c) {
		assert false
	} else {
		assert err.msg() == store_uncertain && expected.calls[1] == 'begun'
	}
	assert s.interrupted(c.task)!.token == t.token
	assert s.settle(t, TerminalOutcome{ token: t.token, applied: true })!
	assert s.reserve(c)!.replay && expected.calls[2] == 'done'
	insert_person(s, 'c', '/w')!
	assert book_snapshot(s, 'reused')! == expected.events[2]
	s.clear_session()!
	assert book_snapshot(s, 'cleared')! == expected.events[3]
	assert book_snapshot(other, 'other')! == expected.events[4]
	s.register_window('a', 'm1', '/w', '', 'device-42')!
	call := s.reserve(c)!
	assert !call.replay && expected.calls[4] == 'new'
	assert !s.settle(call, TerminalOutcome{ token: call.token, refused: true })!
	assert !s.reserve(c)!.replay && expected.calls[3] == 'new'
	assert s.restore_window('a')!.kept == 'device-42'
	println('PASS five Pi Chord SQLite snapshots and new, begun, done, dropped and cleared key decisions')
}

@[heap]
struct WidthLog {
mut:
	full   bool
	widths []int
}

fn test_terminal_splitter_drag_and_storage_failure() ! {
	mut w := &WidthLog{}
	mut border := terminal_splitter(-1, fn [mut w] (width int) ! {
		if w.full { return error('storage full') }
		w.widths << width
	})!
	assert border.width() == -1
	border.grab(7, 0, 400, 180)!
	border.drag(7, 358, false)!
	assert border.width() == 222 && w.widths.len == 0
	if _ := border.drag(8, 0, true) {
		assert false
	}
	border.drag(7, 354, true)!
	assert w.widths == [226] && border.saved()
	assert border.arrow('ArrowLeft', 226)! && w.widths == [226, 242]
	w.full = true
	assert border.arrow('ArrowRight', 8)! && !border.saved() && border.width() == 0
	assert !border.arrow('Enter', 10)! && w.widths.len == 2
	println('PASS pointer capture, delayed persistence, keyboard steps, page value after full storage')
}

fn test_terminal_visit_replies_are_single_use() ! {
	mut p := TerminalPane{}
	p.visit_terminal('a')!
	if _ := p.begin('open', '', false, false) {
		assert false
	}
	stale := p.begin('open', '', true, false)!
	p.visit_terminal('b')!
	p.visit_terminal('a')!
	current := p.begin('open', '', true, false)!
	assert p.complete(stale, true, true, 'b', false, '')!.kind == 'ignore'
	assert p.complete(current, true, true, 'c', false, '')! == PaneUpdate{'push', 'c', ''}
	assert p.complete(current, true, true, 'c', false, '')!.kind == 'ignore'
	ask := p.begin('close', 'a', true, false)!
	assert p.complete(ask, true, true, '', true, 'job')! == PaneUpdate{'ask', 'a', 'job'}
	if _ := p.begin('confirm', 'other', true, false) {
		assert false
	}
	confirm := p.begin('confirm', 'a', true, false)!
	assert p.complete(confirm, true, true, '', false, '')! == PaneUpdate{'replace', '', ''}
	again := p.begin('again', 'a', true, true)!
	assert p.complete(again, true, true, 'd', false, '')! == PaneUpdate{'replace', 'd', ''}
	changed := p.begin('close', 'a', true, false)!
	assert p.complete(changed, false, true, '', true, 'job')!.kind == 'ignore'
	gone := p.begin('open', '', true, false)!
	p.retire()
	assert p.complete(gone, true, true, 'e', false, '')!.kind == 'ignore'
	if _ := p.visit_terminal('a') {
		assert false
	}
	println('PASS stale visit after A-B-A, busy confirmation, revoked reply, restart replacement and retirement')
}
