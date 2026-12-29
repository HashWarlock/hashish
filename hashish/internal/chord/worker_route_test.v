module chord

import hashish.internal.contracts

fn route_start_denied(mut route WorkerRoute, authorized bool, closing bool, now i64) {
	before := route.view()
	route.begin(authorized, closing, now) or {
		assert route.view() == before
		return
	}
	assert false, 'Unexpected worker launch'
}

fn route_activate(mut route WorkerRoute, generation u64, now i64, idle bool) ! {
	assert route.wants_worker()
	route.begin(true, false, now)!
	assert route.view().generation == generation && route.view().status == .starting
	assert route.report(generation, .started, false, now)! == .none
	assert route.report(generation, .ready, idle, now)! == .none
	assert route.view().status == .running && route.view().idle == idle
	assert !route.wants_worker() && route.reserved()
}

fn test_worker_route_rechecks_before_idle_exit_without_claiming_or_extending_stop() ! {
	mut route := worker_route(1000)
	route.request('hold', 0)!
	route_activate(mut route, 1, 0, true)!
	assert !route.idle_due(3000)
	route.request('release', 3000)!
	assert !route.idle_due(3999)
	before := route.view()
	// The worker is in a five-second backoff. A turn discovered at
	// the idle boundary keeps it running until the next scan.
	for now in [4000, 5000, 6000, 7000] {
		assert route.idle_due(now)
		route.defer_idle(now)!
		assert route.view() == before
		assert !route.idle_due(now)
		assert route.tick(now)! == .none
	}
	route.report(1, .idle, false, 8000)!
	assert !route.idle_due(9000)
	route.report(1, .idle, true, 9000)!
	assert route.tick(9999)! == .none
	assert route.idle_due(10000)
	assert route.request('stop', 10000)! == .shutdown
	assert !route.idle_due(10001)
	if _ := route.defer_idle(10001) { assert false }
	assert route.tick(15000)! == .kill
}

fn test_worker_route_retains_held_failures_until_a_minute_after_release_and_reap() ! {
	for release in [1, 100000] {
		mut route := worker_route(1000)
		route.request('hold', 0)!
		route_activate(mut route, 1, 0, true)!
		if release == 1 { route.request('release', 1)! }
		route.reaped(1, 1, 10)!
		assert route.view().status == .failed
		if release > 1 {
			assert !route.abandoned(release)
			route.request('release', release)!
		}
		last := if release == 1 { 10 } else { release }
		assert !route.abandoned(last + 59999)
		assert route.abandoned(last + 60000)
		assert !route.forgettable(last + 60000)
		route.request('hold', last + 60000)!
		assert !route.abandoned(last + 120000) && !route.wants_worker()
	}
}

fn test_worker_route_capacity_hold_and_launch_gates() ! {
	// Eight reserved addresses and 64 retained addresses are distinct limits.
	assert contracts.worker_capacity(7, 63, false, false)
	assert !contracts.worker_capacity(7, 64, false, false)
	assert contracts.worker_capacity(7, 64, true, false)
	assert !contracts.worker_capacity(8, 64, true, false)
	assert contracts.worker_capacity(8, 64, true, true)
	assert !contracts.worker_capacity(8, 8, false, true)
	assert !contracts.worker_capacity(0, 1, true, true)
	assert !contracts.worker_capacity(9, 10, true, true)
	assert !contracts.worker_capacity(7, 6, true, true)
	assert !contracts.worker_capacity(1, 65, true, true)
	assert !contracts.worker_capacity(-1, 0, false, false)
	for count in -1 .. 258 {
		for change in -2 .. 3 {
			valid := count >= 0 && count <= 256 && change >= -1 && change <= 1
				&& count + change >= 0 && count + change <= 256
			expected := if valid { count + change } else { -1 }
			assert contracts.worker_holds(count, change) == expected
		}
	}
	mut route := worker_route(100)
	route_start_denied(mut route, true, false, 0)
	for count in 1 .. 257 {
		assert route.request('hold', 0)! == .none
		assert route.view().holds == count
	}
	if _ := route.request('hold', 0) {
		assert false
	}
	assert route.view().holds == 256 && route.wants_worker()
	route_start_denied(mut route, false, false, 0)
	route_start_denied(mut route, true, true, 0)
	route_activate(mut route, 1, 0, false)!
	route_start_denied(mut route, true, false, 0)
	for _ in 0 .. 256 { route.request('release', 1)! }
	for invalid in ['release', 'spawn', ''] {
		if _ := route.request(invalid, 1) {
			assert false
		}
	}
	assert route.view().holds == 0 && route.reserved()
	// The final release happened during a task. Its completion starts the timer.
	assert route.tick(10000)! == .none
	route.report(1, .idle, true, 10000)!
	assert route.tick(10099)! == .none
	assert route.tick(10100)! == .shutdown
}

fn test_worker_route_idle_timer_starts_on_last_release_and_cancels_on_activity() ! {
	mut route := worker_route(100)
	route.request('hold', 0)!
	route_activate(mut route, 1, 1, true)!
	route.request('hold', 2)!
	route.request('release', 3)!
	assert route.view().idle && route.view().holds == 1
	assert route.tick(1000)! == .none
	route.request('release', 1000)!
	assert route.tick(1099)! == .none
	// An incoming task at the exact deadline wins the race with the timer.
	route.report(1, .idle, false, 1100)!
	assert route.tick(1100)! == .none
	route.report(1, .idle, true, 1200)!
	route.request('hold', 1299)!
	assert route.tick(1300)! == .none
	route.request('release', 1500)!
	route.report(1, .idle, true, 1550)! // duplicate idle report
	assert route.tick(1599)! == .none
	assert route.tick(1600)! == .shutdown
	assert route.view().status == .stopping && !route.view().idle && route.reserved()
	assert route.tick(6599)! == .none
	assert route.tick(6600)! == .kill
	route.process_exited(1, 137, true, 6601)!
	assert route.settled(1, 6601)! == .stopped
	assert !route.reserved() && !route.wants_worker()
}

fn test_worker_route_hold_during_idle_shutdown_waits_for_reap_and_new_admission() ! {
	mut route := worker_route(100)
	route.request('hold', 0)!
	route.begin(true, false, 1)!
	route.request('release', 2)!
	assert route.reserved()
	route.report(1, .started, false, 3)!
	route.report(1, .ready, true, 4)!
	assert route.tick(103)! == .none
	assert route.tick(104)! == .shutdown
	route.request('hold', 105)!
	assert !route.wants_worker() && route.view().holds == 1
	route_start_denied(mut route, true, false, 106)
	// Messages in flight from the stopping child cannot restore its state.
	assert route.report(1, .idle, true, 107)! == .none
	assert route.view().status == .stopping && !route.view().idle
	assert route.reaped(1, 0, 110)! == .stopped
	assert route.wants_worker()
	route_start_denied(mut route, false, false, 111)
	route_start_denied(mut route, true, true, 111)
	route_activate(mut route, 2, 112, true)!
	before := route.view()
	for kind in [WorkerEventKind.started, .ready, .idle, .fatal] {
		if _ := route.report(1, kind, false, 999) {
			assert false
		}
	}
	if _ := route.reaped(1, 1, 999) {
		assert false
	}
	if _ := route.report(2, .stop, false, 999) {
		assert false
	}
	if _ := route.request('hold', 111) {
		assert false
	}
	assert route.view() == before
	assert route.tick(113)! == .none
}

fn test_worker_route_stop_suspension_lasts_until_retry_or_final_release() ! {
	for retry in [false, true] {
		mut route := worker_route(100)
		route.request('hold', 0)!
		route.request('hold', 0)!
		route.begin(true, false, 1)!
		assert route.request('stop', 2)! == .shutdown
		assert route.request('stop', 3)! == .none
		assert route.report(1, .started, false, 4)! == .none
		assert route.report(1, .ready, true, 5)! == .none
		route.request('release', 6)!
		assert route.reaped(1, 0, 7)! == .stopped
		assert route.reserved() && !route.wants_worker()
		route.request('hold', 8)!
		assert route.view().holds == 2 && !route.wants_worker()
		route_start_denied(mut route, true, false, 9)
		if retry {
			route.request('retry', 10)!
			assert route.view().holds == 2
		} else {
			route.request('release', 10)!
			assert !route.wants_worker()
			route.request('release', 11)!
			assert !route.reserved() && !route.wants_worker()
			route.request('hold', 12)!
		}
		route_activate(mut route, 2, 13, true)!
		assert route.request('stop', 14)! == .shutdown
		route.request('retry', 15)!
		assert !route.wants_worker()
		assert route.reaped(2, 0, 16)! == .stopped
		assert route.wants_worker()
	}
}

fn test_worker_route_failure_persists_across_holds_until_retry() ! {
	mut route := worker_route(100)
	route.request('hold', 0)!
	route_activate(mut route, 1, 1, true)!
	assert route.report(1, .fatal, false, 2)! == .kill
	assert route.reaped(1, 0, 3)! == .failed
	assert route.view().status == .failed && !route.view().idle
	assert route.reserved() && !route.wants_worker()
	route.request('release', 4)!
	assert !route.reserved() && !route.forgettable(max_i64)
	route.request('hold', 90000)!
	assert !route.wants_worker()
	route_start_denied(mut route, true, false, 90001)
	route.request('retry', 90002)!
	route_activate(mut route, 2, 90003, false)!
}

fn test_worker_route_unexpected_clean_exit_recovery_window_survives_last_release() ! {
	for gap in [59999, 60000] {
		mut route := worker_route(100)
		route.request('hold', 0)!
		route_activate(mut route, 1, 1, false)!
		assert route.reaped(1, 0, 2)! == .recover
		assert route.wants_worker() && route.reserved()
		route.request('release', 2)!
		assert !route.wants_worker() && !route.reserved()
		assert !route.forgettable(1) && !route.forgettable(60001)
		assert route.forgettable(60002)
		route.request('hold', 3)!
		route_activate(mut route, 2, 4, false)!
		action := route.reaped(2, 0, 2 + gap)!
		if gap < 60000 {
			assert action == .failed && !route.wants_worker()
		} else {
			assert action == .recover && route.wants_worker()
		}
	}
}

fn test_worker_route_release_while_fatal_child_is_awaiting_reap() ! {
	for reacquire in [false, true] {
		mut route := worker_route(100)
		route.request('hold', 0)!
		route_activate(mut route, 1, 1, false)!
		assert route.report(1, .fatal, false, 2)! == .kill
		assert route.request('release', 3)! == .none
		assert route.view().holds == 0 && route.reserved()
		if reacquire {
			assert route.request('hold', 4)! == .none
			assert route.view().holds == 1 && !route.wants_worker()
		}
		assert route.reaped(1, 137, 5)! == .failed
		assert route.reserved() == reacquire
	}
}
