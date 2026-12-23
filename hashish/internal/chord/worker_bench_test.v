module chord

import hashish.internal.model { encode }
import json2
import os
import time

// Each prebuilt schedule visits both rollout decisions and finishes only
// after exit settlement. Time V state transitions without the subprocess,
// broker, lock, persistent store, or fixture construction.
fn test_worker_lifecycle_benchmark() ! {
	if os.getenv('HASHISH_WORKER_BENCH') != '1' { return }
	scripts := [
		WorkerScript{ name: 'context', digest: 'a', dir: '/one' },
		WorkerScript{ name: 'review', digest: 'b', dir: '/two' },
	]
	mut moved := scripts.clone()
	moved[1] = WorkerScript{ ...scripts[1], dir: '/three' }
	base := WorkerEvent{ incarnation: 1 }
	events := [
		WorkerEvent{ ...base, kind: .start, scripts: scripts },
		WorkerEvent{ ...base, kind: .started },
		WorkerEvent{ ...base, kind: .rollout, scripts: scripts },
		WorkerEvent{ ...base, kind: .ready, runs: start_set_of(scripts).scripts },
		WorkerEvent{ ...base, kind: .rollout, scripts: moved },
		WorkerEvent{ ...base, kind: .reloaded, runs: start_set_of(moved).scripts },
		WorkerEvent{ ...base, kind: .idle, idle: true, at_ms: 1 },
		WorkerEvent{ ...base, kind: .tick, at_ms: 300001 },
		WorkerEvent{ ...base, kind: .exited, at_ms: 300002 },
		WorkerEvent{ ...base, kind: .settled, at_ms: 300003 },
	]
	expected := [WorkerAction.none, .none, .none, .none, .reload, .none, .none, .shutdown, .none,
		.stopped]
	cycles := 128
	mut ns := []i64{cap: 100}
	for batch in 0 .. 110 {
		mut slots := []WorkerSlot{len: cycles}
		mut actions := []WorkerAction{cap: cycles * events.len}
		timer := time.new_stopwatch()
		for mut slot in slots {
			for event in events { actions << slot.advance(event)! }
		}
		elapsed := timer.elapsed().nanoseconds()
		for i, slot in slots {
			assert slot.status() == .empty
			assert actions[i * events.len..(i + 1) * events.len] == expected
		}
		if batch >= 10 { ns << elapsed }
	}
	mut ordered := ns.clone()
	ordered.sort()
	println(encode(json2.Any({
		'cycles':  json2.Any(cycles)
		'events':  cycles * events.len
		'warmup':  10
		'samples': ns.len
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   ordered[49]
		'p95Ns':   ordered[94]
		'p99Ns':   ordered[98]
	})))
}
