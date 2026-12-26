module engine

import encoding.base64
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, parse_json }
import json2
import os
import time

const follow_id = 'e95485ae-22ff-4505-a704-2ff324d63dad'
const follow_hello = '["h",5,"00000000-0000-7000-8000-000000000001",1]'

fn follow_source(root string) MapSource {
	return MapSource{
		root:    root
		product: 'dispatch'
		host:    Host{user: 'reader', actor: 'mapper', approval: 'approved'}
	}
}

fn follow_fixture(since int, count int) json2.Any {
	mut entries := []json2.Any{}
	for i in 0 .. count {
		entries << json2.Any({
			'revision': json2.Any(since + i + 1)
			'message':  'private entry'
		})
	}
	return json2.Any({
		'id':       json2.Any(follow_id)
		'product':  'dispatch'
		'since':    since
		'revision': since + count
		'entries':  entries
	})
}

fn read_follow_request(mut input LinkInput) ![]json2.Any {
	clock := time.new_stopwatch()
	for clock.elapsed() < 10 * time.second {
		data, eof := input.next()!
		if eof { exit(0) }
		if data.len != 0 { return chord.decode_text(data)!.tuple }
	}
	return error('No follow request')
}

// A real process and pipes, with a synthetic peer in place of the signed-in
// CLI. Only the cursor in the next hold tells this peer where to resume.
fn serve_follow_fixture() ! {
	root := os.args[5].all_after_first('--root=')
	if os.args[2..5] != ['link', follow_id, 'text']
		|| os.getenv('HASHISH_ROOM_BINDING') != supervisor_binding(follow_source(root), follow_id) {
		exit(2)
	}
	mut input := LinkInput{}
	mut out := os.stdout()
	out.writeln(base64.encode(follow_hello.bytes()))!
	out.flush()
	if read_follow_request(mut input)![0].str() != 'h' { exit(3) }
	since := watch_cursor(read_follow_request(mut input)!)!
	if root == 'denied' {
		eprintln('private diagnostic')
		exit(1)
	}
	if root == 'drop' { exit(0) }
	count := if since == 3 { 1 } else { 0 }
	first := watch_frame(1, true, follow_fixture(since, count), false)!
	out.writeln(base64.encode(chord.encode_text(first)!))!
	out.flush()
	if read_follow_request(mut input)![0].str() != 'a' { exit(4) }
	if since == 3 {
		// Lose a link in the middle of the next frame.
		out.write_string('WyJzIiw')!
		out.flush()
		return
	}
	if since == 4 {
		frame := watch_frame(1, false, follow_fixture(4, 1), false)!
		out.writeln(base64.encode(chord.encode_text(frame)!))!
		out.flush()
		if read_follow_request(mut input)![0].str() != 'a' { exit(5) }
	}
	// A stopped or offline client closes its input pipe.
	read_follow_request(mut input)!
	exit(6)
}

fn testsuite_begin() {
	$if !windows { os.signal_ignore(.pipe) }
	if os.args.len != 6 || os.args[1] != 'vroom' { return }
	serve_follow_fixture() or { exit(7) }
	exit(0)
}

struct FollowLog {
mut:
	lines []string
}

fn follow_test_host(root string, mut log FollowLog) FollowHost {
	return FollowHost{
		source: follow_source(root)
		room:   follow_id
		cursor: 3
		emit:   fn [mut log] (line string) int {
			log.lines << line
			return line.len
		}
	}
}

fn follow_wait(mut host FollowHost, now i64, state chord.ConnectionState, cursor int) ! {
	clock := time.new_stopwatch()
	for host.loop.status() != state || host.cursor != cursor || (state == .connected && host.initial) {
		if clock.elapsed() > 10 * time.second { return error('Follow fixture timeout') }
		host.pump(now)!
		time.sleep(5 * time.millisecond)
	}
}

fn test_live_follow_reconnect_and_offline_wake_keep_only_written_pages() ! {
	mut log := &FollowLog{}
	mut host := follow_test_host('test follow', mut log)
	defer { host.detach() }
	host.event(.start, 0, 0)!
	first := host.active
	follow_wait(mut host, 1, .waiting, 4)!
	assert host.child == none && host.active == 0 && host.lines.pending.len == 0
	assert host.due == 251 && host.failures == 1
	previous_timer := host.timer
	host.pump(250)!
	assert host.child == none && host.timer == previous_timer
	host.pump(251)!
	second := host.active
	assert second != first && second != 0
	// No decoding, pending buffer mutation, cursor change or teardown by a stale peer.
	host.receive(first, 'garbage\n', 251)!
	host.receive(first, 'garbage', 251)!
	host.event(.closed, first, 251)!
	host.event(.timer, previous_timer, 251)!
	assert host.active == second && host.lines.pending.len == 0
	follow_wait(mut host, 252, .connected, 5)!
	assert host.failures == 0 && host.timer == 0
	host.control('offline', 300)!
	assert host.child == none && host.offline && host.due == 5300
	assert host.failures == 0
	host.pump(6000)!
	assert host.child == none
	host.control('wake', 6001)!
	assert !host.offline && host.active != second && host.active != 0
	follow_wait(mut host, 6002, .connected, 5)!
	host.control('stop', 6010)!
	host.event(.wake, 0, 6011)!
	assert host.loop.stopped() && host.child == none && host.timer == 0
	assert log.lines.len == 2
	for i, line in log.lines {
		assert line.ends_with('\n') && !line.contains('private') && !line.contains('dispatch')
		summary := parse_json(line)!.as_map()
		assert summary.len == 4 && summary['id']!.str() == follow_id
		assert summary['since']!.int() == 3 + i && summary['revision']!.int() == 4 + i
		assert summary['count']!.int() == 1
	}
}

fn test_follow_denial_and_exhaustion_stop_replacement() ! {
	for root in ['denied', 'drop'] {
		mut log := &FollowLog{}
		mut host := follow_test_host(root, mut log)
		defer { host.detach() }
		host.event(.start, 0, 0)!
		mut now := i64(1)
		clock := time.new_stopwatch()
		mut refused := false
		for clock.elapsed() < 15 * time.second {
			host.pump(now) or {
				assert err.msg() == 'Vroom retry denied'
				refused = true
				break
			}
			if host.loop.status() == .waiting { now = host.due }
			time.sleep(5 * time.millisecond)
		}
		assert refused && host.loop.stopped() && host.child == none && host.timer == 0
		assert host.failures == if root == 'drop' { 5 } else { 0 }
		assert host.cursor == 3 && log.lines.len == 0
	}
}

fn test_follow_rejects_partial_output_cross_room_changes_and_invalid_deltas() ! {
	mut host := FollowHost{
		source:  follow_source('test')
		room:    follow_id
		active:  1
		cursor:  3
		initial: true
		emit:    fn (line string) int { return line.len - 1 }
	}
	good := watch_frame(1, true, follow_fixture(3, 1), false)!
	host.deliver(2, good)!
	if _ := host.deliver(1, good) {
		assert false
	} else {
		assert err.msg() == 'Vroom summary output failed'
	}
	assert host.cursor == 3 && host.initial && !host.delivered
	mut log := &FollowLog{}
	mut reader := follow_test_host('test', mut log)
	reader.active = 7
	reader.initial = true
	valid := chord.encode_text(good)!.bytestr()
	for bad in [valid.replace(follow_id, 'other'), valid.replace('dispatch', 'other'),
		valid.replace('"revision":4', '"revision":3'), valid.replace('"since":3', '"since":2'),
		valid.replace('[1,[]', '[2,[]'), valid.replace('[1,[]', '[1,[0]'),
		valid.replace('[[0,[0,', '[[1,[0,')] {
		frame := chord.decode_text(bad.bytes())!
		if _ := reader.deliver(7, frame) { assert false, bad }
	}
	assert reader.cursor == 3 && log.lines.len == 0
	reader.deliver(7, good)!
	delta := chord.encode_text(watch_frame(1, false, follow_fixture(4, 1), false)!)!.bytestr()
	for bad in [delta.replace('"r"', '"d"'), delta.replace('["r",', '["r",0,'),
		delta.replace('"revision":5', '"revision":7'), valid] {
		frame := chord.decode_text(bad.bytes())!
		if _ := reader.deliver(7, frame) { assert false }
	}
	assert reader.cursor == 4 && log.lines.len == 1
}

fn test_follow_framing_and_cursor_boundaries() ! {
	mut lines := FollowLines{}
	assert lines.receive('Y')!.len == 0
	assert lines.receive('Q==\r\nYg==\n')! == ['a'.bytes(), 'b'.bytes()]
	for bad in ['\n', 'Zg\n', '!!!!\n', 'YQ===\n', 'YQ==\r\r\n'] {
		mut fresh := FollowLines{}
		if _ := fresh.receive(bad) { assert false, bad }
	}
	assert contracts.follow_buffer(5_592_408, 1)
	assert !contracts.follow_buffer(5_592_409, 1)
	assert !contracts.follow_buffer(2147483647, 2147483647)
	assert contracts.follow_offer(2147483646, 2147483647, 2147483647, false, true) == 1
	assert contracts.follow_offer(4, 4, 4, true, true) == 0
	assert contracts.follow_offer(4, 4, 4, true, false) == 1
	assert contracts.follow_offer(4, 4, 4, false, true) == -1
	for revision in ['-1', '1.2', '1e3', '2147483648', '00000000000'] {
		if _ := follow_room('.', '', ['follow', follow_id, revision, 'once']) { assert false }
	}
}

// Isolate the cost of restoring a new binding. The process tests above
// measure correctness at the pipe boundary. Here the inputs are prebuilt
// and the sink is an in-memory log, so scheduler and login time are excluded.
fn test_follow_snapshot_timing() ! {
	if os.getenv('HASHISH_FOLLOW_BENCH') != '1' { return }
	mut results := []json2.Any{}
	for count in [0, 1, 16] {
		mut page := follow_fixture(3, count).as_map().clone()
		mut entries := []json2.Any{}
		for i in 0 .. count {
			entries << json2.Any({'revision': json2.Any(4 + i), 'message': 'a'.repeat(4096)})
		}
		page['entries'] = entries
		frame := chord.encode_text(watch_frame(1, true, page, false)!)!
		line := base64.encode(frame) + '\n'
		mut samples := []i64{}
		for sample in 0 .. 110 {
			mut log := &FollowLog{}
			mut host := follow_test_host('test', mut log)
			host.active = 1
			host.initial = true
			timer := time.new_stopwatch()
			for start := 0; start < line.len; start += 4096 {
				for data in host.lines.receive(line[start..int_min(start + 4096, line.len)])! {
					host.deliver(1, chord.decode_text(data)!)!
				}
			}
			duration := timer.elapsed().nanoseconds()
			assert host.cursor == 3 + count && log.lines.len == 1
			assert parse_json(log.lines[0])!.as_map()['count']!.int() == count
			if sample >= 10 { samples << duration }
		}
		mut sorted := samples.clone()
		sorted.sort()
		results << json2.Any({
			'entries': json2.Any(count)
			'wireBytes': line.len
			'p50Ns': sorted[49]
			'p95Ns': sorted[94]
			'p99Ns': sorted[98]
			'ns': samples.map(json2.Any(it))
		})
	}
	println(encode(json2.Any({'warmup': json2.Any(10), 'samples': 100, 'rows': results})))
}
