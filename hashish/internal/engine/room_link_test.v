module engine

import encoding.base64
import json2
import hashish.internal.telemetry
import hashish.internal.chord
import os
import time
import hashish.internal.model { encode, parse_json }

const room_link_hold = '["H",7,"hashish.vroom.watch",1,"8bb526bc07a20964",[0,{"since":4}],["hashish",{}]]'

fn room_link_fixture() !RoomLink {
	return RoomLink{
		channel:   chord.link_channel(chord.LinkChannelOptions{
			codec:       .text
			incarnation: '00000000-0000-7000-8000-000000000001'
		}, 0)!
		next_poll: 1000
	}
}

// These are valid Chord envelopes. The Vroom binding has a smaller contract
// and the peer may only select a local cursor.
fn test_room_link_rejects_binding_overrides_before_mutating() ! {
	mut link := room_link_fixture()!
	for source in [
		room_link_hold.replace('hashish.vroom.watch', 'hashish.vroom.write'),
		room_link_hold.replace(',1,"8b', ',2,"8b'),
		room_link_hold.replace('8bb526bc07a20964', '8bb526bc07a20965'),
		room_link_hold.replace('["hashish",{}]', '["other",{}]'),
		room_link_hold.replace('["hashish",{}]', '["hashish",null]'),
		room_link_hold.replace('["hashish",{}]', '["hashish",{"product":"other"}]'),
		room_link_hold.replace('[0,{"since":4}]', '[1,"AA=="]'),
		room_link_hold.replace('{"since":4}', 'null'),
		room_link_hold.replace('{"since":4}', '{}'),
		room_link_hold.replace('"since":4', '"id":"other"'),
		room_link_hold.replace('"since":4', '"since":4,"id":"other"'),
		room_link_hold.replace('"since":4', '"since":4,"product":"other"'),
		room_link_hold.replace('"since":4', '"since":4,"limit":99'),
		room_link_hold.replace(':4}', ':-1}'),
		room_link_hold.replace(':4}', ':2147483648}'),
		room_link_hold.replace(':4}', ':9007199254740991}'),
		room_link_hold.replace(':4}', ':0.5}'),
		room_link_hold.replace(':4}', ':"4"}'),
		room_link_hold.replace(':4}', ':true}'),
		room_link_hold.replace(':4}', ':null}'),
		room_link_hold[..room_link_hold.len - 1] + ',{"kind":"private-actor"}]',
	] {
		frame := chord.decode_text(source.bytes())!
		if _ := watch_cursor(frame.tuple) {
			assert false, 'Unexpectedly accepted a binding override'
		}
		if _ := link.accept(frame) {
			assert false, 'Unexpectedly opened an invalid binding'
		} else {
			assert !err.msg().contains('private-actor')
		}
		assert !link.bound && !link.initial && !link.outstanding
		assert link.hold == 0 && link.cursor == 0 && link.next_poll == 1000
	}
}

fn test_room_link_accepts_cursor_and_hold_boundaries_through_both_codecs() ! {
	for token in ['0', '9007199254740991'] {
		for cursor in [0, 1, 2147483647] {
			source := room_link_hold.replace('"H",7', '"H",' + token).replace(':4}', ':' + cursor.str() + '}')
			frame := chord.decode_text(source.bytes())!
			for binding in [frame, chord.decode_binary(chord.encode_binary(frame)!)!] {
				mut link := room_link_fixture()!
				assert watch_cursor(binding.tuple)! == cursor
				assert !link.accept(binding)!
				assert link.hold == token.i64() && link.cursor == cursor
				assert link.bound && link.initial && !link.outstanding && link.next_poll == 0
				release := chord.decode_text(('["R",' + token + ']').bytes())!
				assert link.accept(release)!
			}
		}
	}
}

fn test_room_link_single_outstanding_ack_and_matching_release() ! {
	mut link := room_link_fixture()!
	binding := chord.decode_text(room_link_hold.bytes())!
	ack := chord.decode_text('["a"]'.bytes())!
	release := chord.decode_text('["R",7]'.bytes())!
	assert link.poll(1000)!.len == 0
	for illegal in [ack, release, chord.decode_text(('["@",1,' + room_link_hold + ']').bytes())!] {
		if _ := link.accept(illegal) {
			assert false
		}
	}
	assert !link.accept(binding)!
	if _ := link.accept(ack) {
		assert false, 'No page to acknowledge'
	}
	// Simulate the offer made by poll, leaving the acknowledged cursor intact.
	link.initial = false
	link.outstanding = true
	link.offered = 20
	link.next_poll = 500
	assert link.poll(1000)!.len == 0
	for invalid in [
		room_link_hold,
		'["R",8]',
		'["a",1]',
		'["@",1,["a"]]',
		'["c",0,7,0]',
		'["r",0,[0,null],[1]]' + '\nx',
		'["s",[]]',
	] {
		frame := chord.decode_text(invalid.bytes())!
		if _ := link.accept(frame) {
			assert false, 'Unexpected command while awaiting ack'
		}
		assert link.cursor == 4 && link.offered == 20 && link.hold == 7
		assert link.outstanding && link.next_poll == 500
	}
	assert !link.accept(ack)!
	assert link.cursor == 20 && !link.outstanding && !link.initial && link.next_poll == 0
	if _ := link.accept(ack) {
		assert false, 'Repeated ack'
	}
	link.offered = 21
	link.outstanding = true
	assert link.accept(release)!
	assert link.cursor == 20
}

fn test_room_link_snapshot_and_root_replacement_are_chord_frames() ! {
	before := '{"id":"x","product":"dispatch","since":4,"entries":[{"revision":5}],"revision":5}'
	after := '{"id":"x","product":"dispatch","since":5,"entries":[{"revision":6}],"revision":6}'
	snapshot := watch_frame(7, true, parse_json(before)!, false)!
	update := watch_frame(7, false, parse_json(after)!, false)!
	assert chord.encode_text(snapshot)!.bytestr() == '["b",[[7,[],[[0,[0,' + before + ']]]]]]'
	assert chord.encode_text(update)!.bytestr() == '["s",[[7,[[0,[0,[["r",' + after + ']]]]]]]]'
	for frame in [snapshot, update] {
		assert frame.segments.len == 0
		decoded := chord.decode_binary(chord.encode_binary(frame)!)!
		assert chord.encode_text(decoded)! == chord.encode_text(frame)!
	}
	record := update.tuple[1].as_array()[0].as_array()
	member := record[1].as_array()[0].as_array()
	ops := member[1].as_array()[1].as_array()
	assert encode(chord.apply_delta(parse_json(before)!, ops)!) == after
}

fn test_room_link_checks_exact_cursor_and_contiguous_entries_before_offering() ! {
	mut link := room_link_fixture()!
	link.accept(chord.decode_text(room_link_hold.bytes())!)!
	// The fixture has no backing product or room. Exercise the adapter
	// directly, without invoking an authorized reader for malformed pages.
	page := '{"id":"","product":"","since":4,"entries":[{"revision":5},{"revision":6}]}'
	assert link.page_end(parse_json(page)!.as_map())! == 6
	for invalid in [
		page.replace('"id":""', '"id":"other"'),
		page.replace('"product":""', '"product":"other"'),
		page.replace('"since":4', '"since":4294967300'),
		page.replace('"since":4', '"since":"4"'),
		page.replace('"since":4', '"since":4.5'),
		page.replace('"revision":5', '"revision":6'),
		page.replace('"revision":6', '"revision":5'),
		page.replace('"revision":6', '"revision":7'),
		page.replace('"revision":6', '"revision":4294967302'),
		page.replace('"revision":6', '"revision":6.5'),
		page.replace('{"revision":6}', 'null'),
	] {
		if _ := link.page_end(parse_json(invalid)!.as_map()) { assert false, invalid }
	}
	assert link.initial && link.cursor == 4 && !link.outstanding
	if _ := link.poll(max_i64) { assert false }
	assert link.next_poll == 0
	empty := '{"id":"","product":"","since":4,"entries":[]}'
	assert link.page_end(parse_json(empty)!.as_map())! == 4
	link.initial = false
	assert link.page_end(parse_json(empty)!.as_map())! == 0
	link.cursor = 2147483646
	last := '{"id":"","product":"","since":2147483646,"entries":[{"revision":2147483647}]}'
	assert link.page_end(parse_json(last)!.as_map())! == 2147483647
	if _ := link.page_end(parse_json(last.replace(']}', ',{"revision":2147483648}]}'))!.as_map()) {
		assert false
	}
}

fn test_room_link_rejects_out_of_window_ack_and_releases_without_advancing() ! {
	mut link := room_link_fixture()!
	link.accept(chord.decode_text(room_link_hold.bytes())!)!
	link.outstanding = true
	link.initial = false
	ack := chord.decode_text('["a"]'.bytes())!
	for offered in [-1, 0, 3, 21, 2147483647] {
		link.offered = offered
		if _ := link.accept(ack) { assert false }
		assert link.cursor == 4 && link.outstanding
	}
	link.offered = 4
	assert !link.accept(ack)!
	assert !link.outstanding && link.cursor == 4
	link.offered = 20
	link.outstanding = true
	assert link.accept(chord.decode_text('["R",7]'.bytes())!)!
	assert link.cursor == 4
}

// The reader must yield control on partial input and return from a complete
// frame while the sender still holds stdin open, including on Windows.
fn testsuite_begin() {
	if os.args.len != 2 || os.args[1] != '--vroom-link-pipe' { return }
	mut input := LinkInput{}
	mut received := 0
	for {
		data, eof := input.next() or { exit(2) }
		if eof { exit(3) }
		if data.len == 0 { continue }
		if received == 0 && data.bytestr() != 'x'.repeat(6144) { exit(4) }
		if received == 1 {
			if data.bytestr() != '["R",1]' { exit(5) }
			exit(0)
		}
		received++
	}
}

fn test_vroom_link_reads_split_and_coalesced_lines_with_stdin_open() ! {
	mut child := os.new_process(os.executable())
	child.set_args(['--vroom-link-pipe'])
	child.set_redirect_stdio()
	child.run()
	defer { child.close() }
	assert child.pid > 0
	line := base64.encode_str('x'.repeat(6144))
	assert line.len == 8192
	child.stdin_write(line[..4095])
	child.stdin_write(line[4095..] + '\r\n' + base64.encode_str('["R",1]') + '\n')
	timer := time.new_stopwatch()
	for child.is_alive() {
		if timer.elapsed() > 15 * time.second {
			child.signal_kill()
			child.wait()
			return error('Vroom reader failed to release with stdin open')
		}
		time.sleep(5 * time.millisecond)
	}
	child.wait()
	assert child.code == 0
}

fn test_vroom_link_rejects_malformed_line_buffers() {
	for line in ['', 'A===', 'ZE==', 'YQ== ', 'A'.repeat(8196)] {
		mut input := LinkInput{ buffer: line + '\n' }
		if _, _ := input.next() {
			assert false, 'Accepted malformed base64 line'
		}
	}
}

fn test_room_link_control_queue_refuses_unbounded_or_invalid_input() {
	mut inbox := RoomInbox{}
	large := []u8{len: 6144, cap: 60000}
	for _ in 0 .. 32 { inbox.accept(large) }
	assert !inbox.rejected && inbox.messages.len == 32
	assert inbox.messages[0].cap == 6144
	inbox.accept([u8(1)])
	assert inbox.rejected && inbox.messages.len == 0
	inbox.accept([u8(2)])
	assert inbox.messages.len == 0
	for n in [0, 6145] {
		mut bad := RoomInbox{}
		bad.accept([]u8{len: n})
		assert bad.rejected && bad.messages.len == 0
	}
}

fn test_room_link_initial_backlog_never_bypasses_the_input_limit() ! {
	mut local, mut peer := chord.memory_link_pair()
	for _ in 0 .. 33 { peer.send('["p"]'.bytes()) }
	assert peer.pump(33) == 33
	mut room := room_link_fixture()!
	if _ := room.run(mut local, fn () ! { return error('Unexpected advance') }) {
		assert false
	} else {
		assert err.msg() == 'Vroom link unavailable'
	}
	assert local.is_closed() && peer.pump(2) == 1 && peer.is_closed()
}

fn test_revision_watch_replays_pi_single_member_binding_and_updates() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-remote.json').to_string()
	frames := parse_json(raw)!.as_map()['frames']!.as_array()
	assert frames.len == 9
	mut link := RoomLink{
		source: MapSource{product: 'billing'}
		room: '00000000-0000-7000-8000-000000000001'
	}
	ready := remote_hold(0)
	assert !link.accept(ready)!
	assert link.revisions && link.hold == 1 && link.initial
	for i, tuple in frames {
		actual := chord.decode_text(tuple.str().bytes())!
		page := follow_page(actual, link.initial)!
		assert link.page_end(page)! == i + 1
		encoded := chord.encode_text(watch_frame(1, link.initial, page, false)!)!
		assert chord.decode_text(encoded)!.tuple == actual.tuple
		link.initial = false
		link.offered = i + 1
		link.outstanding = true
		assert !link.accept(chord.decode_text('["a"]'.bytes())!)!
		assert link.cursor == i + 1 && !link.outstanding
	}
	assert link.accept(chord.decode_text('["R",1]'.bytes())!)!
}

fn test_revision_trace_carrier_is_bound_to_supervised_call() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomtelemetry/testdata/pi-telemetry-link.json').to_string()
	ref := parse_json(data)!.as_map()
	scope := ref['instance']!.str()
	trace := revision_trace(scope,1)!
	assert trace == ref['call']!.as_map()['id']!.str()
	assert trace == ref['method']!.as_map()['parentId']!.str()
	assert trace == ref['method']!.as_map()['traceId']!.str()
	assert 'method:' + trace.all_after(':') == ref['method']!.as_map()['id']!.str()
	fields := [json2.Any('c'), 1, 1, 0, json2.Any(json2.null), json2.Any(json2.null),
		telemetry.root_carrier(trace)]
	data_frame := chord.encode_text(chord.LinkFrame{tuple:fields})!
	assert data_frame.len < 381
	good := chord.decode_text(data_frame)!.tuple
	assert revision_parent(scope,good)! == trace
	assert revision_parent('',good[..4])! == ''
	if _ := revision_parent('',good) { assert false }
	if _ := revision_parent(ref['sample']!.str(),good) { assert false }
	for n in [0,1,2,3,5,6] {
		if _ := revision_parent(scope,good[..n]) { assert false }
	}
	for i in [1,4,5,6,7,8] {
		mut bad := good.clone()
		if i < 7 {
			bad[i] = json2.Any(2)
		} else if i == 7 {
			mut extra := good[6].as_map().clone()
			extra['who'] = 'admin'
			bad[6] = extra
		} else {
			bad << json2.Any(true)
		}
		if _ := revision_parent(scope,bad) { assert false }
	}
}
