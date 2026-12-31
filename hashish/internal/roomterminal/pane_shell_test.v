module roomterminal

import json2
import os
import time

const pane_room = '3b385249-9a25-411b-bd4d-2bfa341756bc'
const pane_first = '5711508b-ea4b-4cee-a639-36ac79701307'
const pane_second = '7817508b-ea4b-4cee-a639-36ac79701308'

struct ShellExpected {
	shown    string
	narrow   bool
	state    string
	status   string
	note     string
	watching string
	input    bool
	keys     bool
	again    bool
	may_open bool
	list     bool
	switcher bool
	kill     []string
	names    []string
}

struct ShellCase {
	snapshot  PaneSnapshot
	condition string
	expected  ShellExpected
}

struct ShellKey {
	event   TerminalEvent
	keep    bool
	handled bool
	data    string
}

struct ShellFixture {
	revision  string
	cases     []ShellCase
	shortcuts []ShellKey
}

fn shell_fixture() !ShellFixture {
	data := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-terminal-pane.json').to_string()
	f := json2.decode[ShellFixture](data, strict: true)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.cases.len == 14 && f.shortcuts.len == 36
	return f
}

struct ShellDevice {
mut:
	role    string = 'read'
	content string
	writes  []string
	sizes   []int
	calls   int
}

fn shell_program(mut d ShellDevice, id string, room string) !TerminalProgram {
	return terminal_program(TerminalMachine{
		product:   'billing'
		room:      room
		terminal:  id
		authorize: fn [mut d] (t TerminalTarget) TerminalGrant {
			d.calls++
			assert t.principal == 'sha256:' + 'b'.repeat(64)
			return TerminalGrant{ read: d.role in ['read', 'use'], use: d.role == 'use', expires: 9007199254740991 }
		}
		apply:     fn [mut d] (step TerminalStep) ![]u8 {
			if step.kind == 'reset' { d.content = '' }
			if step.kind == 'bytes' { d.content += step.bytes.bytestr() }
			return []u8{}
		}
		snapshot:  fn [mut d] () ![]u8 { return d.content.bytes() }
		write:     fn [mut d] (bytes []u8) ! { d.writes << bytes.hex() }
		resize:    fn [mut d] (width int, height int) ! { d.sizes << [width, height] }
		finish:    fn (_ bool) {}
	})!
}

fn shell_for_test() !PaneShell {
	return terminal_shell('sha256:' + 'b'.repeat(64), 'billing', pane_room, terminal_messages('en', [])!)!
}

fn run_pane_case(c ShellCase) !PaneView {
	shell := shell_for_test()!
	defer { shell.retire() }
	first := shell.update(c.snapshot)!
	if first.stream != '' && c.condition == 'failed' {
		assert !shell.lost(first.stream, 'invalid', 0)!
	} else if first.state == 'connecting' && c.condition == 'connected' {
		mut device := ShellDevice{ role: if first.input { 'use' } else { 'read' } }
		program := shell_program(mut device, first.shown, pane_room)!
		defer { program.close() }
		program.connect(0, 0, 80, 24)!
		shell.attach(first.stream, program)!
		assert shell.view()!.state == 'connecting'
		assert shell.read(first.stream)!.events[0].kind == 'snapshot'
	}
	v := shell.view()!
	e := c.expected
	assert v.shown == e.shown && v.state == e.state
	assert v.status == e.status && v.note == e.note && v.watching == e.watching
	assert v.narrow == e.narrow && v.input == e.input && v.keys == e.keys
	assert v.again == e.again && v.may_open == e.may_open
	assert v.rows.map(it.label) == e.names
	assert v.rows.filter(it.close != '' && (!v.narrow || it.terminal == v.shown)).map(it.terminal) == e.kill
	return v
}

fn shell_frame(seq i64, text string) ScreenFrame {
	mut changed := []ScreenRow{}
	for i in 0 .. 46 {
		mut cells := []ScreenCell{}
		if i == 0 {
			for r in text.runes() { cells << ScreenCell{ text: r.str() } }
		}
		changed << ScreenRow{ y: i, cells: cells }
	}
	return ScreenFrame{
		sequence: seq
		full:     true
		cols:     160
		rows:     46
		box:      ScreenBox{ width: 375, height: 520 }
		changed:  changed
	}
}

struct ShellTrace {
mut:
	cases  []PaneView
	views  []PaneView
	paints []ScreenPaint
	keys   []TerminalInputResult
	writes []string
	width  int
}

fn test_pinned_pane_and_live_grants() ! {
	f := shell_fixture()!
	mut trace := ShellTrace{}
	for c in f.cases { trace.cases << run_pane_case(c)! }
	shell := shell_for_test()!
	defer { shell.retire() }
	mut d := ShellDevice{ role: 'none' }
	program := shell_program(mut d, pane_first, pane_room)!
	defer { program.close() }
	feed := program.connect(0, 0, 160, 46)!
	feed.output(0, 'seen-42'.bytes())!
	denied := f.cases[2].snapshot
	trace.views << shell.update(denied)!
	assert trace.views.last().state == 'failed' && d.calls == 0
	d.role = 'read'
	phone := f.cases[4].snapshot
	reading := shell.update(PaneSnapshot{ ...phone, sequence: 2 })!
	old := reading.stream
	shell.attach(old, program)!
	before := shell.read(old)!.events
	assert before.len == 1 && before[0].columns == 160 && before[0].rows == 46
	assert before[0].data.bytestr() == 'seen-42'
	trace.views << shell.view()!
	trace.paints << shell.draw(old, shell_frame(1, before[0].data.bytestr()), 20)!
	feed.output(program.next_offset(), 'later-42'.bytes())!
	later := shell.read(old)!.events.last().data.bytestr()
	assert later == 'later-42'
	trace.paints << shell.draw(old, shell_frame(2, later), 30)!
	trace.paints << shell.draw(old, shell_frame(3, ' '.repeat(146) + 'EDGE'), 40)!
	assert trace.paints.last().pan_width == 1280 && trace.paints.last().scale == 1
	assert !shell.resize(old, 40, 10)! && d.sizes.len == 0
	assert shell.input(old, f.shortcuts[0].event)!.sent == 0
	feed.output(program.next_offset(), 'private'.bytes())!
	d.role = 'none'
	trace.views << shell.update(PaneSnapshot{ ...denied, sequence: 3 })!
	assert trace.views.last().state == 'failed'
	if _ := shell.read(old) {
		assert false
	}
	if _ := shell.draw(old, shell_frame(4, 'late'), 42) {
		assert false
	}
	d.role = 'use'
	phone_use := f.cases[5].snapshot
	using := shell.update(PaneSnapshot{ ...phone_use, sequence: 4 })!
	stream := using.stream
	assert stream != old
	shell.attach(stream, program)!
	assert shell.input(stream, f.shortcuts[0].event)!.sent == 0
	shell.read(stream)!
	trace.views << shell.view()!
	assert !shell.lost(old, 'forbidden', 4403)!
	assert shell.input(old, f.shortcuts[0].event)!.sent == 0
	for k in f.shortcuts {
		assert terminal_keeps(k.event) == k.keep
		sent := d.writes.len
		result := shell.input(stream, k.event)!
		assert result.handled == k.handled
		assert result.sent * 2 == k.data.len
		if k.data != '' {
			assert d.writes.len == sent + 1
			assert d.writes.last() == k.data
		} else {
			assert d.writes.len == sent
		}
		trace.keys << result
	}
	trace.writes = d.writes.clone()
	assert shell.input(stream, TerminalEvent{ kind: 'input', value: 'echo typed-42' })!.sent == 13
	assert d.writes.last() == 'echo typed-42'.bytes().hex()
	feed.output(program.next_offset(), 'typed-42'.bytes())!
	reply := shell.read(stream)!.events.last()
	assert reply.data.bytestr() == 'typed-42'
	trace.paints << shell.draw(stream, shell_frame(1, reply.data.bytestr()), 50)!
	assert shell.resize(stream, 90, 30)! && d.sizes == [90, 30]
	base := f.cases[3].snapshot
	d.role = 'read'
	desktop := shell.update(PaneSnapshot{ ...base, sequence: 5, now: 100 })!
	shell.attach(desktop.stream, program)!
	shell.read(desktop.stream)!
	trace.views << shell.view()!
	for n in 0 .. 24 {
		a := PaneScreen{ terminal: pane_first, title: if n < 22 { 'zsh' } else { 'vim' }, output_at: n, reachable: n != 23 }
		b := PaneScreen{ terminal: pane_second, title: 'node', output_at: if n == 0 {
			i64(5)
		} else {
			i64(9)
		} }
		next := shell.update(PaneSnapshot{ ...base, sequence: 6 + n, now: 101 + n, screens: [
			a,
			b,
		] })!
		assert next.stream == desktop.stream && next.rows[1].unseen == (n > 0)
		trace.views << next
	}
	mut split := terminal_splitter(-1, fn (_ int) ! { return error('full') })!
	assert split.arrow('ArrowLeft', 160)! && !split.saved()
	trace.width = split.width()
	if os.getenv('HASHISH_TERMINAL_PANE') == '1' { println('PANE ' + json2.encode(trace)) }
	println('PASS 14 pane comparisons, 36 scoped keys, denial to read and use, phone pan, visible and hidden updates')
}

fn test_pane_reconnect_role_races_and_ended_screen() ! {
	f := shell_fixture()!
	shell := shell_for_test()!
	defer { shell.retire() }
	base := f.cases[3].snapshot
	a := shell.update(base)!
	mut d := ShellDevice{}
	wrong := shell_program(mut d, pane_first, pane_second)!
	wrong.connect(0, 0, 80, 24)!
	if _ := shell.attach(a.stream, wrong) {
		assert false
	}
	assert d.calls == 0
	wrong.close()
	p := shell_program(mut d, pane_first, pane_room)!
	feed := p.connect(0, 0, 80, 24)!
	feed.output(0, 'kept'.bytes())!
	shell.attach(a.stream, p)!
	assert shell.read(a.stream)!.events.first().data.bytestr() == 'kept'
	p.release()
	lost := shell.read(a.stream)!
	assert lost.code == 1012 && lost.events.len == 0
	b := shell.view()!
	assert b.state == 'connecting' && b.stream != a.stream
	next := shell_program(mut d, pane_first, pane_room)!
	defer { next.close() }
	next_feed := next.connect(0, 4, 80, 24)!
	next_feed.output(0, 'kept'.bytes())!
	shell.attach(b.stream, next)!
	assert !shell.lost(a.stream, '', 1012)!
	assert shell.read(b.stream)!.events.first().data.bytestr() == 'kept'
	next_feed.output(4, 'queued'.bytes())!
	d.role = 'none'
	refused := shell.read(b.stream)!
	assert refused.code == 4403 && refused.events.len == 0
	assert shell.view()!.state == 'failed'
	assert shell.update(PaneSnapshot{ ...base, sequence: 2 })!.stream == ''
	d.role = 'use'
	use := f.cases[5].snapshot
	c := shell.update(PaneSnapshot{ ...use, sequence: 3 })!
	shell.attach(c.stream, next)!
	shell.read(c.stream)!
	d.role = 'read'
	assert shell.input(c.stream, f.shortcuts[0].event)!.sent == 0
	assert d.writes.len == 0
	stale := shell.view()!
	assert stale.stream != c.stream
	if _ := shell.attach(stale.stream, next) {
		assert false
	}
	assert next.state.viewers.len == 0
	dx := shell.update(PaneSnapshot{ ...base, sequence: 4 })!
	assert dx.stream != a.stream && dx.stream != b.stream
	if _ := shell.update(PaneSnapshot{ ...use, sequence: 3 }) {
		assert false
	}
	shell.attach(dx.stream, next)!
	shell.read(dx.stream)!
	next_feed.end(7)!
	assert shell.read(dx.stream)!.code == 4000
	assert shell.view()!.state == 'ended' && shell.view()!.status == 'Exited with code 7'
	assert shell.draw(dx.stream, shell_frame(1, 'finished'), 50)!.stream == dx.stream
	assert !shell.lost(dx.stream, '', 1012)!
	assert !shell.resize(dx.stream, 100, 25)!
	malformed := PaneSnapshot{ ...base, sequence: 5, machines: [base.machines[0], base.machines[0]] }
	if _ := shell.update(malformed) {
		assert false
	}
	if _ := shell.view() {
		assert false
	}
	if _ := shell.draw(dx.stream, shell_frame(2, 'late'), 60) {
		assert false
	}
	println('PASS scope mismatch, replacement, actual viewer denial, role ABA, final paint and malformed revocation')
}

fn test_pane_churn_benchmark() ! {
	f := shell_fixture()!
	base := f.cases[3].snapshot
	shell := shell_for_test()!
	defer { shell.retire() }
	first := shell.update(base)!
	mut watch := time.new_stopwatch()
	for i in 0 .. 1000 {
		view := shell.update(PaneSnapshot{ ...base, sequence: i + 2, now: i + 2 })!
		assert view.stream == first.stream && view.rows.len == 2 && view.revision == i + 2
	}
	println('TIMING 1000 two-row pane snapshots in ' + watch.elapsed().microseconds().str() + ' us')
}

fn shell_click(v PaneView, kind string, id string) PaneAction {
	return PaneAction{ session: v.session, revision: v.revision, stream: v.stream, kind: kind, terminal: id }
}

fn test_pane_dispatch_requires_current_target_and_live_rights() ! {
	f := shell_fixture()!
	shell := shell_for_test()!
	defer { shell.retire() }
	watch := f.cases[3].snapshot
	guest := shell.update(watch)!
	assert shell.action(shell_click(guest, 'show', pane_second))!.terminal == pane_second
	for kind in ['close', 'again', 'confirm', 'open', 'choose', 'launch'] {
		id := if kind in ['open', 'choose'] { '' } else { pane_first }
		if _ := shell.action(shell_click(guest, kind, id)) {
			assert false
		}
	}
	use := PaneSnapshot{ ...f.cases[5].snapshot, sequence: 2 }
	editor := shell.update(use)!
	if _ := shell.action(shell_click(guest, 'close', pane_first)) {
		assert false
	}
	if _ := shell.action(shell_click(editor, 'close', pane_second)) {
		assert false
	}
	if _ := shell.action(shell_click(editor, 'confirm', pane_first)) {
		assert false
	}
	if _ := shell.action(PaneAction{ ...shell_click(editor, 'open', ''), machine: 'elsewhere' }) {
		assert false
	}
	close := shell.action(shell_click(editor, 'close', pane_first))!.ticket or { return error('no ticket') }
	assert shell.answer(close, true, pane_first, true, 'build')!.kind == 'ask'
	repeat := shell.action(shell_click(editor, 'confirm', pane_first))!.ticket or { return error('no confirmation') }
	shell.update(PaneSnapshot{ ...watch, sequence: 3 })!
	again := shell.update(PaneSnapshot{ ...use, sequence: 4 })!
	assert shell.answer(repeat, true, pane_first, false, '')!.kind == 'ignore'
	add := shell.action(shell_click(again, 'open', ''))!
	assert add.machine == 'm'
	opened := shell.answer(add.ticket or { return error('opening') }, true, pane_second, false, '')!
	assert opened.kind == 'push' && opened.terminal == pane_second
	end := shell.update(PaneSnapshot{ ...f.cases[9].snapshot, sequence: 5 })!
	restart := shell.action(shell_click(end, 'again', pane_first))!
	assert shell.answer(restart.ticket or { return error('restart') }, true, pane_second, false, '')!.kind == 'replace'
	another := shell.action(shell_click(end, 'close', pane_second))!.ticket or { return error('close other') }
	gone := PaneSnapshot{ ...use, narrow: false, sequence: 6, windows: [f.cases[9].snapshot.windows.first()] }
	shell.update(gone)!
	shell.update(PaneSnapshot{ ...f.cases[9].snapshot, sequence: 7 })!
	assert shell.answer(another, true, pane_second, true, 'old')!.kind == 'ignore'
	println('PASS 6 pane actions, role and row replacement, busy confirmation and navigation')
}
