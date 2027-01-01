module roomwarming

import json2
import time
import os
import hashish.internal.contracts

struct Sample {
	op         string
	at         i64
	id         int
	long       bool
	bound      int
	status     string
	tokens     i64
	ttl        i64
	busy       int
	prepared   int
	allowed    int
	aborted    int
	read       i64
	off        bool
	replaced   bool
	child      bool
	running    bool
	generating bool
	compacting bool
	reset      bool
	edited     bool
}

struct Scenario {
	name   string
	events []Sample
}

struct Reference {
	revision string
	rows     []Scenario
}

fn offer() Offer {
	return Offer{
		harness:   'one'
		provider:  'anthropic'
		model:     'm'
		approved:  true
		warm:      true
		anthropic: true
		seconds:   300
		input:     3000000
		output:    15000000
		read:      300000
		write:     3750000
	}
}

fn snapshot(e Sample, long_lived bool, binding int) Live {
	tier := if e.op == 'authorize' { e.ttl } else { i64(300) }
	bound := if e.op == 'authorize' { e.bound } else { binding }
	return Live{
		offer:      Offer{
			...offer()
			warm:        !e.off
			harness:     if e.replaced { 'two' } else { 'one' }
			long_lived:  long_lived
			seconds:     if long_lived { i64(3600) } else { tier }
			bound:       bound > 0
			revision:    if bound > 0 { 'r1' } else { '' }
			destination: if bound == 1 {
				'one'
			} else if bound == 2 {
				'two'
			} else {
				''
			}
		}
		messages:   if e.reset {
			[]string{}
		} else if e.edited {
			['changed']
		} else {
			['hi']
		}
		child:      e.child
		running:    e.running
		generating: e.generating
		compacting: e.compacting
	}
}

// Only input events drive the V worker. The observed host and provider
// counters are withheld until the corresponding reference snapshot.
fn test_pinned_worker() ! {
	reference := json2.decode[Reference]($embed_file('testdata/pi-warming.json').to_string())!
	assert reference.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert reference.rows.len == 56
	mut observations, mut ticks, mut checks := 0, 0, 0
	for i, row in reference.rows {
		mut w := new_worker()
		mut receipts := [Receipt{}]
		mut attempts := []Attempt{}
		mut allowed := 0
		mut read := i64(0)
		mut long_lived := false
		mut bound := 0
		for event, e in row.events {
			if e.op == 'sent' {
				long_lived = e.long
				bound = e.bound
			}
			live := snapshot(e, long_lived, bound)
			info := '${i} / ${event} ${row.name} at ${e.at}'
			match e.op {
				'sent' {
					assert e.id == receipts.len
					receipts << w.sent(e.at, Request{ model: live.offer, messages: ['hi'] })
				}
				'answer' { w.answer(e.at, receipts[e.id], e.status, Usage{ read: e.tokens }, live) }
				'onRunEnd' { w.run_ended(e.at, e.child) }
				'beforeRequest', 'beforeCompact' { w.interrupt() }
				'reconcile' { w.reconcile(live.offer) }
				'close' { w.close() }
				'tick' {
					ticks++
					if a := w.tick(e.at, live) { attempts << a }
				}
				'authorize' {
					checks++
					assert e.id > 0 && e.id <= attempts.len, info
					if x := w.authorize(e.at, attempts[e.id - 1], live) {
						assert x.max_tokens == 1 && x.max_retries == 0 && x.disable_continuation
						assert x.messages == ['hi'] && x.long_lived == long_lived
						allowed++
					}
				}
				'reply' {
					if w.reply(e.at, attempts[e.id - 1], e.status, live.offer.harness) {
						read += e.tokens
					}
				}
				'observe' {
					observations++
					s := w.status()
					assert int(s.busy) == e.busy, info
					assert attempts.len == e.prepared, info
					assert allowed == e.allowed, info
					assert s.aborted == e.aborted, info
					assert read == e.read, info
				}
				else { return error('unhandled event ' + e.op) }
			}
		}
	}
	assert observations == 262 && ticks == 117 && checks == 81
	println('Pi provider warming: ${reference.rows.len} scenarios, ${observations} snapshots, ${ticks} ticks, ${checks} dispatch checks')
}

fn ordinary() Live {
	return Live{ offer: offer(), messages: ['hi', 'answer'], running: true }
}

fn armed() Worker {
	mut w := new_worker()
	id := w.sent(0, Request{ model: offer(), session: 'conversation', messages: ['hi'] })
	w.answer(1, id, 'stop', Usage{ input: 9000, read: 40000, write: 1000 }, ordinary())
	assert w.status().wake_at == 270000
	return w
}

fn test_cost_and_dispatch_boundaries() {
	assert contracts.warm_benefit(50000, 1000000, 0, 0, 0, false)
	assert !contracts.warm_benefit(49999, 1000000, 0, 0, 0, false)
	assert !contracts.warm_benefit(50000, 1000000, 1, 0, 0, false)
	assert !contracts.warm_benefit(100000000, 1000000000, 1000000000, 1000000000, 1000000000, true)
	assert contracts.warm_benefit(100000000, 1000000000, 1000000000, 0, 1000000000, true)
	assert !contracts.warm_benefit(100000001, 1000000000, 0, 0, 0, false)
	assert !contracts.warm_benefit(50000, 1000000, 0, -1, 0, false)
	assert contracts.warm_dispatch_time(285000, 0, 270000, 300000, 300000)
	assert !contracts.warm_dispatch_time(285001, 0, 270000, 300000, 300000)
	assert !contracts.warm_dispatch_time(285000, 0, 270000, 300000, 285000)
}

// Compare rate selection to the original definition of expected savings.
// The oracle subtracts the full hit and warm costs from the weighted miss
// cost, independently of the worker’s premium and threshold helpers.
fn test_write_price_or_input_fallback() {
	rates := [i64(0), 1, 300000, 1000000, 3750000, 1000000000]
	counts := [i64(1), 49999, 50000, 50001, 500000, 100000000]
	mut checked := 0
	for write in rates {
		for input in rates {
			for read in rates {
				for output in rates {
					for n in counts {
						hit := read * n
						miss := if write == 0 { input * n } else { write * n }
						refresh := hit + output
						for idle in [false, true] {
							weight := if idle { 3 } else { 20 }
							savings := (miss - hit) * weight - refresh * 20
							expected := savings >= 1000000000000
							assert contracts.warm_benefit(n, input, output, read, write, idle) == expected
							checked++
						}
					}
				}
			}
		}
	}
	assert checked == 15552
	println('Cache prices: ${checked} fixed-point decisions')
}

fn test_probes_do_not_expose_context_and_recheck_every_grant() ! {
	live := ordinary()
	v := offer()
	for changed in [Offer{ ...v, approved: false }, Offer{ ...v, provider: 'elsewhere' },
		Offer{ ...v, model: 'other' }, Offer{ ...v, read: 3750000 }, Offer{ ...v, seconds: 299 },
		Offer{ ...v, long_lived: true }, Offer{ ...v, harness: 'replacement' },
		Offer{ ...v, bound: true, revision: '2', destination: 'moved' }] {
		mut w := armed()
		a := w.tick(270000, live) or { return error('missing probe') }
		assert w.authorize(270001, a, Live{ ...live, offer: changed }) == none
		assert !w.status().active
		assert !w.reply(270003, a, 'error', v.harness)
	}
	for changed in [Live{ ...live, messages: ['Hi'] }, Live{ ...live, compacting: true },
		Live{ ...live, generating: true }] {
		mut w := armed()
		a := w.tick(270000, live) or { return error('missing probe') }
		assert w.authorize(270001, a, changed) == none
	}
}

fn test_attempts_are_local_single_use_and_late_spend_is_counted_once() ! {
	live := ordinary()
	mut w := armed()
	mut other := armed()
	a := w.tick(270000, live) or { return error('missing probe') }
	copy := a
	assert other.authorize(270000, a, live) == none
	assert w.tick(270000, live) == none
	x := w.authorize(270001, a, live) or { return error('missing dispatch') }
	assert x.session == 'conversation' && x.messages == ['hi']
	assert w.authorize(270002, copy, live) == none
	assert w.status().wake_at == 300000
	assert !a.cancelled()
	w.interrupt()
	assert a.cancelled()
	assert !other.reply(270003, a, 'stop', 'one')
	assert w.reply(270003, a, 'aborted', 'one')
	assert !w.reply(270003, copy, 'stop', 'one')
	assert !w.status().active && other.status().active
}

fn test_fail_closed_on_missing_binding_unstable_reasoning_and_bad_clocks() ! {
	v := offer()
	mut w := new_worker()
	for model in [Offer{ ...v, bound: true }, Offer{ ...v, seconds: 10 },
		Offer{ ...v, approved: false }, v] {
		id := w.sent(0, Request{
			model:     model
			messages:  ['hi']
			reasoning: if model == v {
				'high'
			} else {
				''
			}
		})
		w.answer(0, id, 'stop', Usage{ read: 500000 }, Live{ ...ordinary(), offer: model })
		assert !w.status().active
	}
	adaptive := Offer{ ...v, adaptive: true }
	live := Live{ ...ordinary(), offer: adaptive }
	id := w.sent(0, Request{ model: adaptive, messages: ['hi'], reasoning: 'high' })
	w.answer(0, id, 'stop', Usage{ read: 500000 }, live)
	a := w.tick(270000, live) or { return error('missing probe') }
	assert w.authorize(269999, a, live) == none
	assert a.cancelled() && !w.status().active
}

fn test_failure_without_an_answer_never_charges_or_retries() ! {
	live := ordinary()
	for authenticated in [false, true] {
		mut w := armed()
		a := w.tick(270000, live) or { return error('missing probe') }
		if authenticated {
			w.authorize(270001, a, live) or { return error('missing dispatch') }
		}
		w.failed(a)
		assert !w.status().active && w.status().aborted == 0
		assert !w.reply(270002, a, 'stop', 'one')
		assert w.tick(540000, live) == none
	}
}

fn test_warming_latency() ! {
	if os.getenv('HASHISH_WARMING_BENCH') != '1' { return }
	live := ordinary()
	for i in 0 .. 1100 {
		mut watch := time.new_stopwatch()
		mut w := armed()
		arm := watch.elapsed().nanoseconds()
		watch.restart()
		a := w.tick(270000, live) or { return error('missing probe') }
		d := w.authorize(270001, a, live) or { return error('missing dispatch') }
		send := watch.elapsed().nanoseconds()
		assert d.max_tokens == 1
		watch.restart()
		ok := w.reply(270002, a, 'stop', 'one')
		charge := watch.elapsed().nanoseconds()
		assert ok && w.status().wake_at == 540000
		if i >= 100 { println('ns,${arm},${send},${charge}') }
	}
}
