module chord

import hashish.internal.contracts
import json2

struct LocalRunnerReplay {
	revision string
	cases    []RunnerScenario
}

struct RunnerScenario {
	name  string
	steps []RunnerMoment
}

struct RunnerMoment {
	action     string
	now        i64
	status     string
	delay      int
	launch     bool
	generation int
}

fn test_local_runner_replays_crashes_link_loss_recovery_rollout_and_close() ! {
	raw := $embed_file('testdata/pi-runner.json').to_string()
	replay := json2.decode[LocalRunnerReplay](raw, strict: true)!
	assert replay.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert replay.cases.len == 11
	mut steps := 0
	for scenario in replay.cases {
		mut r := worker_route(5000)
		r.request('hold', 0)!
		mut closing := false
		for step in scenario.steps {
			now := step.now
			match step.action {
				'start' {
					assert !closing && r.wants_worker()
					r.begin(true, closing, now)!
					r.report(r.generation, .started, false, now)!
					r.report(r.generation, .ready, true, now)!
				}
				'crash', 'lost' {
					r.reaped(r.generation, if step.action == 'lost' { 0 } else { 1 }, now)!
				}
				'stop', 'retry' { r.request(step.action, now)! }
				'rollout' { r.recover_rollout(now, closing)! }
				'tick' { r.recover_due(now, closing)! }
				'close' { closing = true }
				else { return error('Invalid runner fixture') }
			}
			view := r.view()
			assert view.status.str() == step.status, scenario.name
			assert view.generation == u64(step.generation)
			assert (!closing && r.wants_worker()) == step.launch, scenario.name
			delay := if closing || view.status != .failed { 0 } else { r.recovery.delay }
			assert delay == step.delay, scenario.name
			steps++
		}
	}
	assert steps == 126
}

fn runner_start_denied(mut r WorkerRoute, allowed bool, now i64) bool {
	r.begin(allowed, false, now) or { return true }
	return false
}

fn test_runner_timer_never_lifts_stop_grants_a_lease_or_revives_a_closed_address() ! {
	for stop in [true, false] {
		for release in [true, false] {
			mut r := worker_route(1000)
			r.request('hold', 0)!
			r.begin(true, false, 2)!
			r.reaped(1, 1, 3)!
			if stop { r.request('stop', 4)! }
			if release { r.request('release', 5)! }
			assert !r.recover_due(1002, false)!
			assert !r.recover_due(1003, true)!
			assert !r.recover_rollout(1003, true)!
			assert r.view().status == .failed
			assert r.recover_due(1003, false)!
			assert !r.recover_due(1004, false)!
			assert r.wants_worker() == (!release && !stop)
			assert runner_start_denied(mut r, false, 1005)
			if stop || release {
				assert runner_start_denied(mut r, true, 1006)
			}
			assert r.view().generation == 1
		}
	}
}

fn test_runner_clock_bounds_and_manual_mode() ! {
	assert contracts.runner_option(1, '') == 1
	assert contracts.runner_option(2, '') == 1
	assert contracts.runner_option(3, 'recover') == 2
	for extra in ['', 'retry', 'Recover', 'recover ', 'automatic'] {
		assert contracts.runner_option(3, extra) == 0
	}
	assert contracts.runner_delay(-1, 0, max_i64) == 1000
	assert contracts.runner_delay(max_i64 - 1, 512000, max_i64) == 600000
	assert !contracts.runner_timer(true, false, max_i64 - 1, 1000, max_i64)
	assert contracts.runner_timer(true, false, max_i64 - 1000, 1000, max_i64)
	mut r := worker_route(5000)
	r.request('hold', 0)!
	r.begin(true, false, 1)!
	r.reaped(1, 1, 2)!
	if _ := r.recover_due(1, false) {
		assert false
	}
	if _ := r.recover_rollout(1, false) {
		assert false
	}
	r.request('status', 6000000)!
	assert !r.wants_worker()
	r.request('retry', 6000000)!
	assert r.wants_worker()
}
