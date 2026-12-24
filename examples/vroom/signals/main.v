module main

import hashish.internal.durable
import hashish.internal.model { encode, field }
import json2

// Synthetic example of an early typed delivery, following Pi's signal
// example 38 (MIT, docs/vroom/PI-LICENSE). No product, network or identity.
fn carrier_decision(value json2.Any) bool {
	if value !is map[string]json2.Any { return false }
	return value.len == 1 && field(value, 'confirmed') is bool
}

fn main() {
	run() or {
		eprintln('Signal example failed')
		exit(1)
	}
}

fn run() ! {
	token := durable.define_signal(durable.SignalDefinition{
		name: 'dispatch.carrier'
		version: 1
		validate: carrier_decision
	})!
	key := 'pickup'
	ready := json2.Any({'confirmed': json2.Any(true)})
	work := durable.SignalTarget{ state: durable.TaskGraphState{ status: 'running' } }
	missing := durable.deliver_signal(durable.SignalTarget{found: false}, token, key, ready, 1)!
	invalid := durable.deliver_signal(work, token, key, json2.Any({'confirmed': json2.Any('yes')}), 2)!
	early := durable.deliver_signal(work, token, key, ready, 3)!
	wait := durable.TaskGraphState{
		status: 'sleeping'
		signals: [token.key(key)!]
		until: 10
	}
	durable.check_sleep(wait, early.memos)!
	wake := durable.sleep_wake(wait, early.memos, 4)!
	// In a persistent task, merge the delta and reserve the worker in
	// one transaction. Here the entire example runs in memory.
	mut memos := early.memos.clone()
	for name, value in wake.memos { memos[name] = value }
	value := durable.read_signal(memos, token, key)!
	duplicate := durable.deliver_signal(durable.SignalTarget{state: wait, memos: memos}, token,
		key, ready, 5)!
	// An independent task receives its first delivery at the cutoff.
	late := durable.deliver_signal(durable.SignalTarget{state: wait}, token, key, ready, 10)!
	expiry := durable.read_signal(late.memos, token, key)!
	println(encode(json2.Any({
		'missing':   json2.Any(missing.result)
		'invalid':   invalid.result
		'early':     early.result
		'wake':      wake.reason
		'confirmed': field(value.value.as_map(), 'confirmed')
		'duplicate': duplicate.result
		'late':      late.result
		'state':     expiry.kind
	})))
}
