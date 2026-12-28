module roomterminal

import json2
import time
import os

struct RecoveryRead {
	capacity int
	action   string
	jump     bool
	cursor   i64
	start    i64
	next     i64
	skipped  i64
	data     string
}

struct RecoveryAction {
	op      string
	who     int
	message string
	at      i64
	width   int
	height  int
	writes  []string
	resizes [][]int
	events  [][]string
	next    i64
	data    string
	skipped i64
}

struct RecoveryFixture {
	revision string
	rings    []RecoveryRead
	sessions [][]RecoveryAction
}

fn recovery_reference() !RecoveryFixture {
	data := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/recovery.json').to_string()
	f := json2.decode[RecoveryFixture](data, strict: true)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return f
}

fn test_ring_wrap_and_forward_gaps_follow_absolute_offsets() ! {
	reads := recovery_reference()!.rings
	assert reads.len == 200
	mut ring := TerminalRing{}
	for i, row in reads {
		if ring.buffer.len != row.capacity {
			ring = TerminalRing{ buffer: []u8{len: row.capacity} }
		}
		if i % 5 == 0 {
			if row.jump {
				ring.skip(row.action.i64())
			} else {
				ring.append(row.action.bytes())!
			}
		}
		result := ring.since(row.cursor)!
		assert result.next == row.next && ring.start == row.start
		assert result.skipped == row.skipped
		assert result.data.hex() == row.data
	}
}

struct RecoveryMachine {
mut:
	now     i64 = 1000
	expiry  i64 = 6000
	access  map[string]string
	screen  []u8
	writes  []string
	resizes [][]int
	stops   []bool
	fail    string
}

fn principal_for(index int) string {
	return 'sha256:' + (index + 1).str().repeat(64)
}

fn recovery_machine(mut p RecoveryMachine) TerminalMachine {
	return TerminalMachine{
		product:   'billing'
		room:      '3b385249-9a25-411b-bd4d-2bfa341756bc'
		terminal:  '5711508b-ea4b-4cee-a639-36ac79701307'
		authorize: fn [mut p] (t TerminalTarget) TerminalGrant {
			assert t.product == 'billing' && t.room == '3b385249-9a25-411b-bd4d-2bfa341756bc'
			assert t.terminal == '5711508b-ea4b-4cee-a639-36ac79701307'
			access := p.access[t.principal]
			return TerminalGrant{ read: access in ['read', 'use'], use: access == 'use', expires: p.expiry }
		}
		apply:     fn [mut p] (s TerminalStep) ![]u8 {
			if p.fail == 'apply' { return error('private parser error') }
			if s.kind == 'reset' { p.screen.clear() }
			if s.kind == 'bytes' {
				p.screen << s.bytes
				if u8(63) in s.bytes { return 'reply'.bytes() }
			}
			return []u8{}
		}
		snapshot:  fn [mut p] () ![]u8 {
			if p.fail == 'snapshot' { return error('private snapshot') }
			return p.screen.clone()
		}
		write:     fn [mut p] (data []u8) ! {
			p.writes << data.hex()
			if p.fail == 'write' { return error('private device') }
		}
		resize:    fn [mut p] (x int, y int) ! {
			p.resizes << [x, y]
			if p.fail == 'size' { return error('private dimensions') }
		}
		finish:    fn [mut p] (removed bool) {
			p.stops << removed
			p.screen.clear()
		}
	}
}

fn running_fixture(mut p RecoveryMachine) !TerminalProgram {
	return program_with_clock(recovery_machine(mut p), fn [mut p] () i64 { return p.now })!
}

fn recovery_packets(batch TerminalBatch) []string {
	mut messages := []string{}
	for event in batch.events {
		match event.kind {
			'snapshot', 'size' {
				messages << '${event.kind}/${event.columns}/${event.rows}'
				if event.kind == 'snapshot' { messages << event.data.hex() }
			}
			'output' { messages << event.data.hex() }
			'driving' { messages << 'drive/${event.drive}' }
			'ended' {
				messages << if event.known { 'end/${event.exit_code}' } else { 'end/unknown' }
			}
			else {
				assert false
			}
		}
	}
	if batch.code != 0 { messages << 'closed/${batch.code}' }
	return messages
}

fn test_program_replays_pinned_pi_device_and_access_watch() ! {
	sessions := recovery_reference()!.sessions
	assert sessions.len == 4
	mut count := 0
	for actions in sessions {
		mut p := &RecoveryMachine{}
		program := running_fixture(mut p)!
		mut feeds := []TerminalFeed{}
		mut viewers := []TerminalViewer{}
		mut closed := []bool{}
		for step in actions {
			count++
			id := step.who
			match step.op {
				'connect' { feeds << program.connect(step.at, id, step.width, step.height)! }
				'watch' {
					key := principal_for(viewers.len)
					p.access[key] = step.message
					viewers << program.watch(key)!
					closed << false
				}
				'write' { viewers[id].input(step.message.bytes())! }
				'resize' { viewers[id].resize(step.at, step.width, step.height)! }
				'out' { feeds.last().output(step.at, step.message.bytes())! }
				'detach' { feeds.last().detach()! }
				'leave' { viewers[id].disconnect() }
				'grant' {
					p.access[principal_for(id)] = step.message
					viewers[id].refresh(false)!
				}
				'failed' { viewers[id].refresh(true)! }
				'watchEnd' {
					if step.message != 'stopped' { viewers[id].refresh(true)! }
				}
				'end' {
					if step.message == 'unknown' {
						feeds.last().end(none)!
					} else {
						feeds.last().end(int(step.at))!
					}
				}
				'gone' { program.close() }
				'restart' { program.release() }
				else {
					assert false
				}
			}
			assert p.writes == step.writes, 'step ${count}'
			assert p.resizes == step.resizes
			p.writes.clear()
			p.resizes.clear()
			for i, v in viewers {
				if closed[i] {
					assert step.events[i].len == 0
					continue
				}
				batch := v.poll()!
				actual := recovery_packets(batch)
				assert actual == step.events[i], 'step ${count}, view ${i}'
				closed[i] = batch.code != 0
			}
			assert program.next_offset() == step.next
			if p.stops.len == 0 {
				history := program.state.ring.since(0)!
				assert history.data.hex() == step.data && history.skipped == step.skipped
			}
		}
		program.release()
		assert p.stops == [actions.last().op == 'gone']
	}
	assert count == 51
}

fn test_program_stale_feeds_and_offline_grants() ! {
	mut p := &RecoveryMachine{}
	program := running_fixture(mut p)!
	defer { program.release() }
	if _ := program.watch(principal_for(0)) {
		assert false
	}
	first := program.connect(0, 0, 80, 24)!
	if _ := program.watch(principal_for(0)) {
		assert false
	}
	for i in 0 .. 3 { p.access[principal_for(i)] = 'use' }
	a := program.watch(principal_for(0))!
	b := program.watch(principal_for(1))!
	c := program.watch(principal_for(2))!
	first.output(0, 'private'.bytes())!
	first.detach()!
	assert a.input('discard'.bytes())!
	assert b.input('withdrawn'.bytes())!
	assert c.input('confirmed'.bytes())!
	a.disconnect()
	p.access[principal_for(1)] = 'read'
	feed := program.connect(7, 7, 80, 24)!
	assert p.writes == ['confirmed'.bytes().hex()]
	assert b.poll()! == TerminalBatch{ code: 4409 }
	if _ := b.history(0) {
		assert false
	}
	assert c.history(0)!.data.bytestr() == 'private'
	if _ := first.output(7, 'old'.bytes()) {
		assert false
	}
	first.end(42) or { assert err.msg() == terminal_unavailable }
	assert feed.output(7, '!'.bytes())! == 1
	assert program.next_offset() == 8
	p.now = p.expiry
	assert c.poll()! == TerminalBatch{ code: 4403 }
	p.expiry = 10000
	if _ := c.history(0) {
		assert false
	}
	assert !c.input('no'.bytes())!
	assert p.writes.len == 1
}

fn test_viewer_pause_catchup_and_end_send_current_screen() ! {
	mut p := &RecoveryMachine{}
	p.access[principal_for(0)] = 'read'
	program := running_fixture(mut p)!
	defer { program.close() }
	f := program.connect(0, 0, 80, 24)!
	view := program.watch(principal_for(0))!
	assert view.poll()!.events.len == 1
	assert !view.input('no'.bytes())! && !view.resize(1, 40, 10)!
	mut flood := []u8{len: 262145, init: u8(65)}
	f.output(0, flood)!
	flood[0] = 42
	f.output(262145, 'missing'.bytes())!
	first := view.poll()!
	assert first.events.len == 1 && first.events[0].data.len == 262145
	assert first.events[0].data[0] == 65
	view.acknowledge(196608)!
	assert view.poll()!.events.len == 0
	view.acknowledge(1)!
	second := view.poll()!
	assert second.events.len == 1 && second.events[0].kind == 'snapshot'
	assert second.events[0].data == p.screen
	view.acknowledge(65536 + p.screen.len)!
	f.output(262152, flood)!
	f.output(program.next_offset(), 'tail'.bytes())!
	f.end(0)!
	batch := view.poll()!
	assert batch.events.map(it.kind) == ['output', 'snapshot', 'ended']
	assert batch.events[1].data == p.screen && batch.code == 4000
	assert view.poll()!.events.len == 0
	program.close()
	program.release()
	assert p.stops == [true]
}

fn test_device_removes_oldest_whole_key_and_never_retries_an_ambiguous_send() ! {
	mut p := &RecoveryMachine{}
	p.access[principal_for(0)] = 'use'
	program := running_fixture(mut p)!
	defer { program.release() }
	feed := program.connect(0, 0, 80, 24)!
	s := program.watch(principal_for(0))!
	feed.detach()!
	assert s.input([]u8{len: 65534})!
	assert s.input('a'.bytes())!
	assert s.input('bc'.bytes())!
	assert program.state.pending == 3
	assert !s.input([]u8{len: 65537})!
	p.fail = 'write'
	if _ := program.connect(0, 0, 80, 24) {
		assert false
	} else {
		assert err.msg() == terminal_unavailable
	}
	p.fail = ''
	second := program.connect(0, 0, 80, 24)!
	assert p.writes == ['61', '6263']
	assert !s.resize(100, 75, 15)!
	assert s.resize(1, 75, 15)!
	assert p.resizes == [[75, 15]]
	if _ := second.output(9007199254740991, [u8(0)]) {
		assert false
	}
	assert program.next_offset() == 0
	second.output(0, 'hide'.bytes())!
	p.access[principal_for(0)] = 'none'
	assert s.poll()! == TerminalBatch{ code: 4403 }
}

fn test_replay_lost_socket_rollback_and_parser_failure() ! {
	mut p := &RecoveryMachine{}
	key := principal_for(0)
	p.access[key] = 'use'
	program := running_fixture(mut p)!
	f := program.connect(0, 2, 80, 24)!
	a := program.watch(key)!
	p.now--
	assert a.refresh(false)! == 4403
	b := program.watch(key)!
	p.expiry = 1100
	assert b.refresh(false)! == 0
	p.expiry = 6000
	p.now = 1100
	assert b.refresh(false)! == 4403
	c := program.watch(key)!
	assert f.output(0, '??'.bytes())! == 2
	assert p.writes.len == 0
	f.detach()!
	if _ := program.connect(0, 1, 80, 24) {
		assert false
	}
	g := program.connect(2, 2, 80, 24)!
	p.fail = 'apply'
	if _ := g.output(2, 'uncommitted'.bytes()) {
		assert false
	} else {
		assert err.msg() == terminal_unavailable
	}
	assert c.poll()! == TerminalBatch{ code: 1012 }
	assert p.stops == [false]
}

fn test_recovery_cost() ! {
	if os.getenv('HASHISH_TERMINAL_RECOVERY_BENCH') != '1' { return }
	packet := []u8{len: 1048576, init: u8(65)}
	println('trial,restore_ns,attach_ns,read_ns,replayed_bytes')
	for i in 0 .. 110 {
		mut p := &RecoveryMachine{}
		key := principal_for(0)
		p.access[key] = 'use'
		program := running_fixture(mut p)!
		sw := time.new_stopwatch()
		f := program.connect(1234, 1049810, 80, 24)!
		assert f.output(1234, packet)! == packet.len
		restored := sw.elapsed().nanoseconds()
		v := program.watch(key)!
		snapshot := v.poll()!
		attached := sw.elapsed().nanoseconds()
		history := v.history(0)!
		read := sw.elapsed().nanoseconds()
		assert history.skipped == 1234 && history.data == packet
		assert snapshot.events[0].data == packet && snapshot.events[1].drive == 1
		f.detach()!
		again := program.connect(history.next, history.next, 80, 24)!
		assert again.output(1234, packet)! == 0 && v.poll()!.events.len == 0
		program.release()
		println('${i - 9},${restored},${attached - restored},${read - attached},${packet.len}')
	}
}
