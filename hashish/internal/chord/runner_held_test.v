module chord

import json2
import time

struct HeldSessions {
	revision string
	cases    []HeldScenario
}

struct HeldScenario {
	line  int
	name  string
	steps []HeldStep
}

struct HeldStep {
	action     string
	at         i64
	binding    string
	status     string
	generation u64
	attached   u64
}

fn replay_held_session(item HeldScenario) !int {
	mut route := worker_route(60000)
	mut checks := 0
	for step in item.steps {
		now := step.at
		before := route.view()
		match step.action {
			'hold', 'stop', 'release', 'retry' { route.request(step.action, now)! }
			'start' {
				assert route.wants_worker()
				if _ := route.begin(false, false, now) { assert false }
				if _ := route.begin(true, true, now) { assert false }
				route.begin(true, false, now)!
				assert route.view().binding == .loading
			}
			'ready' {
				route.report(before.generation, .started, false, now)!
				route.report(before.generation, .ready, true, now)!
				if before.status == .stopping { assert route.view().binding != .live }
			}
			'unlink' {
				route.link_ended(before.generation, false, false, now)!
				assert route.view().binding == .loading
				assert !route.view().bound_to(before.generation, true, false)
			}
			'exit', 'crash' {
				route.process_exited(before.generation, if step.action == 'crash' { 1 } else { 0 },
					false, now)!
				assert !route.view().bound_to(before.generation, true, false)
				assert !route.wants_worker()
				route.settled(before.generation, now)!
			}
			'apply' {
				assert route.recover_rollout(now, false)!
				assert route.wants_worker() == (before.binding != .suspended)
			}
			'tick' { assert route.recover_due(now, false)! == (now == 1000) }
			'call', 'check' {
				assert before.generation == step.generation, item.name
				assert before.status.str() == step.status, item.name
				assert before.binding.str() == step.binding, item.name
				assert before.holds == 1
				assert before.bound_to(step.attached, true, false) == (step.attached != 0)
				assert !before.bound_to(before.generation, false, false)
				assert !before.bound_to(before.generation, true, true)
				assert !before.bound_to(before.generation - 1, true, false)
				if step.action == 'call' { assert step.attached > 0 && before.binding == .live }
				checks++
			}
			else { return error('Unknown held session step') }
		}
	}
	assert route.view().binding == .released
	assert !route.view().bound_to(route.view().generation, true, false)
	return checks
}

fn test_runner_held_sessions_match_the_original_probe_scenarios() ! {
	input := json2.decode[HeldSessions]($embed_file('testdata/pi-runner-held.json').to_string(),
		strict: true)!
	assert input.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert input.cases.map(it.line) == [371, 392, 411, 454, 470, 497]
	mut times := []i64{}
	for i in 0 .. 31 {
		timer := time.new_stopwatch()
		mut steps := 0
		mut checks := 0
		for item in input.cases {
			checks += replay_held_session(item)!
			steps += item.steps.len
		}
		assert steps == 83 && checks == 28
		if i > 0 { times << timer.elapsed().nanoseconds() }
	}
	println('Matched 6 held-session callbacks, 83 steps, 28 holder checks')
	println(json2.encode({'held_sessions_ns':times}))
}
