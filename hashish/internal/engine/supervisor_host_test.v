module engine

import hashish.internal.chord
import hashish.internal.nativeprocess
import json2
import os
import time

const host_room_id = '948727f0-d8f1-4dcd-85a7-64251d7824b1'

// This executable only tests the supervisor's end of a real child pipe.
// It performs no product or credential operations. The Linux OAuth suite
// separately exercises the real CLI in both processes.
fn testsuite_begin() {
	if os.args.len < 2 || os.args[1] != 'vroom' { return }
	if os.args.len != 5 || os.args[2] != 'worker'
		|| os.args[3] != host_room_id || os.args[4] != '--root=synthetic test root' {
		exit(8)
	}
	if os.getenv('HASHISH_ROOM_BINDING') != supervisor_binding(synthetic_host_source(), host_room_id) {
		exit(1)
	}
	send_worker_event({
		'kind': json2.Any('started')
	}) or { exit(2) }
	send_worker_event({
		'kind':   json2.Any('ready')
		'idle':   true
		'report': chord.crossed_report(chord.WorkerReport{}) or { exit(3) }
		'runs':   json2.Any(map[string]json2.Any{})
	}) or { exit(4) }
	timer := time.new_stopwatch()
	for timer.elapsed() < 15 * time.second {
		data, eof := nativeprocess.link_input() or { exit(5) }
		if data != '' { exit(6) }
		if eof { exit(0) }
	}
	exit(7)
}

fn synthetic_host_source() MapSource {
	return MapSource{
		root:    'synthetic test root'
		product: 'test'
		host:    Host{ actor: 'actor', user: 'user', approval: 'reviewed' }
	}
}

fn pump_until(mut room SupervisedRoom, expected chord.WorkerStatus, now i64) ! {
	timer := time.new_stopwatch()
	for room.route.view().status != expected {
		if timer.elapsed() >= 10 * time.second || room.process == none {
			return error('Room did not reach ${expected}')
		}
		room.pump(now)!
		time.sleep(5 * time.millisecond)
	}
}

fn test_supervised_process_discovery_idle_stop_and_replacement() ! {
	mut room := SupervisedRoom{ id: host_room_id, route: chord.worker_route(1000) }
	defer { room.dispose() }
	room.route.request('hold', 0)!
	room.launch(synthetic_host_source(), true, false, 0)!
	pump_until(mut room, .running, 1)!
	assert room.route.view().idle && room.route.view().generation == 1
	room.pump(2000)!
	assert room.route.view().status == .running
	room.route.request('release', 2000)!
	room.pump(2999)!
	assert room.route.view().status == .running
	room.pump(3000)!
	assert room.route.view().status == .stopping
	room.route.request('hold', 3001)!
	pump_until(mut room, .empty, 3002)!
	assert room.process == none && room.route.wants_worker()
	room.launch(synthetic_host_source(), true, false, 3003)!
	pump_until(mut room, .running, 3004)!
	assert room.route.view().generation == 2 && room.route.view().idle
	// External termination is a crash. Holders must explicitly retry.
	mut child := room.process or { return error('Missing supervised process') }
	child.kill()
	pump_until(mut room, .failed, 3005)!
	assert !room.route.wants_worker() && room.process == none
	room.route.request('retry', 3006)!
	assert room.route.wants_worker()
	if _ := room.route.begin(false, false, 3007) {
		assert false
	}
}
