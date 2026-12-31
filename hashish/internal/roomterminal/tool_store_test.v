module roomterminal

import hashish.internal.model
import os
import rand
import time

const first_room = '11111111-1111-4111-8111-111111111111'
const other_room = '11111111-1111-4111-8111-111111111112'

@[heap]
struct CallBench {
mut:
	root     string
	now      i64 = 100000000
	epoch    i64 = 1
	denied   string
	foreign  bool
	wrong    bool
	unlisted bool
	failure  string
	last     string
	events   []string
	offsets  []i64
	sampled  []string
	result   string
	tail     []u8
}

fn new_bench() !&CallBench {
	root := os.join_path(os.temp_dir(), 'vroom-calls-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return &CallBench{ root: root }
}

fn (mut f CallBench) open(room string) !TerminalStore {
	return store_with_clock(TerminalScope{f.root, 'catalog', room, model.sha('worker')},
		fn [mut f] (c TerminalCheck) TerminalApproval {
			return TerminalApproval{
				own_worker: !f.foreign
				live:       true
				permit:     c.action != f.denied
				work:       !f.wrong
				located:    !f.unlisted
				epoch:      f.epoch
				expires_ms: f.now + 1000
			}
		}, fn [mut f] () i64 { return f.now })!
}

fn (mut f CallBench) host(s TerminalStore) TerminalTools {
	return s.tools(fn [mut f] (e TerminalEffect) !TerminalOutcome {
		f.last = e.token
		f.events << e.kind
		if f.failure == 'lost' { return error('no reply') }
		if f.failure == 'denied' { return TerminalOutcome{ token: e.token, refused: true } }
		if f.failure == 'conflict' {
			return TerminalOutcome{ token: e.token, refused: true, applied: true }
		}
		if f.failure == 'revoke' { f.epoch++ }
		if e.kind == 'open' { f.tail = []u8{} }
		if e.input.len != 0 { f.tail << e.input }
		return TerminalOutcome{ token: e.token, applied: true, kept: 'device-42' }
	}, fn [mut f] (q TerminalSource) !TerminalSample {
		if q.mode == 'inspect' { return TerminalSample{ foreground: 'test' } }
		if q.mode == 'capture' { return TerminalSample{ screen: 'a\x1b[31mb\x1b[0m\nline 2' } }
		f.offsets << q.offset
		f.sampled << q.window.terminal
		if q.kept != 'device-42' || q.offset > f.tail.len { return error('changed') }
		if f.result == 'lost' { return error('disconnected') }
		if f.result == 'revoke' { f.epoch++ }
		if f.result == 'gap' { return TerminalSample{ history: TerminalHistory{ next: 99 } } }
		return TerminalSample{ history: TerminalHistory{ data: f.tail[int(q.offset)..].clone(), next: f.tail.len } }
	})
}

fn open_call(key string) TerminalCall {
	return TerminalCall{ kind: 'open', task: key, machine: 'dev', folder: '/w', name: 'build' }
}

fn test_terminal_sqlite_and_tool_cursors() ! {
	mut f := new_bench()!
	defer { os.rmdir_all(f.root) or {} }
	s := f.open(first_room)!
	other := f.open(other_room)!
	h := f.host(s)
	one := h.execute(open_call('a'))!
	two := h.execute(TerminalCall{ ...open_call('b'), folder: r'C:\Users\ann' })!
	windows := s.list_windows()!
	assert windows.len == 2 && one.number == 1 && two.number == 2
	assert windows[0].opened < windows[1].opened && windows[1].folder == r'C:\Users\ann'
	assert windows[0].folder == '/w'
	assert other.list_windows()!.len == 0
	other.rename_window(one.terminal, 'other') or {
		assert err.msg() == store_refused
	}
	assert s.list_windows()![0].name == 'build'
	s.rename_window(one.terminal, 'tests')!
	a := TerminalCall{ kind: 'send', task: 'send-1', name: 'tests', input: 'sample-input-8472'.bytes() }
	f.result = 'lost'
	if _ := h.execute(a) {
		assert false
	}
	assert f.events == ['open', 'open', 'send']
	f.result = ''
	back := f.open(first_room)!
	retry := f.host(back)
	answer := retry.execute(a)!
	assert answer.replay && answer.output == 'sample-input-8472' && answer.terminal == one.terminal
	assert f.events.len == 3
	assert !os.read_file(os.join_path(f.root, s.path))!.contains('sample-input-8472')
	assert f.offsets.last() == 0
	f.tail << 'second'.bytes()
	assert retry.listing()!.contains('1: tests · /w · opened by an agent · running test')
	assert retry.capture(one.terminal, 20)!.output == 'ab\nline 2'
	if _ := retry.capture(one.terminal, 100001) {
		assert false
	}
	assert back.restore_window(one.terminal)!.offset == 17
	read := TerminalCall{ kind: 'read', task: 'read-1', number: 1 }
	assert retry.execute(read)!.output == 'second'
	assert retry.execute(read)!.output == 'second'
	assert f.offsets[f.offsets.len - 2..] == [i64(17), 17]
	assert retry.execute(TerminalCall{ ...read, task: 'read-2' })!.output == ''
	assert f.offsets.last() == 23
	mismatch := terminal_wait('none', 'quiet', 1, '', false, fn (_ string, _ bool) bool {
		return true
	})!
	if _ := retry.execute(TerminalCall{ ...a, wait: mismatch }) {
		assert false
	}
	if _ := retry.execute(TerminalCall{ ...a, input: 'changed'.bytes() }) {
		assert false
	}
	if _ := retry.execute(TerminalCall{ ...a, kind: 'close', input: []u8{} }) {
		assert false
	}
	assert f.events.len == 3
	s.record_end(one.terminal, 3)!
	s.record_end(one.terminal, 9)!
	w := s.list_windows()![0]
	assert w.code? == 3
	if _ := h.execute(TerminalCall{ ...a, task: 'send-2' }) {
		assert false
	}
	close := TerminalCall{ kind: 'close', number: 1, task: 'close-1' }
	assert h.execute(close)!.number == 1
	three := h.execute(open_call('c'))!
	assert three.number == 1 && one.terminal != three.terminal
	assert retry.execute(close)!.terminal == one.terminal
	assert s.list_windows()!.map(it.terminal) == [two.terminal, three.terminal]
	if _ := retry.execute(read) {
		assert false
	}
	assert f.events == ['open', 'open', 'send', 'close', 'open']
	assert f.host(other).execute(open_call('a'))!.number == 1
	s.clear_session()!
	s.clear_session()!
	assert s.list_windows()!.len == 0 && other.list_windows()!.len == 1
	assert !retry.execute(open_call('a'))!.replay
	assert !os.read_file(os.join_path(f.root, s.path))!.contains('sample-input-8472')
	println('PASS SQLite restart and reads, retained send offset, window reuse, first exit, folder spelling, room isolation and scoped clear')
}

fn test_terminal_interrupted_dispatch() ! {
	mut f := new_bench()!
	defer { os.rmdir_all(f.root) or {} }
	s := f.open(first_room)!
	h := f.host(s)
	f.failure = 'lost'
	if _ := h.execute(open_call('a')) {
		assert false
	}
	uncertain := f.last
	assert s.list_windows()!.len == 0
	f.failure = ''
	back := f.open(first_room)!
	host := f.host(back)
	if _ := host.execute(open_call('a')) {
		assert false
	} else {
		assert err.msg() == store_uncertain
	}
	assert f.events.len == 1
	if _ := back.reconcile('a', TerminalOutcome{ token: rand.uuid_v4(), refused: true }) {
		assert false
	}
	back.reconcile('a', TerminalOutcome{ token: uncertain, applied: true, kept: 'device-42' })!
	assert host.execute(open_call('a'))!.replay && f.events.len == 1
	if _ := back.reconcile('a', TerminalOutcome{ token: uncertain, refused: true }) {
		assert false
	}
	send := TerminalCall{ kind: 'send', number: 1, task: 'z', input: 'once'.bytes() }
	f.failure = 'denied'
	if _ := host.execute(send) {
		assert false
	}
	early := f.last
	f.failure = 'conflict'
	if _ := host.execute(send) {
		assert false
	}
	if _ := host.execute(send) {
		assert false
	}
	assert f.events.len == 3 && early != f.last
	if _ := back.reconcile('z', TerminalOutcome{ token: early, refused: true }) {
		assert false
	}
	if _ := host.execute(TerminalCall{ kind: 'close', task: 'pending', number: 1 }) {
		assert false
	}
	back.reconcile('z', TerminalOutcome{ token: f.last, refused: true })!
	f.failure = ''
	assert host.execute(send)!.output == 'once'
	assert host.execute(send)!.replay && f.events.len == 4
	println('PASS unresolved effect fenced across reopen, owner reconciliation, stale token, conflicting outcome and explicit refusal')
}

fn test_terminal_late_revocation_and_capacity() ! {
	mut f := new_bench()!
	defer { os.rmdir_all(f.root) or {} }
	f.foreign = true
	if _ := f.open(first_room) {
		assert false
	}
	f.foreign = false
	s := f.open(first_room)!
	h := f.host(s)
	f.unlisted = true
	if _ := h.execute(open_call('a')) {
		assert false
	}
	f.unlisted = false
	f.wrong = true
	if _ := h.execute(open_call('a')) {
		assert false
	}
	f.wrong = false
	assert f.events.len == 0
	f.failure = 'revoke'
	if _ := h.execute(open_call('a')) {
		assert false
	}
	assert f.events.len == 1 && f.offsets.len == 0
	f.failure = ''
	f.denied = 'open'
	if _ := h.execute(open_call('a')) {
		assert false
	}
	f.denied = ''
	again := h.execute(open_call('a'))!
	assert again.replay && f.events.len == 1
	f.tail << 'tail'.bytes()
	read := TerminalCall{ kind: 'read', number: 1, task: 'r' }
	f.result = 'revoke'
	if _ := h.execute(read) {
		assert false
	}
	f.result = 'gap'
	if _ := h.execute(read) {
		assert false
	}
	f.result = ''
	assert h.execute(TerminalCall{ ...read, task: 'new' })!.output == 'tail'
	f.wrong = true
	assert s.list_windows()!.len == 0
	if _ := h.execute(read) {
		assert false
	}
	f.wrong = false
	for i in 2 .. 9 {
		assert h.execute(open_call(i.str()))!.number == i
	}
	if _ := h.execute(open_call('no')) {
		assert false
	}
	assert f.events.len == 8
	s.record_end(again.terminal, none)!
	assert h.execute(open_call('no'))!.number == 9
	println('PASS live worker and location, revocation during effects and reads, failed offsets, per-machine filtering and capacity')
}

fn test_terminal_store_plans_and_expiry() ! {
	mut f := new_bench()!
	defer { os.rmdir_all(f.root) or {} }
	s := f.open(first_room)!
	h := f.host(s)
	h.execute(open_call('a'))!
	f.now += 86400000
	h.execute(open_call('b'))!
	assert h.execute(open_call('a'))!.replay
	f.now++
	assert h.execute(open_call('a'))!.replay
	h.execute(open_call('c'))!
	assert !h.execute(open_call('a'))!.replay
	mut db := s.database(false, false)!
	defer { db.close() }
	for sql in ['SELECT ' + window_fields + window_order,
		'SELECT number,opened,agent,ended' + window_order,
		'SELECT ' + window_fields + ' FROM windows WHERE room=? AND id=?', call_query] {
		args := if sql.ends_with('opened') { [first_room] } else { [first_room, 'a'] }
		for row in window_rows(db, 'EXPLAIN QUERY PLAN ' + sql, args, 10)! {
			assert row.last().starts_with('SEARCH ') && !row.last().contains('TEMP B-TREE')
		}
	}
	println('PASS ordered and keyed SQLite plans with no sort, exact one-day boundary and sweep on new key')
}

fn test_terminal_store_timing() ! {
	if os.getenv('HASHISH_CALL_BENCH') != '1' { return }
	mut f := new_bench()!
	defer { os.rmdir_all(f.root) or {} }
	s := f.open(first_room)!
	h := f.host(s)
	h.execute(open_call('a'))!
	for i in 0 .. 105 {
		f.tail.clear()
		c := TerminalCall{ kind: 'send', task: 'bench-${i}', number: 1, input: 'x'.bytes() }
		f.tail = []u8{len: i, init: u8(120)}
		first := time.new_stopwatch()
		out := h.execute(c)!
		ms := first.elapsed().nanoseconds()
		second := time.new_stopwatch()
		again := h.execute(c)!
		replay := second.elapsed().nanoseconds()
		assert !out.replay && again.replay && out.output == 'x' && again.output == 'x'
		if i >= 5 { println('TIMING ${ms} ${replay}') }
	}
}
