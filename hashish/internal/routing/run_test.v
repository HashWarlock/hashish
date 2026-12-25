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
	r := contracts.RouteReceipt{
		groups_valid: true
		planned:      15
		workers:      12
		targets:      12
		selected:     4
		inactive:     8
		delivered:    4
		completed:    7
	}
	assert !contracts.route_reviewed(contracts.RouteReceipt{ ...r, selected: 0, inactive: 12, delivered: 0, completed: 3 })
	assert !contracts.route_reviewed(contracts.RouteReceipt{ ...r, completed: 6 })
	assert !contracts.route_reviewed(contracts.RouteReceipt{ ...r, delivered: 0 })
	assert !contracts.route_reviewed(contracts.RouteReceipt{ ...r, completed: 15 })
	assert contracts.route_reviewed(r)
	assert contracts.route_reviewed(contracts.RouteReceipt{ groups_valid: true, planned: 15, completed: 15 })
}

fn test_record_only_one_fresh_active_reviewed_node_after_delivery() {
	for index in 0 .. 32 {
		node := contracts.graph_node_bit(index)
		other := contracts.graph_node_bit((index + 1) % 32)
		valid, next := contracts.route_record(node, node | other, node, 0, node, other)
		assert valid && next == (node | other)
		for bad in [u32(0), node | other, other] {
			allowed, unchanged := contracts.route_record(bad, node, 0, 0, 0, 0)
			assert !allowed && unchanged == 0
		}
		duplicate, prior := contracts.route_record(node, next, node, 0, node, next)
		assert !duplicate && prior == next
		undelivered, previous := contracts.route_record(node, next, node, 0, 0, other)
		assert !undelivered && previous == other
		skipped, still_previous := contracts.route_record(node, next, node, node, node, other)
		assert !skipped && still_previous == other
	}
}

fn test_release_requires_consistent_delivery_results_and_exit() {
	// Seven planned nodes. Exactly one of two workers is active.
	run := Run{
		table:        Table{ all: 127, workers: 24, targets: 24, active: 6 }
		selected:     8
		inactive:     16
		delivered:    8
		completed:    111
	}
	r := run.receipt()
	assert r.recorded == 6
	for active in [5, 6, 7, 32, 33] {
		for count in [5, 6, 7] {
			for pending in [-1, 0, 1] {
				for fields in [0, 1] {
					for approved in [false, true] {
						ok := contracts.workflow_can_release(active, count, fields, approved, pending, r)
						assert ok == (active == 6 && count == 6 && fields == 1 && pending == 0 && approved)
					}
				}
			}
		}
	}
	for invalid in [
		contracts.RouteReceipt{ ...r, groups_valid: false },
		contracts.RouteReceipt{ ...r, recorded: 5 },
		contracts.RouteReceipt{ ...r, delivered: 0 },
		contracts.RouteReceipt{ ...r, delivered: 24 },
		contracts.RouteReceipt{ ...r, selected: 16 },
		contracts.RouteReceipt{ ...r, inactive: 8 },
		contracts.RouteReceipt{ ...r, completed: 127 },
		contracts.RouteReceipt{ ...r, completed: 110 },
		contracts.RouteReceipt{ ...r, workers: 8 },
		contracts.RouteReceipt{ ...r, workers: 152 },
	] {
		assert !contracts.workflow_can_release(6, 6, 1, true, 0, invalid)
	}
}
