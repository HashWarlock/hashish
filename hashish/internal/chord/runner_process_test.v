module chord

import json2
import time

struct RunnerExitCases {
	revision string
	cases    []RunnerExitCase
}

struct RunnerExitCase {
	phase     string
	loss      string
	stop      bool
	exit      string
	waiting   bool
	status    string
	deadline  i64
	requested int
	result    string
}

fn runner_process_cases() ![]RunnerExitCase {
	pin := json2.decode[RunnerExitCases]($embed_file('testdata/pi-runner-exits.json').to_string(),
		strict: true)!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && pin.cases.len == 101
	return pin.cases
}

fn check_runner_process_case(item RunnerExitCase) ! {
	mut r := worker_route(1000)
	r.request('hold', 0)!
	r.begin(true, false, 0)!
	if item.phase != 'waiting' { r.report(1, .started, false, 1)! }
	if item.phase == 'ready' { r.report(1, .ready, true, 2)! }
	assert r.waiting_for_lock() == item.waiting
	if item.loss != 'none' {
		r.link_ended(1, item.loss != 'peer', item.loss == 'cancelled', 100)!
		r.link_ended(1, item.loss == 'peer', false, 101)!
	}
	mut shutdown := false
	if item.stop && item.exit != 'late-stop' { shutdown = r.request('stop', 350)! == .shutdown }
	mut now := i64(350)
	if item.deadline > 0 {
		now = item.deadline
		assert r.tick(now - 1)! == .none
		assert r.tick(now)! == .kill
		assert r.tick(now + 1)! == .none
		now++
	}
	if item.exit == 'late-stop' { shutdown = r.request('stop', now)! == .shutdown }
	assert int(shutdown) == item.requested
	assert r.view().status.str() == item.status
	signal := item.deadline > 0 || item.exit == 'signal'
	r.process_exited(1, if item.exit == 'zero' { 0 } else { 1 }, signal, now)!
	assert r.awaiting_settlement() && !r.waiting_for_lock()
	assert !r.idle_due(now + 60000) && !r.wants_worker()
	assert !r.recover_due(now + 60000, false)!
	if _ := r.begin(true, false, now) { assert false }
	if _ := r.settled(2, now) { assert false }
	if _ := r.process_exited(1, 0, false, now) { assert false }
	r.link_ended(1, true, true, now + 1)!
	assert r.request('release', now + 2)! == .none
	assert r.request('hold', now + 3)! == .none
	assert r.request('stop', now + 4)! == .none
	assert r.tick(now + 70000)! == .none
	assert !r.wants_worker() && !r.idle_due(now + 70000)
	action := r.settled(1, now + 70000)!
	assert !r.awaiting_settlement()
	result := match action {
		.failed { 'crash' }
		.recover { 'lost' }
		.stopped { 'clean' }
		else { 'unexpected' }
	}
	assert result == item.result, item.str()
	assert !r.wants_worker(), 'An outstanding stop still applies after settlement'
	if _ := r.settled(1, now + 70000) { assert false }
	assert !r.recover_due(now + 70999, false)!
	assert r.recover_due(now + 71000, false)! == (result == 'crash')
	assert !r.wants_worker()
	r.request('retry', now + 71000)!
	if _ := r.begin(false, false, now + 71000) { assert false }
	r.begin(true, false, now + 71000)!
	if _ := r.link_ended(1, true, true, now + 71001) { assert false }
	assert r.waiting_for_lock() && r.view().generation == 2
}

fn test_runner_process_matches_pinned_exit_and_shutdown_decisions() ! {
	cases := runner_process_cases()!
	for item in cases { check_runner_process_case(item)! }
	println('Matched ' + cases.len.str() + ' pinned exits including ' +
		cases.filter(it.deadline > 0).len.str() + ' deadlines, ' +
		cases.filter(it.result == 'clean').len.str() + ' clean, ' +
		cases.filter(it.result == 'lost').len.str() + ' lost and ' +
		cases.filter(it.result == 'crash').len.str() + ' failed.')
}

fn test_runner_ready_deadline_is_independent_of_connection_and_plain_chord() ! {
	mut route := worker_route(1)
	route.request('hold', 10)!
	route.begin(true, false, 10)!
	assert route.tick(60008)! == .none
	route.report(1, .started, false, 60009)!
	assert !route.waiting_for_lock()
	assert route.tick(60009)! == .none
	route.report(1, .ready, false, 60010)!
	assert route.tick(60010)! == .none
	assert route.tick(1000000)! == .none
	if _ := route.link_ended(1, false, false, 1) { assert false }
	route.request('release', 1000000)!
	route.report(1, .idle, true, 1000000)!
	route.link_ended(1, false, false, 1000000)!
	assert !route.idle_due(1000001)
	assert route.tick(1000001)! == .none
	assert route.tick(1004999)! == .none
	assert route.tick(1005000)! == .kill
	assert route.reaped(1, 1, 1005001)! == .recover
	mut slot := WorkerSlot{}
	slot.advance(WorkerEvent{ kind: .start, incarnation: 1 })!
	slot.advance(WorkerEvent{ kind: .started, incarnation: 1, at_ms: 1 })!
	assert slot.advance(WorkerEvent{ kind: .tick, incarnation: 1, at_ms: 60001 })! == .none
}

fn test_runner_no_failure_can_be_hidden_by_a_stop_or_a_zero_exit() ! {
	for code in [0, 1, 137] {
		mut route := worker_route(1000)
		route.request('hold', 0)!
		route.begin(true, false, 0)!
		route.report(1, .started, false, 1)!
		route.report(1, .ready, false, 2)!
		assert route.report(1, .fatal, false, 3)! == .kill
		route.request('stop', 4)!
		assert route.reaped(1, code, 5)! == .failed
	}
}

fn test_runner_kill_request_does_not_prove_the_worker_died_by_signal() ! {
	mut route := worker_route(1000)
	route.request('hold', 0)!
	route.begin(true, false, 0)!
	route.report(1, .started, false, 1)!
	route.report(1, .ready, false, 2)!
	assert route.request('stop', 3)! == .shutdown
	assert route.tick(5003)! == .kill
	assert route.reaped(1, 137, 5004)! == .failed
}

fn test_runner_process_timings() ! {
	cases := runner_process_cases()!
	mut samples := []i64{}
	for run in 0 .. 31 {
		timer := time.new_stopwatch()
		for item in cases { check_runner_process_case(item)! }
		if run > 0 { samples << timer.elapsed().nanoseconds() }
	}
	println(json2.encode({'runner_exits_101_ns':samples}))
}
