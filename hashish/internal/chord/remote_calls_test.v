module chord

import hashish.internal.contracts
import json2
import os
import time

struct RemoteTrace {
	revision string
	windows  []WindowCase
	routes   []AdmissionCase
	keys     []RevocationCase
	accepted []RemotePeer
	frames   []string
}

struct RemotePeer {
	account string
	origin  string @[json: 'admittedOrigin']
}

struct WindowCase {
	limit i64
	steps []CallStep
}

struct CallStep {
	op      string
	id      i64
	hold    i64
	owner   i64
	sent    []i64
	removed []i64
	size    int
}

struct AdmissionCase {
	initial   bool
	during    bool
	live      bool
	forwarded bool
}

struct RevocationCase {
	product string
	account string
	revoked bool
}

fn test_pi_call_window_orders_and_route_changes() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-remote.json').to_string()
	fixture := json2.decode[RemoteTrace](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.windows.len == 24 && fixture.frames.len == 9
	mut count := 0
	for schedule in fixture.windows {
		mut window := CallWindow{}
		for step in schedule.steps {
			count++
			mut sent := []RemoteCall{}
			mut removed := []i64{}
			match step.op {
				'open' {
					if schedule.limit == 0 {
						sent = window.opened(none)!
					} else {
						sent = window.opened(schedule.limit)!
					}
				}
				'submit' { sent = window.submit(RemoteCall{step.id, step.hold, step.owner})! }
				'free' { sent = window.freed(step.id)! }
				'remove' { if window.remove(step.id) { removed << step.id } }
				'hold' { removed = window.remove_hold(step.hold).map(it.id) }
				'owner' {
					owner := step.owner
					removed = window.remove_where(fn [owner] (item RemoteCall) bool {
						return item.owner == owner
					}).map(it.id)
				}
				'clear' { removed = window.clear().map(it.id) }
				else { assert false }
			}
			assert removed == step.removed
			assert sent.map(it.id) == step.sent
			assert window.count() == step.size
			assert window.active.len <= window.limit
			assert window.waiting.len == window.queued.len
			assert window.waiting.all(!window.running(it.id) && it.id in window.queued)
		}
		assert window.count() == 0
	}
	assert count == 2113
	assert fixture.routes.len == 8 && fixture.keys.len == 4 && fixture.accepted.len == 2
	for step in fixture.routes {
		// Pi settles again if its source changed while deciding. Vroom
		// re-reads the current decision instead of caching initial grants.
		for peer in fixture.accepted {
			for other in fixture.accepted {
				actual := contracts.remote_route(peer.origin == other.origin,
					peer.account == other.account, true, step.during, step.live)
				assert actual == (step.forwarded && peer.account == other.account)
			}
		}
	}
	for entry in fixture.keys {
		assert contracts.remote_revokes(entry.account == 'a', entry.product == 'billing', true) == entry.revoked
	}
}

fn test_call_window_rejects_stale_credits_and_limits_memory() ! {
	mut w := CallWindow{}
	for bad in [i64(-1), 0, 9007199254740992] {
		if _ := w.opened(bad) { assert false }
	}
	for i in 0 .. 4096 {
		assert w.submit(RemoteCall{id: i})!.len == 0
	}
	assert w.count() == 4096
	for bad in [i64(0), -1, 4096, 9007199254740992] {
		if _ := w.submit(RemoteCall{id: bad}) { assert false }
	}
	assert w.opened(i64(1))!.map(it.id) == [i64(0)]
	if _ := w.opened(none) { assert false }
	if _ := w.freed(1) { assert false }
	assert !w.remove(0)
	assert w.freed(0)!.map(it.id) == [i64(1)]
	if _ := w.freed(0) { assert false }
	if _ := w.submit(RemoteCall{id: 1}) { assert false }
	assert w.clear().len == 4094
	assert w.count() == 1 && w.running(1)
	assert w.freed(1)!.len == 0
	assert w.count() == 0
}

fn test_remote_batch_rejects_ambiguous_envelopes() ! {
	valid := '{"sequence":7,"frames":[["c",4,1,0],["a"]]}'
	request := decode_link_batch(valid)!
	assert request.sequence == 7 && request.frames.len == 2
	for raw in ['', '[]', '{}', valid + 'x', valid.replace('7', '0.0'),
		valid.replace('7', '7e0'), valid.replace('7', '7.0000000000001'),
		valid.replace('7', '9007199254740992'), valid.replace('7', 'null'),
		valid.replace('7', 'true'), valid.replace('7', '-0'),
		valid.replace('7', '7,"sequence":8'), valid.replace('7', r'7,"seque\u006ece":8'),
		valid.replace('7', '7,"origin":3'), valid.replace('["a"]', '["a",0]'),
		valid.replace('["a"]', '5'), valid.replace('["a"]', '["c",1,1,0,[0,{}],[1]]'),
		valid.replace('["a"]', '["a"],'.repeat(16) + '["a"]'),valid + ' '.repeat(8192)] {
		if _ := decode_link_batch(raw) { assert false, 'Accepted invalid link batch' }
	}
	assert contracts.remote_live(3, 30002)
	assert !contracts.remote_live(3, 30003)
	assert !contracts.remote_live(4, 3)
	assert !contracts.remote_live(-1, 0)
	assert contracts.remote_turn(0, 0, false, 2) == 1
	assert contracts.remote_turn(1, 1, true, 16) == 2
	assert contracts.remote_turn(max_int, max_int, true, 0) == 0
}

fn test_call_window_batch_benchmark() ! {
	if os.getenv('HASHISH_REMOTE_BENCH') != '1' { return }
	mut ns := []i64{}
	for trial in 0 .. 110 {
		clock := time.new_stopwatch()
		mut w := CallWindow{}
		assert w.opened(i64(1))!.len == 0
		mut done := 0
		for group in 0 .. 128 {
			base := group * 8
			for i in 0 .. 8 {
				start := w.submit(RemoteCall{id: base + i, hold: 1})!
				assert start.len == int(i == 0)
			}
			assert w.remove(base + 3)
			for i in 0 .. 8 {
				if i == 3 { continue }
				assert w.running(base + i)
				w.freed(base + i)!
				done++
			}
		}
		elapsed := clock.elapsed().nanoseconds()
		assert done == 896 && w.count() == 0
		if trial >= 10 { ns << elapsed }
	}
	mut sorted := ns.clone()
	sorted.sort()
	println(json2.encode({
		'warmup': json2.Any(10)
		'samples': ns.len
		'calls': 1024
		'removed': 128
		'completed': 896
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
		'ns': json2.Any(ns.map(json2.Any(it)))
	}))
}
