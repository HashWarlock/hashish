module routing

import hashish.internal.contracts
import hashish.internal.model { parse_json }
import json2

fn test_two_independent_switches_require_one_delivery_each() ! {
	high := contracts.graph_node_bit(31)
	low := u32(4)
	bits := {
		'a': u32(1)
		'b': u32(2)
		'x': low
		'y': u32(8)
		'z': u32(16)
		'w': high
	}
	first := Edge{
		id:        'first'
		source:    'a'
		target:    'x'
		condition: Condition{'flag', 'equals', 'boolean', json2.Any(true), false}
	}
	second := Edge{ ...first, id: 'second', source: 'b', target: 'z' }
	backup := Condition{ fallback: true }
	workers := high | 28
	table := Table{
		bits:     bits
		all:      workers | 3
		workers:  workers
		targets:  workers
		optional: workers
		groups:   {
			'a': Group{[first, Edge{ ...first, id: 'ay', target: 'y', condition: backup }], low | 8}
			'b': Group{[second, Edge{ ...second, id: 'bw', target: 'w', condition: backup }], high | 16}
		}
		active:   4
	}
	mut run := table.start()
	a := run.record('a', parse_json('{"flag":true}')!)!
	b := run.record('b', parse_json('{"flag":false}')!)!
	assert a.target == 'x' && b.target == 'w'
	assert run.skipped('y') && run.skipped('z')
	run.accept(a, 'x', '', '')!
	run.record('x', json2.Any(true))!
	assert !run.complete()
	run.accept(b, 'w', '', '')!
	assert !run.complete()
	run.record('w', json2.Any(true))!
	assert run.complete()
	// Same number of results and deliveries, both from the same switch.
	run.selected = low | 8
	run.delivered = run.selected
	run.completed = run.selected | 3
	run.inactive = high | 16
	assert !run.complete()
}

fn test_skip_cannot_hide_a_gate_or_an_undelivered_worker() {
	for choice in [u32(0), 1, 12] {
		valid, inactive := contracts.route_partition(12, 12, choice)
		assert !valid && inactive == 0
	}
	valid, inactive := contracts.route_partition(12, 13, 4)
	assert !valid && inactive == 0
	assert !contracts.route_delivery(4, 4, 0, false, true)
	assert !contracts.route_complete(15, 12, 0, 12, 0, 3)
	assert !contracts.route_complete(15, 12, 4, 8, 4, 6)
	assert !contracts.route_complete(15, 12, 4, 8, 0, 7)
	assert !contracts.route_complete(15, 12, 4, 8, 4, 15)
	assert contracts.route_complete(15, 12, 4, 8, 4, 7)
	assert contracts.route_complete(15, 0, 0, 0, 0, 15)
}
