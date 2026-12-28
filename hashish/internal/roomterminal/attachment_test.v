module roomterminal

import crypto.sha256
import hashish.internal.chord
import json2
import os
import time

struct StreamKeys {
	key       string
	app       bool
	encodings []string
}

struct StreamEdit {
	event   TerminalEvent
	data    string
	units   int
	handled bool
}

struct StreamDelivery {
	kind string
	cols int
	rows int
	size int
}

struct StreamPump {
	packets []StreamDelivery
	costs   []int
	applied []string
	frames  []int
	digest  string
}

struct WindowAction {
	kind      string
	n         int
	delivered int
}

struct ViewerTrace {
	access  string
	inputs  int
	actions []WindowAction
}

struct StreamFixture {
	revision     string
	combinations int
	keys         []StreamKeys
	events       []StreamEdit
	pump         StreamPump
	windows      []ViewerTrace
}

fn stream_fixture() !StreamFixture {
	raw := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/stream.json').to_string()
	f := json2.decode[StreamFixture](raw, strict: true)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return f
}

struct StreamRecorder {
mut:
	now       i64 = 1000
	mono      i64
	cost      i64
	expires   i64  = 5000
	read      bool = true
	use       bool = true
	probes    int
	expire_at int
	inputs    []string
	applied   []string
	bytes     []u8
	acks      []int
	draws     int
	cleared   int
	fail      string
	quiet     bool
}

fn stream_target() TerminalTarget {
	return TerminalTarget{
		principal: 'sha256:' + 'c'.repeat(64)
		product:   'billing'
		room:      '3b385249-9a25-411b-bd4d-2bfa341756bc'
		terminal:  '5711508b-ea4b-4cee-a639-36ac79701307'
	}
}

fn stream_host(mut p StreamRecorder) TerminalHost {
	return TerminalHost{
		target:      stream_target()
		authorize:   fn [mut p] (t TerminalTarget) TerminalGrant {
			assert t == stream_target()
			p.probes++
			if p.probes == p.expire_at { p.read = false }
			return TerminalGrant{ read: p.read, use: p.use, expires: p.expires }
		}
		apply:       fn [mut p] (step TerminalStep) ! {
			if p.fail == 'apply' { return error('private parser message') }
			p.mono += p.cost
			if p.quiet { return }
			p.applied << '${step.kind}/${step.columns}/${step.rows}/${step.bytes.len}'
			p.bytes << step.bytes
			if p.fail == 'revoke' { p.read = false }
		}
		draw:        fn [mut p] () ! {
			if p.fail == 'draw' { return error('private screen') }
			p.draws++
		}
		acknowledge: fn [mut p] (n int) ! {
			p.acks << n
			if p.fail == 'ack' { return error('private acknowledgement') }
		}
		send:        fn [mut p] (data []u8) ! {
			if p.fail == 'send' { return error('private field') }
			p.inputs << data.hex()
		}
		clear:       fn [mut p] () { p.cleared++ }
	}
}

fn connect_stream(mut p StreamRecorder, host TerminalHost) !TerminalAttachment {
	return attach_with_clocks(host, fn [mut p] () i64 { return p.now },
		fn [mut p] () i64 { return p.mono })!
}

fn test_byte_for_byte_keyboard_and_phone_edits_on_chord_link() ! {
	f := stream_fixture()!
	assert f.combinations == 1368 && f.events.len == 63
	mut p := &StreamRecorder{}
	mut client, mut program := chord.memory_link_pair()
	program.on_message(fn [mut p] (data []u8) { p.inputs << data.hex() })
	defer { program.close() }
	host := TerminalHost{
		...stream_host(mut p)
		send: fn [mut client] (data []u8) ! { client.send(data) }
	}
	s := connect_stream(mut p, host)!
	defer { s.close() }
	s.snapshot(80, 24, [])!
	assert s.frame(true)!.restored
	for row in f.keys {
		assert row.encodings.len == 8
		for flags, expected in row.encodings {
			result := s.input(
				kind:        'key'
				key:         row.key
				application: row.app
				ctrl:        (flags & 4) != 0
				shift:       (flags & 1) != 0
				alt:         (flags & 2) != 0
			)!
			assert result.sent * 2 == expected.len, '${row.key} ${flags}'
			assert client.pump(2) == 1
			assert p.inputs.last() == expected, '${row.key} ${flags}'
		}
	}
	assert p.inputs.len == f.combinations
	for i, edit in f.events {
		result := s.input(edit.event)!
		assert result.handled == edit.handled, 'event ${i}'
		assert result.sent * 2 == edit.data.len, 'event ${i}'
		assert client.pump(2) == int(edit.data.len > 0)
		if edit.data.len > 0 {
			assert p.inputs.last() == edit.data, 'event ${i}'
		}
		mut units := 0
		for ch in s.state.keyboard.typed.runes() { units += if ch > 0xffff { 2 } else { 1 } }
		assert units == edit.units, 'event ${i}'
	}
}

fn stream_sum(values []int) int {
	mut total := 0
	for v in values { total += v }
	return total
}

fn test_snapshot_flood_preserves_parse_frames_and_resize_order() ! {
	trace := stream_fixture()!.pump
	assert trace.packets.len == 7 && trace.frames.len == 7
	mut p := &StreamRecorder{}
	s := connect_stream(mut p, stream_host(mut p))!
	defer { s.close() }
	for i, packet in trace.packets {
		mut data := []u8{len: packet.size, init: u8(i + index * 29)}
		match packet.kind {
			'snapshot' { s.snapshot(packet.cols, packet.rows, data)! }
			'size' { s.resize(packet.cols, packet.rows)! }
			'bytes' { s.output(data)! }
			else {
				assert false
			}
		}
		for j in 0 .. data.len { data[j] = 0 }
	}
	assert s.frame(false)!.steps == 0
	assert p.draws == 0 && p.acks.len == 0 && p.applied.len == 0
	mut total := 0
	for i, ms in trace.costs {
		p.cost = i64(ms) * 1000000
		step := s.frame(true)!
		assert step.parsed == trace.frames[i]
		total += step.parsed
		assert step.pending == 458796 - total
		assert stream_sum(p.acks) + step.due == total
		assert step.drawn == (i >= 2)
	}
	assert p.applied == trace.applied
	assert total == 458796 && sha256.hexhash(p.bytes.bytestr()) == trace.digest
	assert p.draws == 5
	p.mono += 50000000
	assert s.frame(true)!.due == 0
	assert stream_sum(p.acks) == total
	assert s.frame(true)!.steps == 0 && p.draws == 5
}

fn test_viewer_window_and_read_only_input_match_pi() ! {
	viewers := stream_fixture()!.windows
	assert viewers.len == 2
	for viewer in viewers {
		mut p := &StreamRecorder{ use: viewer.access == 'use' }
		s := connect_stream(mut p, stream_host(mut p))!
		s.snapshot(80, 24, [])!
		s.frame(true)!
		s.input(kind: 'input', value: 'A')!
		assert p.inputs.len == viewer.inputs
		s.close()
		mut w := TerminalWindow{}
		w.snapshot(300000)!
		assert !w.behind()
		for act in viewer.actions {
			mut delivered := -1
			if act.kind == 'output' {
				if w.output(act.n)! { delivered = act.n }
			} else if w.acknowledge(act.n)! {
				w.snapshot(111)!
				delivered = 111
			}
			assert delivered == act.delivered
		}
		assert w.outstanding() == 0
	}
}

fn test_partial_screen_replaced_and_debt_does_not_cross_sockets() ! {
	mut p := &StreamRecorder{ cost: 8000000 }
	s := connect_stream(mut p, stream_host(mut p))!
	s.snapshot(80, 24, []u8{len: 65543, init: 42})!
	s.output('stale'.bytes())!
	assert !s.frame(true)!.restored
	screen := s.frame(true)!
	assert screen.pending == 12 && !screen.drawn
	assert p.acks == [65536]
	assert s.input(kind: 'input', value: 'hidden')!.clear
	assert p.inputs.len == 0
	s.snapshot(90, 25, 'new'.bytes())!
	p.cost = 0
	f := s.frame(true)!
	assert f.restored && f.drawn && f.due == 15 && !f.queued
	assert p.draws == 1
	assert p.applied == ['reset/80/24/0', 'bytes/0/0/65536', 'reset/90/25/0', 'bytes/0/0/3',
		'restored/0/0/0']
	assert s.input(kind: 'input', value: 'a')!.sent == 1
	assert p.inputs == ['61']
	p.mono += 49999999
	assert s.frame(false)!.due == 15
	p.mono++
	assert s.frame(false)!.due == 0
	assert p.acks == [65536, 15]
	s.output('unparsed'.bytes())!
	s.close()
	s.close()
	assert p.cleared == 1
	if _ := s.frame(true) {
		assert false
	}
	r := connect_stream(mut p, stream_host(mut p))!
	defer { r.close() }
	r.snapshot(80, 24, 'Z'.bytes())!
	assert r.frame(true)!.due == 1
	p.mono += 50000000
	assert r.frame(true)!.due == 0
	assert p.acks == [65536, 15, 1]
}

fn test_grant_loss_and_effect_failure_retire_once_without_revealing_errors() ! {
	for reason in ['read', 'role', 'expiry', 'clock', 'mono', 'authorize', 'revoke', 'send', 'ack',
		'draw', 'apply'] {
		mut p := &StreamRecorder{ mono: 15 }
		s := connect_stream(mut p, stream_host(mut p))!
		s.snapshot(80, 24, [])!
		assert s.frame(true)!.restored
		s.output([]u8{len: 65536})!
		match reason {
			'read' { p.read = false }
			'role' { p.use = false }
			'expiry' {
				p.expires = 1100
				s.frame(false)!
				p.expires = 8000
				p.now = 1100
			}
			'clock' { p.now-- }
			'mono' { p.mono-- }
			'authorize' { p.expire_at = p.probes + 2 }
			else { p.fail = reason }
		}
		if reason in ['send', 'authorize'] {
			if _ := s.input(kind: 'input', value: 'sensitive') {
				assert false, reason
			} else {
				assert err.msg() == terminal_unavailable
			}
		} else {
			if _ := s.frame(true) {
				assert false, reason
			} else {
				assert err.msg() == terminal_unavailable
			}
		}
		assert s.closed() && p.cleared == 1
		s.close()
		assert p.inputs.len == 0 && p.draws == 1 && p.cleared == 1
		assert p.acks.len == int(reason in ['ack', 'draw'])
	}
	mut watch := &StreamRecorder{ use: false }
	observer := connect_stream(mut watch, stream_host(mut watch))!
	observer.snapshot(80, 24, [])!
	observer.frame(true)!
	watch.use = true
	if _ := observer.input(kind: 'key', key: 'Enter') {
		assert false
	}
	assert observer.closed() && watch.inputs.len == 0 && watch.cleared == 1
}

fn test_reentrant_close_cancels_publication() ! {
	mut p := &StreamRecorder{}
	handles := chan TerminalAttachment{cap: 1}
	host := TerminalHost{
		...stream_host(mut p)
		apply: fn [handles] (_ TerminalStep) ! {
			assert handles.len == 1
			s := <-handles
			if _ := s.frame(true) {
				assert false
			}
			s.close()
		}
	}
	s := connect_stream(mut p, host)!
	handles <- s
	s.snapshot(80, 24, 'private'.bytes())!
	if _ := s.frame(true) {
		assert false
	}
	assert handles.len == 0 && s.closed() && p.cleared == 1 && p.acks.len == 0 && p.draws == 0
}

fn test_attachment_rejects_invalid_scopes_and_excess_work() ! {
	mut p := &StreamRecorder{}
	host := stream_host(mut p)
	if _ := connect_stream(mut p, TerminalHost{ ...host, target: TerminalTarget{ ...host.target, terminal: 'invalid' } }) {
		assert false
	}
	assert p.probes == 0
	p.expires = p.now
	if _ := connect_stream(mut p, host) {
		assert false
	}
	p.expires = 2000
	for kind in ['size', 'order', 'large', 'utf8', 'control', 'long', 'paste', 'queue'] {
		s := connect_stream(mut p, host)!
		match kind {
			'size' { s.snapshot(0, 25, []) or {
				assert s.closed()
				continue
			} }
			'order' { s.output([]) or {
				assert s.closed()
				continue
			} }
			'large' { s.snapshot(80, 24, []u8{len: 8388609}) or {
				assert s.closed()
				continue
			} }
			'queue' {
				s.snapshot(80, 24, [])!
				for _ in 0 .. 65533 { s.resize(80, 24)! }
				s.resize(80, 24) or {
					assert s.closed()
					continue
				}
			}
			else {
				s.snapshot(80, 24, [])!
				s.frame(true)!
				text := match kind {
					'utf8' { [u8(0xff)].bytestr() }
					'control' { '\x1b[31m' }
					'paste' { 'p'.repeat(65525) }
					else { 'a'.repeat(65537) }
				}
				event := TerminalEvent{ kind: if kind == 'paste' { 'paste' } else { 'input' }, value: text, bracketed: true }
				if _ := s.input(event) {
					assert false
				}
				assert s.closed()
				continue
			}
		}
		assert false, kind
	}
	assert p.cleared == 8 && p.inputs.len == 0 && p.acks.len == 0
	s := connect_stream(mut p, host)!
	defer { s.close() }
	s.snapshot(80, 24, [])!
	for _ in 0 .. 1022 { s.resize(81, 24)! }
	batch := s.frame(true)!
	assert batch.queued && batch.steps == 1024
	assert s.frame(true)!.steps == 1
}

fn test_independent_viewers_do_not_bank_credit() ! {
	mut a, mut b := TerminalWindow{}, TerminalWindow{}
	if _ := a.output(1) {
		assert false
	}
	a.snapshot(0)!
	b.snapshot(1)!
	assert a.output(262144)!
	assert !a.behind() && a.output(1)!
	assert a.behind() && !a.output(1)!
	if _ := a.acknowledge(-1) {
		assert false
	}
	if _ := a.acknowledge(9007199254740992) {
		assert false
	}
	assert a.outstanding() == 262145
	assert !b.acknowledge(9007199254740991)!
	assert b.output(1)! && b.outstanding() == 1
	assert !a.acknowledge(196608)!
	assert a.acknowledge(1)!
	assert !a.acknowledge(0)! && !a.output(1)!
	a.snapshot(33)!
	assert a.outstanding() == 65569 && !a.behind()
	assert !a.acknowledge(65536)! && a.outstanding() == 33
}

fn test_terminal_stream_benchmark() ! {
	if os.getenv('HASHISH_TERMINAL_STREAM_BENCH') != '1' { return }
	packet := []u8{len: 65536, init: u8(index)}
	snapshot := packet.repeat(4)
	println('trial,elapsed_ns,frames,checks,bytes')
	for i in 0 .. 110 {
		mut p := &StreamRecorder{ quiet: true, expires: time.now().unix_milli() + 60000 }
		s := attach_terminal(stream_host(mut p))!
		sw := time.new_stopwatch()
		s.snapshot(80, 24, snapshot)!
		for j in 0 .. 12 {
			if j % 4 == 0 { s.resize(90 + j, 28)! }
			s.output(packet)!
		}
		mut frames, mut parsed := 0, 0
		for {
			f := s.frame(true)!
			frames++
			parsed += f.parsed
			if !f.queued { break }
		}
		ns := sw.elapsed().nanoseconds()
		assert parsed == 1048576 && stream_sum(p.acks) == parsed && p.draws > 0
		s.close()
		println('${i - 9},${ns},${frames},${p.probes},${parsed}')
	}
}
